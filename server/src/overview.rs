//! Mission Control: all windows side by side, with the row of desktops above
//! them. The same machinery shows only the windows of one app, or moves all of
//! them out of the way.
//!
//! Windows are drawn here, live. What is written on them, the row at the top
//! and what the mouse and the keys do come from the shell, which lays a surface
//! over each screen. See `set_overview_part` in the protocol.

use std::time::{Duration, Instant};

use smithay::{
    backend::renderer::{
        damage::OutputDamageTracker,
        element::Id,
        gles::GlesTexture,
        utils::CommitCounter,
    },
    reexports::wayland_server::{protocol::wl_surface::WlSurface, DisplayHandle},
    utils::{IsAlive, Logical, Physical, Point, Rectangle, Size},
    wayland::compositor::{with_states, Cacheable},
};

use crate::{
    desks::Seen,
    settings::calm,
    rules::{app, is_panel, AppKey},
    spring::{Frame, Spring, SpringRect},
    state::Larkspur,
    window::Window,
    windows::{state, Mode},
};

/// How long it takes to open or close, and for windows to find new places.
const OPEN: f64 = 0.40;
const ARRANGE: f64 = 0.34;
/// Between the windows, and around all of them.
const GAP: f64 = 34.0;
const MARGIN: f64 = 44.0;
/// What stays in view of windows that went out of the way.
const PEEK: f64 = 12.0;
/// How wide a window is while the mouse carries it.
const CARRIED: f64 = 210.0;
/// Over a desktop in the row, which can still be seen then.
const SMALL: f64 = 96.0;
/// Pictures of desktops go by these numbers in place of a screen's.
const MINIATURES: u32 = 1 << 30;

#[derive(Clone, PartialEq, Debug)]
pub enum Kind {
    Windows,
    App(AppKey),
    Desktop,
}

#[derive(Default)]
pub struct Overview {
    /// What is shown, or was until it is out of sight.
    pub kind: Option<Kind>,
    /// It is meant to be seen.
    pub is_open: bool,
    /// 0 for the desktop as it is, 1 for the overview.
    progress: Option<Spring>,
    pub held: bool,
    /// The surfaces of the shell, and how much of their top windows leave free.
    parts: Vec<(WlSurface, f64)>,
    dragged: Option<Dragged>,
    miniatures: Vec<Miniature>,
}

/// A window on its way to another desktop.
struct Dragged {
    window: Window,
    /// Where it was taken, from 0 to 1.
    grip: Point<f64, Logical>,
    size: [Spring; 2],
    /// What it had in its place.
    full: Size<f64, Logical>,
}

/// The places that a surface of the shell has for desktops.
#[derive(Clone, Default, Debug)]
pub struct Places {
    pub desks: Vec<(u32, Frame, f64)>,
    /// Where a window is dropped for a desktop of its own.
    pub new: Option<Frame>,
}

impl Cacheable for Places {
    fn commit(&mut self, _: &DisplayHandle) -> Self {
        self.clone()
    }
    fn merge_into(self, into: &mut Self, _: &DisplayHandle) {
        *into = self;
    }
}

/// A live picture of a desktop.
pub struct Miniature {
    pub desk: u32,
    pub id: Id,
    pub commit: CommitCounter,
    pub pixels: Size<i32, Physical>,
    pub scale: f64,
    pub alpha: f32,
    pub texture: Option<GlesTexture>,
    pub tracker: OutputDamageTracker,
}

impl Miniature {
    /// The number it goes by where others have that of a screen.
    pub fn screen(&self) -> u32 {
        MINIATURES + self.desk
    }
}

pub fn is_miniature(screen: u32) -> bool {
    (MINIATURES..u32::MAX).contains(&screen)
}

impl Overview {
    pub fn progress(&self) -> f64 {
        self.progress.map_or(0.0, |p| p.value.clamp(0.0, 1.0))
    }

    /// Anything but the desktop as usual is seen.
    pub fn is_active(&self) -> bool {
        self.kind.is_some()
    }

    pub fn part(&self, surface: &WlSurface) -> Option<f64> {
        self.parts.iter().find(|(part, _)| part == surface).map(|(_, top)| *top)
    }

    pub fn has_parts(&self) -> bool {
        !self.parts.is_empty()
    }

    pub fn dragged(&self) -> Option<&Window> {
        self.dragged.as_ref().map(|dragged| &dragged.window)
    }

