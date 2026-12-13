//! What a terminal understands, for Larkspur's Terminal app. See the header.
//! `alacritty_terminal` knows the escape sequences and keeps the grid; here are
//! the program behind it, colours, searching and links.

use std::{
    cell::RefCell,
    collections::VecDeque,
    ffi::{c_char, CStr, CString},
    ops::RangeInclusive,
    rc::Rc,
    time::Instant,
};

use alacritty_terminal::{
    event::{Event, EventListener, WindowSize},
    grid::Dimensions,
    index::{Boundary, Column, Direction, Line, Point, Side},
    selection::{Selection, SelectionType},
    term::{
        cell::{Cell, Flags},
        search::{RegexIter, RegexSearch},
        Config, Term, TermDamage, TermMode,
    },
    vte::ansi::{ClearMode, Color, CursorShape, CursorStyle, Handler, NamedColor, Processor, Rgb},
};

mod program;
use program::Program;

#[derive(Clone, Default)]
struct Heard(Rc<RefCell<VecDeque<Event>>>);

impl EventListener for Heard {
    fn send_event(&self, event: Event) {
        self.0.borrow_mut().push_back(event);
    }
}

#[derive(Clone, Copy)]
struct Size {
    columns: usize,
    lines: usize,
}

impl Dimensions for Size {
    fn total_lines(&self) -> usize {
        self.lines
    }
    fn screen_lines(&self) -> usize {
        self.lines
    }
    fn columns(&self) -> usize {
        self.columns
    }
}

type Match = RangeInclusive<Point>;

struct Search {
    regex: RegexSearch,
    current: Option<Match>,
    /// Those that can be seen.
    visible: Vec<Match>,
}

/// How far the history may grow beyond its limit before lines are dropped, as
/// that takes a moment. They are dropped here, so that they can be counted.
const SLACK: usize = 10_000;

const TEXT: usize = 16;
const BACKGROUND: usize = 17;
const CURSOR: usize = 18;