    /// A picture for a place of this size, made when there is none yet.
    pub fn miniature(&mut self, desk: u32, pixels: Size<i32, Physical>, scale: f64) -> &mut Miniature {
        let index = match self.miniatures.iter().position(|m| m.desk == desk) {
            Some(index) => index,
            None => {
                self.miniatures.push(Miniature {
                    desk,
                    id: Id::new(),
                    commit: CommitCounter::default(),
                    pixels: Size::default(),
                    scale,
                    alpha: 0.0,
                    texture: None,
                    tracker: OutputDamageTracker::new(pixels, scale, smithay::utils::Transform::Normal),
                });
                self.miniatures.len() - 1
            }
        };
        let miniature = &mut self.miniatures[index];
        if miniature.pixels != pixels || miniature.scale != scale {
            (miniature.pixels, miniature.scale, miniature.texture) = (pixels, scale, None);
            miniature.tracker = OutputDamageTracker::new(pixels, scale, smithay::utils::Transform::Normal);
        }
        miniature
    }

    /// What was on a GPU that was reset.
    pub fn forget_graphics(&mut self) {
        self.miniatures.clear();
    }
}

/// Finds places for windows in an area, all at the same scale, as large as they
/// can be and roughly where they were.
fn arrange(windows: &[Frame], area: Frame) -> Vec<Frame> {
    let middle = |f: &Frame| (f.loc.x + f.size.w / 2.0, f.loc.y + f.size.h / 2.0);
    let total: f64 = windows.iter().map(|w| w.size.w).sum();
    let mut by_height: Vec<usize> = (0..windows.len()).collect();
    by_height.sort_by(|a, b| middle(&windows[*a]).1.total_cmp(&middle(&windows[*b]).1));
    let mut best: Option<(f64, f64, Vec<Frame>)> = None;
    for count in 1..=windows.len() {
        // Rows of about the same width, the highest windows in the first.
        let mut rows: Vec<Vec<usize>> = vec![Vec::new()];
        let (mut filled, mut width) = (0.0, 0.0);
        for (n, index) in by_height.iter().enumerate() {
            let w = windows[*index].size.w;
            let (left, wanted) = (windows.len() - n, count - rows.len());
            let is_full = width > 0.0 && filled + w / 2.0 > total * rows.len() as f64 / count as f64;
            if (is_full || left <= wanted) && wanted > 0 && !rows.last().unwrap().is_empty() {
                rows.push(Vec::new());
                width = 0.0;
            }
            rows.last_mut().unwrap().push(*index);
            (filled, width) = (filled + w, width + w);
        }
        for row in &mut rows {
            row.sort_by(|a, b| middle(&windows[*a]).0.total_cmp(&middle(&windows[*b]).0));
        }
        let sum = |row: &Vec<usize>| row.iter().map(|i| windows[*i].size.w).sum::<f64>();
        let tallest = |row: &Vec<usize>| row.iter().map(|i| windows[*i].size.h).fold(0.0, f64::max);
        let across = rows.iter().map(|row| (area.size.w - GAP * (row.len() - 1) as f64) / sum(row).max(1.0)).fold(1.0, f64::min);
        let down = (area.size.h - GAP * (rows.len() - 1) as f64) / rows.iter().map(tallest).sum::<f64>().max(1.0);
        let scale = across.min(down);
        if scale <= 0.02 {
            continue;
        }
        let height = rows.iter().map(|row| tallest(row) * scale).sum::<f64>() + GAP * (rows.len() - 1) as f64;
        let mut y = area.loc.y + (area.size.h - height) / 2.0;
        let mut placed = vec![Frame::default(); windows.len()];
        let mut travel = 0.0;
        for row in &rows {
            let wide = sum(row) * scale + GAP * (row.len() - 1) as f64;
            let mut x = area.loc.x + (area.size.w - wide) / 2.0;
            let high = tallest(row) * scale;
            for index in row {
                let size = Size::from((windows[*index].size.w * scale, windows[*index].size.h * scale));
                placed[*index] = Frame::new((x, y + (high - size.h) / 2.0).into(), size);
                let (from, to) = (middle(&windows[*index]), middle(&placed[*index]));
                travel += (from.0 - to.0).hypot(from.1 - to.1);
                x += size.w + GAP;
            }
            y += high + GAP;
        }
        // Nearly as large is as good if the windows need not go as far.
        let is_better = best.as_ref().is_none_or(|(size, way, _)| {
            scale > size * 1.04 || scale > size * 0.96 && travel < *way
        });
        if is_better {
            best = Some((scale, travel, placed));
        }
    }
    // So many that gaps would take all the room: let them overlap.
    best.map(|(.., placed)| placed).unwrap_or_else(|| windows.iter().map(|w| Frame::new(area.loc, w.size)).collect())
}

/// Moves a window out of the screen, the shortest way to a side.
fn aside(frame: Frame, screen: Frame) -> Frame {
    let middle = frame.loc.x + frame.size.w / 2.0;
    let x = if middle < screen.loc.x + screen.size.w / 2.0 {
        screen.loc.x + PEEK - frame.size.w
    } else {
        screen.loc.x + screen.size.w - PEEK
    };
    Frame::new((x, frame.loc.y).into(), frame.size)
}

fn mix(a: Frame, b: Frame, t: f64) -> Frame {
    let mix = |a: f64, b: f64| a + (b - a) * t;
    Frame::new(
        (mix(a.loc.x, b.loc.x), mix(a.loc.y, b.loc.y)).into(),
        (mix(a.size.w, b.size.w), mix(a.size.h, b.size.h)).into(),
    )
}

/// Where a part of something goes when the whole goes from one frame to another.
fn along(part: Frame, from: Frame, to: Frame) -> Frame {
    let (x, y) = (to.size.w / from.size.w.max(1.0), to.size.h / from.size.h.max(1.0));
    Frame::new(
        (to.loc.x + (part.loc.x - from.loc.x) * x, to.loc.y + (part.loc.y - from.loc.y) * y).into(),
        (part.size.w * x, part.size.h * y).into(),
    )
}

impl Larkspur {
    // --- Opening and closing

    /// Gets ready to show something, from where it is now.
    pub fn begin_overview(&mut self, kind: Kind) {
        if self.overview.kind.as_ref() != Some(&kind) {
            self.close_menu();
            self.cancel_switching();
            self.overview.kind = Some(kind);
            self.overview.dragged = None;
            self.overview.progress.get_or_insert(Spring::at(0.0));
            self.pointer_stale = true;
            // Those out of sight draw now and then for their pictures.
            self.schedule_shelf_frames();
        }
        self.needs_redraw = true;
    }

    pub fn open_overview(&mut self, kind: Kind) {
        self.begin_overview(kind);
        self.aim_overview(true, 0.0);
    }

    /// `speed` is how fast the fingers were that let go of it.
    pub fn aim_overview(&mut self, open: bool, speed: f64) {
        self.overview.is_open = open;
        self.overview.held = false;
        if !open {
            self.overview.dragged = None;
        }
        if let Some(progress) = &mut self.overview.progress {
            progress.target = if open { 1.0 } else { 0.0 };
            progress.push(if calm() { 0.0 } else { speed });
        }
        self.pointer_stale = true;
        self.needs_redraw = true;
    }

    pub fn close_overview(&mut self) {
        if self.overview.is_active() && (self.overview.is_open || self.overview.held) {
            self.aim_overview(false, 0.0);
        }
    }

    /// Escape: first whatever the mouse has goes back.
    pub fn leave_overview(&mut self) {
        match self.overview.dragged.take() {
            Some(_) => self.needs_redraw = true,
            None => self.close_overview(),
        }
    }

    pub fn toggle_overview(&mut self, kind: Kind) {
        if self.overview.is_open && self.overview.kind.as_ref() == Some(&kind) {
            self.close_overview();
        } else {
            self.open_overview(kind);
        }
    }

    /// The windows of the app in use, if it has any.
    pub fn app_overview(&self) -> Option<Kind> {
        let key = self.front_app.clone()?;
        self.all_windows().any(|w| app(w).as_ref() == Some(&key) && !is_panel(w)).then_some(Kind::App(key))
    }

    /// Fingers hold it at a point of the way.
    pub fn hold_overview(&mut self, progress: f64) {
        self.overview.held = true;
        let mut value = Spring::at(progress);
        value.target = progress;
        self.overview.progress = Some(value);
        self.needs_redraw = true;
    }