pub struct Terminal {
    term: Term<Heard>,
    parser: Processor,
    heard: Heard,
    config: Config,
    palette: [u32; 19],
    cell: (u16, u16),
    /// How much of the history to keep, and how much was dropped.
    history: usize,
    dropped: u64,
    /// The first and last line that can be seen.
    view: (i32, i32),
    program: Option<Program>,
    search: Option<Search>,
    links: RegexSearch,
    all_changed: bool,
    matches_stale: bool,
    text: CString,
    /// For the caller, with their texts.
    events: VecDeque<(i32, Option<String>)>,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LtCell {
    character: u32,
    color: u32,
    background: u32,
    underline: u32,
    flags: u32,
}

#[repr(C)]
pub struct LtState {
    columns: i32,
    lines: i32,
    history: i32,
    dropped: u64,
    cursor_column: i32,
    cursor_line: i32,
    cursor_shape: i32,
    cursor_blinks: bool,
    cursor_color: u32,
    modes: u32,
}

const fn argb(r: u8, g: u8, b: u8) -> u32 {
    0xff00_0000 | (r as u32) << 16 | (g as u32) << 8 | b as u32
}

fn to_rgb(c: u32) -> Rgb {
    Rgb { r: (c >> 16) as u8, g: (c >> 8) as u8, b: c as u8 }
}

/// The 240 colours that are the same everywhere.
fn indexed(i: usize) -> u32 {
    if i >= 232 {
        let v = (8 + 10 * (i - 232)) as u8;
        return argb(v, v, v);
    }
    let step = |v: usize| if v == 0 { 0 } else { (55 + 40 * v) as u8 };
    let i = i - 16;
    argb(step(i / 36), step(i / 6 % 6), step(i % 6))
}

/// Text that stands for itself in a regular expression.
fn literal(text: &str) -> String {
    let mut out = String::new();
    for c in text.chars() {
        if c.is_ascii_punctuation() {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

impl Terminal {
    pub fn new(columns: usize, lines: usize, history: usize) -> Self {
        let config = Config { scrolling_history: history + SLACK, kitty_keyboard: true, ..Config::default() };
        let heard = Heard::default();
        let size = Size { columns: columns.max(2), lines: lines.max(1) };
        Self {
            term: Term::new(config.clone(), &size, heard.clone()),
            parser: Processor::new(),
            heard,
            config,
            palette: std::array::from_fn(|i| if i == TEXT || i == CURSOR { argb(255, 255, 255) } else { argb(0, 0, 0) }),
            cell: (8, 16),
            history,
            dropped: 0,
            view: (0, lines as i32 - 1),
            program: None,
            search: None,
            links: RegexSearch::new(r#"(?-i)(https?://|ftp://|file:///|mailto:)[^\x00-\x20\x7f-\x9f<>"{}|\\^`⟨⟩]+"#).expect("a valid pattern"),
            all_changed: true,
            matches_stale: false,
            text: CString::default(),
            events: VecDeque::new(),
        }
    }

    fn window_size(&self) -> WindowSize {
        WindowSize {
            num_lines: self.term.screen_lines() as u16,
            num_cols: self.term.columns() as u16,
            cell_width: self.cell.0,
            cell_height: self.cell.1,
        }
    }

    pub fn feed(&mut self, bytes: &[u8]) {
        for part in bytes.chunks(4096) {
            self.parser.advance(&mut self.term, part);
            self.trim(SLACK / 2);
        }
        self.matches_stale = true;
        self.answer();
    }

    /// Drops the oldest lines if there are more than that too many.
    fn trim(&mut self, too_many: usize) {
        let now = self.term.history_size();
        if now > self.history + too_many {
            self.term.grid_mut().update_history(self.history);
            self.term.grid_mut().update_history(self.history + SLACK);
            self.dropped += (now - self.history) as u64;
            self.all_changed = true;
        }
    }

    /// What the program asked for and can be answered here.
    fn answer(&mut self) {
        loop {
            let Some(event) = self.heard.0.borrow_mut().pop_front() else { return };
            match event {
                Event::PtyWrite(text) => self.send(text.as_bytes()),
                Event::ColorRequest(index, format) => {
                    let text = format(to_rgb(self.color_at(index)));
                    self.send(text.as_bytes());
                }
                Event::TextAreaSizeRequest(format) => {
                    let text = format(self.window_size());
                    self.send(text.as_bytes());
                }
                Event::Title(title) => self.tell(1, Some(title)),
                Event::ResetTitle => self.tell(1, None),
                Event::Bell => self.tell(2, None),
                Event::ClipboardStore(_, text) => self.tell(3, Some(text)),
                _ => {}
            }
        }
    }

    /// Only the last of several titles or bells matters.
    fn tell(&mut self, kind: i32, text: Option<String>) {
        self.events.retain(|event| event.0 != kind);
        self.events.push_back((kind, text));
    }

    fn send(&mut self, bytes: &[u8]) {
        if let Some(program) = &mut self.program {
            program.write(bytes);
        }
    }

    // --- Colours

    fn color_at(&self, index: usize) -> u32 {
        if let Some(rgb) = self.term.colors()[index] {
            return argb(rgb.r, rgb.g, rgb.b);
        }
        match index {
            0..=15 => self.palette[index],
            16..=255 => indexed(index),
            257 => self.palette[BACKGROUND],
            258 => self.palette[CURSOR],
            259..=266 => dimmed(self.palette[index - 259]),
            268 => dimmed(self.palette[TEXT]),
            _ => self.palette[TEXT],
        }
    }

    fn color(&self, color: Color) -> u32 {
        match color {
            Color::Spec(rgb) => argb(rgb.r, rgb.g, rgb.b),
            Color::Indexed(i) => self.color_at(i as usize),
            Color::Named(name) => self.color_at(name as usize),
        }
    }

    fn cell(&self, cell: &Cell) -> LtCell {
        let mut flags = 0;
        for (theirs, ours) in [
            (Flags::BOLD, 1),
            (Flags::ITALIC, 2),
            (Flags::DIM, 4),
            (Flags::STRIKEOUT, 8),
            (Flags::WIDE_CHAR, 16),
            (Flags::UNDERLINE, 1024),
            (Flags::DOUBLE_UNDERLINE, 2048),
            (Flags::UNDERCURL, 4096),
            (Flags::DOTTED_UNDERLINE, 8192),
            (Flags::DASHED_UNDERLINE, 16384),
        ] {
            if cell.flags.contains(theirs) {
                flags |= ours;
            }
        }
        if cell.zerowidth().is_some_and(|extra| !extra.is_empty()) {
            flags |= 32;
        }
        if cell.hyperlink().is_some() {
            flags |= 64;
        }
        let is_plain = cell.bg == Color::Named(NamedColor::Background) && self.term.colors()[NamedColor::Background].is_none();
        let (mut color, mut background) = (self.color(cell.fg), if is_plain { 0 } else { self.color(cell.bg) });
        if cell.flags.contains(Flags::INVERSE) {
            let behind = self.color(cell.bg);
            (color, background) = (behind, color);
        }
        if cell.flags.contains(Flags::DIM) {
            color = dimmed(color);
        }
        let is_empty = cell.c == ' ' || cell.c == '\t' || cell.c == '\0';
        let hidden = cell.flags.intersects(Flags::HIDDEN | Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER);
        LtCell {
            character: if hidden || is_empty { 0 } else { cell.c as u32 },
            color,
            background,
            underline: cell.underline_color().map_or(color, |c| self.color(c)),
            flags,
        }
    }

    // --- Places

    fn point(&self, line: i32, column: i32) -> Point {
        let line = line.clamp(self.term.topmost_line().0, self.term.bottommost_line().0);
        Point::new(Line(line), Column((column.max(0) as usize).min(self.term.columns() - 1)))
    }

    fn visible(&self) -> (Point, Point) {
        (self.point(self.view.0, 0), self.point(self.view.1, i32::MAX))
    }

    // --- Searching

    pub fn find(&mut self, text: &str, case_sensitive: bool) -> bool {
        self.all_changed = true;
        self.matches_stale = true;
        self.search = None;
        if text.is_empty() {
            return false;
        }
        let pattern = format!("{}{}", if case_sensitive { "(?-i)" } else { "(?i)" }, literal(text));
        let Ok(regex) = RegexSearch::new(&pattern) else { return false };
        self.search = Some(Search { regex, current: None, visible: Vec::new() });
        self.find_next(true)
    }

    pub fn find_next(&mut self, up: bool) -> bool {
        let Some(mut search) = self.search.take() else { return false };
        // The first one is the last that can be seen, or before it.
        let end = self.visible().1;
        let origin = match &search.current {
            Some(now) if up => now.start().sub(&self.term, Boundary::None, 1),
            Some(now) => now.end().add(&self.term, Boundary::None, 1),
            None => end,
        };
        let (direction, side) = if up { (Direction::Left, Side::Left) } else { (Direction::Right, Side::Right) };
        search.current = self.term.search_next(&mut search.regex, origin, direction, side, None);
        let found = search.current.is_some();
        self.search = Some(search);
        self.all_changed = true;
        self.matches_stale = true;
        found
    }

    fn refresh_matches(&mut self) {
        if !std::mem::take(&mut self.matches_stale) {
            return;
        }
        let Some(mut search) = self.search.take() else { return };
        let (start, end) = self.visible();
        // One may begin above.
        let start = self.term.line_search_left(start);
        let visible: Vec<_> = RegexIter::new(start, end, Direction::Right, &self.term, &mut search.regex).take(5000).collect();
        // New output moves lines up, away from where the last one was found.
        if let Some(now) = search.current.take() {
            search.current = self.term.regex_search_right(&mut search.regex, *now.start(), *now.end()).filter(|found| *found == now);
        }
        if visible != search.visible {
            self.all_changed = true;
            search.visible = visible;
        }
        self.search = Some(search);
    }

    // --- Links

    fn link(&mut self, at: Point) -> Option<(String, Point, Point)> {
        let same = |term: &Term<Heard>, p: Point, uri: &str| term.grid()[p].hyperlink().is_some_and(|l| l.uri() == uri);
        if let Some(link) = self.term.grid()[at].hyperlink() {
            let (mut start, mut end) = (at, at);
            loop {
                let before = start.sub(&self.term, Boundary::Grid, 1);
                if before == start || !same(&self.term, before, link.uri()) {
                    break;
                }
                start = before;
            }
            loop {
                let after = end.add(&self.term, Boundary::Grid, 1);
                if after == end || !same(&self.term, after, link.uri()) {
                    break;
                }
                end = after;
            }
            return Some((link.uri().to_owned(), start, end));
        }
        let (start, end) = (self.term.line_search_left(at), self.term.line_search_right(at));
        let found = RegexIter::new(start, end, Direction::Right, &self.term, &mut self.links).find(|found| found.contains(&at))?;
        let mut end = *found.end();
        let mut text = self.term.bounds_to_string(*found.start(), end).replace('\n', "");
        // A full stop or a bracket after it is not part of it.
        while let Some(last) = text.chars().last() {
            let unpaired = |open, close| last == close && text.matches(close).count() > text.matches(open).count();
            if !(".,;:!?'*".contains(last) || unpaired('(', ')') || unpaired('[', ']')) {
                break;
            }
            text.pop();
            end = end.sub(&self.term, Boundary::Grid, 1);
        }
        (at <= end).then_some((text, *found.start(), end))
    }

    fn keep(&mut self, text: Option<String>) -> *const c_char {
        let Some(text) = text else { return std::ptr::null() };
        self.text = CString::new(text.replace('\0', "")).unwrap_or_default();
        self.text.as_ptr()
    }

    fn all_text(&self) -> String {
        let text = self.term.bounds_to_string(Point::new(self.term.topmost_line(), Column(0)), Point::new(self.term.bottommost_line(), self.term.last_column()));
        let mut text = text.trim_end().to_owned();
        text.push('\n');
        text
    }
}

fn dimmed(c: u32) -> u32 {
    let part = |shift: u32| ((c >> shift & 0xff) * 2 / 3) << shift;
    0xff00_0000 | part(16) | part(8) | part(0)
}

// --- The C interface. Callers keep to one thread and to what the header says.

unsafe fn text<'a>(p: *const c_char) -> &'a CStr {
    CStr::from_ptr(p)
}

#[no_mangle]
pub extern "C" fn lt_create(columns: i32, lines: i32, history: i32) -> *mut Terminal {
    Box::into_raw(Box::new(Terminal::new(columns.max(0) as usize, lines.max(0) as usize, history.max(0) as usize)))
}

/// # Safety
/// `t` came from `lt_create` and is not used any more. The same holds for the
/// functions below, as far as it is still in use there.
#[no_mangle]
pub unsafe extern "C" fn lt_destroy(t: *mut Terminal) {
    drop(Box::from_raw(t));
}

#[no_mangle]
pub unsafe extern "C" fn lt_set_palette(t: &mut Terminal, colors: *const u32) {
    t.palette.copy_from_slice(std::slice::from_raw_parts(colors, 19));
    t.all_changed = true;
}

#[no_mangle]
pub extern "C" fn lt_set_cursor(t: &mut Terminal, shape: i32, blinks: bool) {
    let shape = match shape {
        1 => CursorShape::Underline,
        2 => CursorShape::Beam,
        _ => CursorShape::Block,
    };
    t.config.default_cursor_style = CursorStyle { shape, blinking: blinks };
    t.term.set_options(t.config.clone());
    t.all_changed = true;
}

#[no_mangle]
pub extern "C" fn lt_set_history(t: &mut Terminal, lines: i32) {
    t.history = lines.max(0) as usize;
    t.config.scrolling_history = t.history + SLACK;
    t.term.set_options(t.config.clone());
    t.trim(0);
    t.all_changed = true;
}

#[no_mangle]
pub extern "C" fn lt_resize(t: &mut Terminal, columns: i32, lines: i32, cell_width: i32, cell_height: i32) {
    t.cell = (cell_width.clamp(1, 1000) as u16, cell_height.clamp(1, 1000) as u16);
    t.term.resize(Size { columns: columns.clamp(2, 10_000) as usize, lines: lines.clamp(1, 10_000) as usize });
    let size = t.window_size();
    if let Some(program) = &t.program {
        program.resize(size);
    }
    t.all_changed = true;
    t.matches_stale = true;
}

#[no_mangle]
pub unsafe extern "C" fn lt_start(
    t: &mut Terminal, path: *const c_char, name: *const c_char, argv: *const *const c_char, env: *const *const c_char, folder: *const c_char,
) -> bool {
    let list = |mut p: *const *const c_char| {
        let mut out = Vec::new();
        while !p.is_null() && !(*p).is_null() {
            out.push(text(*p).to_owned());
            p = p.add(1);
        }
        out
    };
    let mut arguments = list(argv);
    if arguments.is_empty() {
        arguments.push(text(path).to_owned());
    }
    arguments[0] = text(name).to_owned();
    match Program::start(text(path), &arguments, &list(env), text(folder), t.window_size()) {
        Ok(program) => {
            t.program = Some(program);
            true
        }
        Err(err) => {
            *libc::__errno_location() = err.raw_os_error().unwrap_or(libc::EIO);
            false
        }
    }
}

#[no_mangle]
pub extern "C" fn lt_process(t: &Terminal) -> i32 {
    t.program.as_ref().map_or(0, |p| p.process)
}

#[no_mangle]
pub extern "C" fn lt_handle(t: &Terminal) -> i32 {
    t.program.as_ref().map_or(-1, |p| p.handle())
}

#[no_mangle]
pub extern "C" fn lt_read(t: &mut Terminal) -> i32 {
    if t.parser.sync_timeout().sync_timeout().is_some_and(|until| until <= Instant::now()) {
        t.parser.stop_sync(&mut t.term);
        t.matches_stale = true;
        t.answer();
    }
    let mut buffer = [0u8; 65536];
    // As much as is drawn in a moment. The rest waits for the next picture.
    for _ in 0..8 {
        let Some(program) = &mut t.program else { return -1 };
        match program.read(&mut buffer) {
            Ok(0) => return 0,
            Ok(n) => t.feed(&buffer[..n]),
            Err(_) => return -1,
        }
    }
    1
}

#[no_mangle]
pub unsafe extern "C" fn lt_write(t: &mut Terminal, bytes: *const c_char, length: usize) {
    if length > 0 {
        t.send(std::slice::from_raw_parts(bytes.cast(), length));
    }
}

#[no_mangle]
pub extern "C" fn lt_flush(t: &mut Terminal) -> bool {
    t.program.as_mut().is_some_and(|program| program.flush())
}

#[no_mangle]
pub extern "C" fn lt_wait(t: &mut Terminal) -> i32 {
    t.program.as_mut().map_or(0, |program| program.wait())
}

#[no_mangle]
pub extern "C" fn lt_foreground(t: &Terminal) -> i32 {
    t.program.as_ref().map_or(0, |program| program.foreground())
}

#[no_mangle]
pub extern "C" fn lt_synchronizing(t: &mut Terminal) -> i32 {
    let until = t.parser.sync_timeout().sync_timeout();
    until.map_or(-1, |until| until.saturating_duration_since(Instant::now()).as_millis() as i32 + 1)
}

#[no_mangle]
pub unsafe extern "C" fn lt_feed(t: &mut Terminal, bytes: *const c_char, length: usize) {
    if length > 0 {
        t.feed(std::slice::from_raw_parts(bytes.cast(), length));
    }
}

#[no_mangle]
pub extern "C" fn lt_get_state(t: &Terminal) -> LtState {
    let content = t.term.renderable_content();
    let mode = content.mode;
    let mut modes = 0;
    for (theirs, ours) in [
        (TermMode::APP_CURSOR, 1),
        (TermMode::APP_KEYPAD, 2),
        (TermMode::BRACKETED_PASTE, 4),
        (TermMode::FOCUS_IN_OUT, 8),
        (TermMode::ALT_SCREEN, 16),
        (TermMode::ALTERNATE_SCROLL, 32),
        (TermMode::MOUSE_REPORT_CLICK, 64),
        (TermMode::MOUSE_DRAG, 128),
        (TermMode::MOUSE_MOTION, 256),
        (TermMode::SGR_MOUSE, 512),
        (TermMode::UTF8_MOUSE, 1024),
        (TermMode::DISAMBIGUATE_ESC_CODES, 1 << 16),
        (TermMode::REPORT_EVENT_TYPES, 1 << 17),
        (TermMode::REPORT_ALTERNATE_KEYS, 1 << 18),
        (TermMode::REPORT_ALL_KEYS_AS_ESC, 1 << 19),
        (TermMode::REPORT_ASSOCIATED_TEXT, 1 << 20),
    ] {
        if mode.contains(theirs) {
            modes |= ours;
        }
    }
    LtState {
        columns: t.term.columns() as i32,
        lines: t.term.screen_lines() as i32,
        history: t.term.history_size() as i32,
        dropped: t.dropped,
        cursor_column: content.cursor.point.column.0 as i32,
        cursor_line: content.cursor.point.line.0,
        cursor_shape: match content.cursor.shape {
            CursorShape::Block => 0,
            CursorShape::Underline => 1,
            CursorShape::Beam => 2,
            CursorShape::HollowBlock => 3,
            CursorShape::Hidden => 4,
        },
        cursor_blinks: t.term.cursor_style().blinking,
        cursor_color: t.term.colors()[NamedColor::Cursor].map_or(0, |c| argb(c.r, c.g, c.b)),
        modes,
    }
}

#[no_mangle]
pub unsafe extern "C" fn lt_line(t: &Terminal, line: i32, cells: *mut LtCell, limit: i32) -> i32 {
    if line < t.term.topmost_line().0 || line > t.term.bottommost_line().0 {
        return 0;
    }
    let start = t.point(line, 0);
    let count = t.term.columns().min(limit.max(0) as usize);
    let out = std::slice::from_raw_parts_mut(cells, count);
    let row = &t.term.grid()[start.line];
    let selection = t.term.selection.as_ref().and_then(|s| s.to_range(&t.term));
    for (i, to) in out.iter_mut().enumerate() {
        *to = t.cell(&row[Column(i)]);
        let point = Point::new(start.line, Column(i));
        if selection.is_some_and(|range| range.contains(point)) {
            to.flags |= 128;
        }
    }
    if let Some(search) = &t.search {
        let mut mark = |found: &Match, flag: u32| {
            if start.line < found.start().line || start.line > found.end().line {
                return;
            }
            let first = if found.start().line == start.line { found.start().column.0 } else { 0 };
            let last = if found.end().line == start.line { found.end().column.0 } else { count - 1 };
            for cell in out.iter_mut().take(last + 1).skip(first) {
                cell.flags |= flag;
            }
        };
        search.visible.iter().for_each(|found| mark(found, 256));
        search.current.iter().for_each(|found| mark(found, 512));
    }
    count as i32
}

#[no_mangle]
pub unsafe extern "C" fn lt_combining(t: &Terminal, line: i32, column: i32, characters: *mut u32, limit: i32) -> i32 {
    let extra = t.term.grid()[t.point(line, column)].zerowidth().unwrap_or(&[]);
    let count = extra.len().min(limit.max(0) as usize);
    for (i, c) in extra.iter().take(count).enumerate() {
        *characters.add(i) = *c as u32;
    }
    count as i32
}

#[no_mangle]
pub extern "C" fn lt_wraps(t: &Terminal, line: i32) -> bool {
    t.term.grid()[t.point(line, i32::MAX)].flags.contains(Flags::WRAPLINE)
}

#[no_mangle]
pub unsafe extern "C" fn lt_take_changes(t: &mut Terminal, lines: *mut u8, limit: i32) -> i32 {
    t.refresh_matches();
    let out = std::slice::from_raw_parts_mut(lines, limit.max(0) as usize);
    out.fill(0);
    let mut any = 0;
    match t.term.damage() {
        TermDamage::Full => t.all_changed = true,
        TermDamage::Partial(changed) => {
            for bounds in changed {
                if let Some(line) = out.get_mut(bounds.line) {
                    *line = 1;
                    any = 1;
                }
            }
        }
    }
    t.term.reset_damage();
    if std::mem::take(&mut t.all_changed) {
        out.fill(1);
        any = 2;
    }
    any
}

#[no_mangle]
pub extern "C" fn lt_set_view(t: &mut Terminal, first: i32, last: i32) {
    if t.view != (first, last) {
        t.view = (first, last);
        t.matches_stale = true;
    }
}

#[no_mangle]
pub extern "C" fn lt_clear_history(t: &mut Terminal) {
    t.dropped += t.term.history_size() as u64;
    t.term.clear_screen(ClearMode::Saved);
    t.all_changed = true;
    t.matches_stale = true;
}

#[no_mangle]
pub extern "C" fn lt_select_begin(t: &mut Terminal, kind: i32, line: i32, column: i32, after: bool) {
    let kind = match kind {
        1 => SelectionType::Semantic,
        2 => SelectionType::Lines,
        3 => SelectionType::Block,
        _ => SelectionType::Simple,
    };
    t.term.selection = Some(Selection::new(kind, t.point(line, column), if after { Side::Right } else { Side::Left }));
    t.all_changed = true;
}

#[no_mangle]
pub extern "C" fn lt_select_to(t: &mut Terminal, line: i32, column: i32, after: bool) {
    let point = t.point(line, column);
    if let Some(selection) = &mut t.term.selection {
        selection.update(point, if after { Side::Right } else { Side::Left });
        t.all_changed = true;
    }
}

#[no_mangle]
pub extern "C" fn lt_select_all(t: &mut Terminal) {
    let mut selection = Selection::new(SelectionType::Simple, Point::new(t.term.topmost_line(), Column(0)), Side::Left);
    selection.update(Point::new(t.term.bottommost_line(), t.term.last_column()), Side::Right);
    t.term.selection = Some(selection);
    t.all_changed = true;
}

#[no_mangle]
pub extern "C" fn lt_select_none(t: &mut Terminal) {
    if t.term.selection.take().is_some() {
        t.all_changed = true;
    }
}

#[no_mangle]
pub extern "C" fn lt_has_selection(t: &Terminal) -> bool {
    t.term.selection.as_ref().is_some_and(|s| s.to_range(&t.term).is_some())
}

#[no_mangle]
pub extern "C" fn lt_selected_text(t: &mut Terminal) -> *const c_char {
    let text = t.term.selection_to_string().filter(|text| !text.is_empty());
    t.keep(text)
}

#[no_mangle]
pub extern "C" fn lt_all_text(t: &mut Terminal) -> *const c_char {
    let text = t.all_text();
    t.keep(Some(text))
}

#[no_mangle]
pub unsafe extern "C" fn lt_link(t: &mut Terminal, line: i32, column: i32, columns: *mut i32, lines: *mut i32) -> *const c_char {
    let at = t.point(line, column);
    let Some((text, start, end)) = t.link(at) else { return std::ptr::null() };
    *columns = start.column.0 as i32;
    *columns.add(1) = end.column.0 as i32;
    *lines = start.line.0;
    *lines.add(1) = end.line.0;
    t.keep(Some(text))
}

#[no_mangle]
pub unsafe extern "C" fn lt_find(t: &mut Terminal, what: *const c_char, case_sensitive: bool) -> bool {
    t.find(&text(what).to_string_lossy(), case_sensitive)
}

#[no_mangle]
pub extern "C" fn lt_find_next(t: &mut Terminal, up: bool) -> bool {
    t.find_next(up)
}

#[no_mangle]
pub unsafe extern "C" fn lt_found(t: &Terminal, lines: *mut i32) -> bool {
    let Some(now) = t.search.as_ref().and_then(|search| search.current.as_ref()) else { return false };
    *lines = now.start().line.0;
    *lines.add(1) = now.end().line.0;
    true
}

#[no_mangle]
pub unsafe extern "C" fn lt_next_event(t: &mut Terminal, text: *mut *const c_char) -> i32 {
    let Some((kind, what)) = t.events.pop_front() else { return 0 };
    *text = t.keep(what);
    kind
}

#[cfg(test)]
mod tests;