    fn end_overview(&mut self) {
        let parts = std::mem::take(&mut self.overview.parts);
        self.overview = Overview { parts, ..Overview::default() };
        for window in self.all_windows() {
            let mut st = state(window);
            st.overview = None;
            st.bars.retain(|screen, _| !is_miniature(*screen));
            st.shadows.retain(|(screen, _), _| !is_miniature(*screen));
        }
        self.pointer_stale = true;
    }

    /// Returns whether anything moves.
    pub fn advance_overview(&mut self, dt: f64) -> bool {
        if self.overview.kind.is_none() {
            return false;
        }
        self.overview.parts.retain(|(surface, _)| surface.alive());
        if self.overview.dragged.as_ref().is_some_and(|dragged| !dragged.window.alive()) {
            self.overview.dragged = None;
        }
        if let Some(Kind::App(key)) = &self.overview.kind {
            let is_gone = !self.all_windows().any(|w| app(w).as_ref() == Some(key));
            if is_gone {
                self.close_overview();
            }
        }
        let mut moving = false;
        if !self.overview.held {
            let progress = self.overview.progress.get_or_insert(Spring::at(0.0));
            if progress.settled(0.002) {
                *progress = Spring::at(progress.target);
                if !self.overview.is_open {
                    self.end_overview();
                    return true;
                }
            } else {
                progress.step(dt, OPEN);
                moving = true;
            }
        }
        self.arrange_overview();
        for window in self.all_windows() {
            if let Some(place) = state(window).overview.as_mut().filter(|place| !place.settled()) {
                place.step(dt, ARRANGE);
                moving = true;
            }
        }
        let is_over_row = self.overview.dragged.is_some()
            && self.seat.get_pointer().is_some_and(|pointer| self.desk_under(pointer.current_location()).is_some());
        if let Some(dragged) = &mut self.overview.dragged {
            let factor = (if is_over_row { SMALL } else { CARRIED } / dragged.full.w.max(1.0)).min(1.0);
            for (side, full) in dragged.size.iter_mut().zip([dragged.full.w, dragged.full.h]) {
                side.target = full * factor;
                if calm() {
                    *side = Spring::at(side.target);
                }
            }
            for side in dragged.size.iter_mut().filter(|side| !side.settled(0.25)) {
                side.step(dt, 0.2);
                moving = true;
            }
        }
        moving
    }

    // --- Where windows go

    /// Where a window belongs, also on a desktop out of sight.
    pub fn place_of(&self, window: &Window) -> Option<Rectangle<i32, Logical>> {
        let hidden = || self.hidden.iter().find(|(w, _)| w == window).map(|(_, at)| Rectangle::new(*at, window.geometry().size));
        self.space.element_geometry(window).or_else(hidden)
    }

    fn overview_area(&self, screen: usize) -> Frame {
        let top = self.overview.parts.iter().find(|(part, _)| self.layer_screen(part) == Some(screen)).map_or(0.0, |(_, top)| *top);
        let (all, mut area) = (self.area(screen).to_f64(), self.usable_area(screen).to_f64());
        let bottom = area.loc.y + area.size.h;
        area.loc.y = all.loc.y + top.max(24.0);
        area.size.h = bottom - area.loc.y;
        Frame::new(
            area.loc + Point::from((MARGIN, MARGIN / 2.0)),
            ((area.size.w - 2.0 * MARGIN).max(100.0), (area.size.h - 1.5 * MARGIN).max(100.0)).into(),
        )
    }

    fn arrange_overview(&mut self) {
        let Some(kind) = self.overview.kind.clone().filter(|kind| *kind != Kind::Desktop) else { return };
        let active = self.front_app.clone();
        let mut roots: Vec<(Window, Frame, u32)> = self
            .space
            .elements()
            .chain(self.hidden.iter().map(|(w, _)| w))
            .filter(|w| !is_panel(w) && self.parent_of(w).is_none() && !self.is_kept_away(w, active.as_ref()))
            .filter_map(|w| Some((w.clone(), self.place_of(w).filter(|r| !r.is_empty())?.to_f64(), state(w).desk?)))
            .collect();
        // The same order whichever is in front, so that they do not change places.
        roots.sort_by_key(|(window, ..)| state(window).order);
        for screen in 0..self.screens.len() {
            let area = self.overview_area(screen);
            let row: Vec<u32> = self.screens[screen].desks.row.iter().map(|desk| desk.id).collect();
            let groups: Vec<Vec<&(Window, Frame, u32)>> = match &kind {
                Kind::App(key) => {
                    let family = self.kin(key);
                    let is_theirs = |w: &Window| app(w).is_some_and(|key| family.contains(&key));
                    vec![roots.iter().filter(|(w, _, desk)| row.contains(desk) && is_theirs(w)).collect()]
                }
                _ => row.iter().map(|id| roots.iter().filter(|(.., desk)| desk == id).collect()).collect(),
            };
            for group in groups.into_iter().filter(|group| !group.is_empty()) {
                let frames: Vec<Frame> = group.iter().map(|(_, frame, _)| *frame).collect();
                for ((window, ..), to) in group.into_iter().zip(arrange(&frames, area)) {
                    let mut st = state(window);
                    match &mut st.overview {
                        Some(place) if !calm() => place.aim(to),
                        place => *place = Some(SpringRect::at(to)),
                    }
                }
            }
        }
    }

    /// Where a window has its place in the overview, seen from its screen. Only
    /// while that can be used.
    pub fn thumbnail(&self, window: &Window) -> Option<(usize, Frame)> {
        let kind = self.overview.kind.as_ref().filter(|kind| self.overview.is_open && **kind != Kind::Desktop)?;
        let frame = state(window).overview?.goal();
        let screen = state(window).desk.and_then(|id| self.find_desk(id))?.0;
        let is_seen = match kind {
            Kind::App(key) => app(window).is_some_and(|of| self.kin(key).contains(&of)),
            _ => self.is_on_desk(window),
        };
        let origin = self.area(screen).loc.to_f64();
        (is_seen && self.overview.dragged() != Some(window)).then(|| (screen, Frame::new(frame.loc - origin, frame.size)))
    }

    /// How a window is drawn in the overview: where, and how clearly.
    pub fn overview_look(&self, window: &Window) -> Option<(Frame, f32)> {
        let kind = self.overview.kind.as_ref()?;
        if state(window).genie.is_some() {
            return None;
        }
        let root = self.line_of(window).pop()?;
        let (real, own) = (self.drawn_frame(&root)?, self.drawn_frame(window)?);
        let p = self.overview.progress();
        let place = state(&root).overview;
        if self.overview.dragged() == Some(&root) {
            return Some((along(own, real, self.dragged_frame()?), 1.0));
        }
        let (to, seen) = match kind {
            Kind::Desktop => {
                let screen = self.area(self.screen_of(&root)).to_f64();
                (aside(real, screen), if calm() { 1.0 - p } else { 1.0 })
            }
            Kind::App(key) if app(&root).is_none_or(|of| !self.kin(key).contains(&of)) => return Some((own, 1.0 - p as f32)),
            // Palettes only stand in the way.
            _ => match place {
                Some(place) => (place.rect(), if self.is_on_desk(&root) || matches!(kind, Kind::Windows) { 1.0 } else { p }),
                None => return Some((own, 1.0 - p as f32)),
            },
        };
        // Without motion, it fades from one place to the other.
        let (t, seen) = match (calm(), kind) {
            (true, Kind::Desktop) => (0.0, seen),
            (true, _) => (if p < 0.5 { 0.0 } else { 1.0 }, seen * (2.0 * p - 1.0).abs()),
            _ => (p, seen),
        };
        Some((along(own, real, mix(real, to, t)), seen as f32))
    }

    /// The windows of one app are seen together, whichever desktop they are on.
    pub fn gather(&self, seen: &mut Vec<Seen>, screen: usize) {
        let Some(Kind::App(key)) = &self.overview.kind else { return };
        let family = self.kin(key);
        let is_theirs = |w: &Window| app(w).is_some_and(|of| family.contains(&of));
        let width = self.area(screen).size.w as f64;
        for one in seen.iter_mut().filter(|one| is_theirs(&one.window)) {
            one.offset *= 1.0 - self.overview.progress();
        }
        for (window, at) in self.hidden.iter().rev() {
            let place = state(window).desk.and_then(|id| self.find_desk(id)).filter(|(there, _)| *there == screen);
            let Some((_, index)) = place.filter(|_| is_theirs(window) && !seen.iter().any(|one| one.window == *window)) else { continue };
            if !self.is_kept_away(window, self.front_app.as_ref()) {
                let away = (index as f64 - self.screens[screen].desks.place.value) * width;
                let offset = away * (1.0 - self.overview.progress());
                seen.push(Seen { window: window.clone(), at: Some(*at), offset, opacity: 1.0 });
            }
        }
    }

    // --- What the mouse does

    /// The window drawn at a point, for when the shell does not help.
    fn overview_window_at(&self, at: Point<f64, Logical>) -> Option<Window> {
        let shown = self.space.elements().rev();
        shown.filter(|w| self.overview_look(w).is_some_and(|(frame, seen)| seen > 0.5 && frame.contains(at))).find_map(|w| self.line_of(w).pop())
    }

    /// A click beside everything that the shell shows. Returns whether it was
    /// meant for the overview.
    pub fn click_overview(&mut self, at: Point<f64, Logical>) -> bool {
        if !self.overview.is_active() {
            return false;
        }
        let window = self.overview_window_at(at);
        if let Some(window) = &window {
            self.focus_window(Some(window.clone()));
        }
        // With nothing but the desktop in view, it can be used.
        if window.is_some() || self.overview.kind != Some(Kind::Desktop) {
            self.close_overview();
        } else {
            self.press_desktop(at);
        }
        true
    }

    /// The surface that belongs to the overview on its screen.
    pub fn set_overview_part(&mut self, surface: WlSurface, top: f64) {
        let top = if top.is_finite() { top.clamp(0.0, 2000.0) } else { 0.0 };
        match self.overview.parts.iter_mut().find(|(part, _)| *part == surface) {
            Some((_, old)) => *old = top,
            None => self.overview.parts.push((surface, top)),
        }
        self.needs_redraw = true;
    }

    pub fn forget_overview_part(&mut self, surface: &WlSurface) {
        self.overview.parts.retain(|(part, _)| part != surface);
    }

    /// The mouse takes a window from its place in the overview.
    pub fn drag_from_overview(&mut self, window: &Window) {
        if !self.overview.is_open || state(window).mode == Mode::Fullscreen {
            return;
        }
        let Some((frame, _)) = self.overview_look(window) else { return };
        let at = self.seat.get_pointer().unwrap().current_location();
        let grip = Point::from((
            ((at.x - frame.loc.x) / frame.size.w.max(1.0)).clamp(0.0, 1.0),
            ((at.y - frame.loc.y) / frame.size.h.max(1.0)).clamp(0.0, 1.0),
        ));
        let size = [Spring::at(frame.size.w), Spring::at(frame.size.h)];
        self.overview.dragged = Some(Dragged { window: window.clone(), grip, size, full: frame.size });
        self.needs_redraw = true;
    }

    fn dragged_frame(&self) -> Option<Frame> {
        let dragged = self.overview.dragged.as_ref()?;
        let at = self.seat.get_pointer()?.current_location();
        let size = Size::from((dragged.size[0].value.max(1.0), dragged.size[1].value.max(1.0)));
        Some(Frame::new(at - Point::from((dragged.grip.x * size.w, dragged.grip.y * size.h)), size))
    }

    /// The desktop in the row at the top at a point, or the place for a new one.
    fn desk_under(&self, at: Point<f64, Logical>) -> Option<(usize, Option<u32>)> {
        self.overview.parts.iter().find_map(|(part, _)| {
            let screen = self.layer_screen(part)?;
            let inside = at - self.layer_place(part)?.to_f64();
            let places = with_states(part, |states| states.cached_state.get::<Places>().current().clone());
            let hit = places.desks.iter().find(|(_, frame, _)| frame.contains(inside)).map(|(id, ..)| Some(*id));
            hit.or_else(|| places.new.filter(|frame| frame.contains(inside)).map(|_| None)).map(|desk| (screen, desk))
        })
    }

    /// The desktop a window would land on now.
    pub fn drop_target(&self) -> Option<u32> {
        let dragged = self.overview.dragged.as_ref()?;
        let at = self.seat.get_pointer()?.current_location();
        let id = self.desk_under(at)?.1?;
        let (screen, index) = self.find_desk(id)?;
        (self.screens[screen].desks.row[index].is_plain() && state(&dragged.window).desk != Some(id)).then_some(id)
    }

    pub fn drop_in_overview(&mut self) {
        let frame = self.dragged_frame();
        let target = self.drop_target();
        let Some(dragged) = self.overview.dragged.take() else { return };
        let at = self.seat.get_pointer().unwrap().current_location();
        let window = dragged.window;
        // From here it goes to its place.
        if let Some(frame) = frame.filter(|_| !calm()) {
            state(&window).overview = Some(SpringRect::at(frame));
        }
        let there = self.screen_at(at);
        let desk = match (target, self.desk_under(at)) {
            (Some(id), _) => Some(id),
            (None, Some((screen, None))) => self.add_desk(screen),
            (None, None) if there != self.screen_of(&window) => Some(self.screens[there].desks.plain()),
            _ => None,
        };
        if let Some(id) = desk {
            self.send_to_desk(&window, id);
        }
        self.needs_redraw = true;
    }

}

/// Follows how fast something goes while fingers move it.
#[derive(Default)]
pub struct Pace {
    steps: Vec<(Instant, f64)>,
}

impl Pace {
    const MEMORY: Duration = Duration::from_millis(120);

    pub fn add(&mut self, value: f64) {
        let now = Instant::now();
        self.steps.retain(|(at, _)| now - *at < Self::MEMORY);
        self.steps.push((now, value));
    }

    /// How much it changes in a second. Fingers that rest have none.
    pub fn speed(&self) -> f64 {
        let now = Instant::now();
        let recent: Vec<_> = self.steps.iter().filter(|(at, _)| now - *at < Self::MEMORY).collect();
        let (Some((start, from)), Some((_, to))) = (recent.first(), recent.last()) else { return 0.0 };
        let time = (now - *start).as_secs_f64();
        if recent.len() < 2 || time < 0.004 { 0.0 } else { (to - from) / time }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn frame(x: f64, y: f64, w: f64, h: f64) -> Frame {
        Frame::new((x, y).into(), (w, h).into())
    }
    const AREA: (f64, f64, f64, f64) = (44.0, 60.0, 1832.0, 860.0);

    fn check(windows: &[Frame]) -> Vec<Frame> {
        let area = frame(AREA.0, AREA.1, AREA.2, AREA.3);
        let placed = arrange(windows, area);
        for (i, a) in placed.iter().enumerate() {
            assert!(a.loc.x >= area.loc.x - 0.5 && a.loc.x + a.size.w <= area.loc.x + area.size.w + 0.5, "{a:?}");
            assert!(a.loc.y >= area.loc.y - 0.5 && a.loc.y + a.size.h <= area.loc.y + area.size.h + 0.5, "{a:?}");
            let ratio = a.size.w / windows[i].size.w;
            assert!((a.size.h / windows[i].size.h - ratio).abs() < 1e-9 && ratio <= 1.0);
            assert!(placed[i + 1..].iter().all(|b| !a.overlaps(*b)), "{placed:?}");
        }
        placed
    }

    #[test]
    fn every_window_has_room_for_itself() {
        check(&[frame(100.0, 100.0, 900.0, 600.0)]);
        check(&[frame(100.0, 100.0, 900.0, 600.0), frame(140.0, 130.0, 900.0, 600.0)]);
        for count in 1..40 {
            let windows: Vec<_> = (0..count)
                .map(|i| frame((i * 37 % 800) as f64, (i * 53 % 400) as f64, 300.0 + (i * 97 % 900) as f64, 200.0 + (i * 71 % 700) as f64))
                .collect();
            check(&windows);
        }
    }

    #[test]
    fn they_stay_about_where_they_were() {
        let placed = check(&[
            frame(1000.0, 60.0, 800.0, 400.0), frame(60.0, 60.0, 800.0, 400.0),
            frame(60.0, 500.0, 800.0, 400.0), frame(1000.0, 500.0, 800.0, 400.0),
        ]);
        assert!(placed[1].loc.x < placed[0].loc.x && placed[2].loc.x < placed[3].loc.x);
        assert!(placed[0].loc.y < placed[3].loc.y && placed[1].loc.y < placed[2].loc.y);
    }

    #[test]
    fn small_windows_do_not_grow() {
        let placed = check(&[frame(500.0, 300.0, 300.0, 200.0)]);
        assert_eq!((placed[0].size.w, placed[0].size.h), (300.0, 200.0));
    }

    #[test]
    fn dialogs_go_along() {
        let moved = along(frame(150.0, 150.0, 100.0, 50.0), frame(100.0, 100.0, 400.0, 200.0), frame(0.0, 0.0, 200.0, 100.0));
        assert_eq!(moved, frame(25.0, 25.0, 50.0, 25.0));
    }
}
