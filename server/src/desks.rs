//! Spaces: the desktops of a screen lie side by side in a row, and a window
//! that fills the screen has a place of its own among them.
//!
//! `Larkspur::space` only holds the windows that can be seen. Those of other
//! desktops are in `hidden`, and are drawn from there while the row moves.

use std::{
    collections::HashMap,
    sync::atomic::{AtomicU32, Ordering},
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use smithay::{
    backend::renderer::element::Id,
    utils::{Logical, Point},
};

use crate::{
    settings::calm,
    rules::{app, is_panel},
    shortcuts::{read_settings, write_settings},
    spring::Spring,
    state::Larkspur,
    window::Window,
    windows::{state, Mode},
};

/// Between two of them while they pass by.
const GAP: f64 = 48.0;
/// How long it takes to get to the next one.
const TURN: f64 = 0.46;
const FADE: f64 = 0.25;
/// How long a window is held against the edge of the screen before the next
/// desktop comes, and the one after that.
const PUSH: Duration = Duration::from_millis(700);
/// So that the row stays usable, and a mistake does not fill the memory.
pub const MOST: usize = 16;

static LAST: AtomicU32 = AtomicU32::new(0);

pub struct Desk {
    /// Never used twice.
    pub id: u32,
    /// What fills the screen here. A plain desktop has none.
    pub window: Option<Window>,
    /// Where that window was before.
    origin: Option<u32>,
    /// For the wallpaper, as two of them can be seen at once.
    pub backdrop: [Id; 2],
}

impl Desk {
    fn new(window: Option<Window>, origin: Option<u32>) -> Self {
        Self::with_id(LAST.fetch_add(1, Ordering::Relaxed) + 1, window, origin)
    }
    fn with_id(id: u32, window: Option<Window>, origin: Option<u32>) -> Self {
        Self { id, window, origin, backdrop: [Id::new(), Id::new()] }
    }
    pub fn is_plain(&self) -> bool {
        self.window.is_none()
    }
}

/// The row of one screen.
pub struct Desks {
    pub row: Vec<Desk>,
    pub current: usize,
    /// What the screen shows, counted in desktops from the left. It is on its
    /// way to `current` unless fingers hold it.
    pub place: Spring,
    pub held: bool,
    /// The desktop still seen behind a window that grows to fill the screen.
    pub under: Option<u32>,
    /// With less motion, the last one fades away instead.
    fade: Option<(u32, Spring)>,
    /// The plain one that was last in use.
    used: u32,
}

impl Desks {
    pub fn new(count: usize) -> Self {
        let row: Vec<_> = (0..count.clamp(1, MOST)).map(|_| Desk::new(None, None)).collect();
        Self { used: row[0].id, row, current: 0, place: Spring::at(0.0), held: false, under: None, fade: None }
    }

    pub fn now(&self) -> &Desk {
        &self.row[self.current]
    }

    pub fn index(&self, id: u32) -> Option<usize> {
        self.row.iter().position(|desk| desk.id == id)
    }

    /// The plain desktop in use, or the one to go back to.
    pub fn plain(&self) -> u32 {
        let known = self.index(self.used).filter(|i| self.row[*i].is_plain());
        known.or_else(|| self.row.iter().position(Desk::is_plain)).map_or(self.now().id, |i| self.row[i].id)
    }

    pub fn plain_count(&self) -> usize {
        self.row.iter().filter(|desk| desk.is_plain()).count()
    }

    pub fn is_moving(&self) -> bool {
        self.held || self.place.value != self.current as f64 || self.fade.is_some()
    }

    fn shift(&mut self, by: f64) {
        self.place.value += by;
        self.place.target += by;
    }

    /// Adds one without moving what is seen.
    fn insert(&mut self, at: usize, desk: Desk) {
        self.row.insert(at, desk);
        if at <= self.current {
            self.current += 1;
            self.shift(1.0);
        }
    }

    /// Takes one away. If it was in use, its neighbour on the left is now.
    fn remove(&mut self, at: usize) -> Desk {
        let desk = self.row.remove(at);
        if at < self.current {
            self.current -= 1;
            self.shift(-1.0);
        } else if at == self.current {
            self.current = at.saturating_sub(1);
            self.place = Spring::at(self.current as f64);
        }
        for gone in [&mut self.under] {
            gone.take_if(|id| *id == desk.id);
        }
        self.fade.take_if(|(id, _)| *id == desk.id);
        desk
    }

    /// Puts one elsewhere in the row. The screen goes on showing the same.
    fn reorder(&mut self, from: usize, to: usize) {
        let now = self.now().id;
        let desk = self.row.remove(from);
        self.row.insert(to.min(self.row.len()), desk);
        self.current = self.index(now).unwrap_or(0);
        self.place = Spring::at(self.current as f64);
    }

    /// Where a desktop is drawn, in widths of the screen from the left, and how
    /// clearly. `None` if it is out of sight.
    fn look(&self, id: u32) -> Option<(f64, f32)> {
        if self.under == Some(id) {
            return Some((0.0, 1.0));
        }
        if let Some((_, fade)) = self.fade.as_ref().filter(|(old, _)| *old == id) {
            return Some((0.0, fade.value.clamp(0.0, 1.0) as f32));
        }
        let away = self.index(id)? as f64 - self.place.value;
        (away.abs() < 0.9995).then_some((away, 1.0))
    }

    /// How much of what is seen are plain desktops, from 0 to 1.
    pub fn plain_share(&self) -> f64 {
        let seen = |i: usize| (1.0 - (i as f64 - self.place.value).abs()).max(0.0);
        let shares = || self.row.iter().enumerate().map(|(i, desk)| (seen(i), desk.is_plain()));
        let all: f64 = shares().map(|(share, _)| share).sum();
        if all <= 0.0 { 1.0 } else { shares().filter(|(_, plain)| *plain).map(|(share, _)| share).sum::<f64>() / all }
    }

    fn turn(&mut self, to: usize) {
        let old = self.now().id;
        self.current = to;
        self.under = None;
        if self.now().is_plain() {
            self.used = self.now().id;
        }
        if calm() {
            self.place = Spring::at(to as f64);
            let mut fade = Spring::at(1.0);
            fade.target = 0.0;
            self.fade = Some((old, fade));
        } else {
            self.place.target = to as f64;
        }
    }

    /// Shows one at once, as nobody can tell the difference.
    fn jump(&mut self, to: usize) {
        self.turn(to);
        self.place = Spring::at(to as f64);
        self.fade = None;
    }

    fn advance(&mut self, dt: f64) -> bool {
        if let Some((_, fade)) = &mut self.fade {
            fade.step(dt, FADE);
            if fade.value < 0.01 {
                self.fade = None;
            }
            return true;
        }
        if self.held {
            return false;
        }
        self.place.target = self.current as f64;
        if self.place.settled(0.0005) {
            let arrived = self.place.value != self.place.target;
            self.place = Spring::at(self.place.target);
            return arrived;
        }
        self.place.step(dt, TURN);
        true
    }
}

/// The desktops of a screen that was unplugged, to be put back when it returns.
pub struct Parked {
    order: Vec<u32>,
    current: u32,
}

/// What is remembered from one day to the next: how many desktops a screen has.
#[derive(Default, Serialize, Deserialize, Clone, PartialEq)]
#[serde(default)]
pub struct Saved {
    desktops: HashMap<String, usize>,
}

/// A window, where it is and how it is drawn while the row moves.
pub struct Seen {
    pub window: Window,
    pub at: Option<Point<i32, Logical>>,
    /// How far it is moved to the right, in points.
    pub offset: f64,
    pub opacity: f32,
}

/// A window that the mouse carries, and since when it pushes against an edge.
pub struct Carried {
    pub window: Window,
    pub push: Option<(i32, Instant)>,
}

impl Larkspur {
    // --- Which is which

    /// The screen that has a desktop, and its place there.
    pub fn find_desk(&self, id: u32) -> Option<(usize, usize)> {
        self.screens.iter().enumerate().find_map(|(i, screen)| Some((i, screen.desks.index(id)?)))
    }

    /// Whether a window fills this screen and has it for itself.
    pub fn is_full(&self, screen: usize) -> bool {
        self.screens.get(screen).is_some_and(|s| !s.desks.now().is_plain())
    }

    /// A window, its sheets and its dialogs, which all go together.
    pub fn family_of(&self, window: &Window) -> Vec<Window> {
        let root = self.line_of(window).pop();
        self.all_windows().filter(|w| self.line_of(w).pop() == root).cloned().collect()
    }

    pub fn is_on_desk(&self, window: &Window) -> bool {
        let (desk, everywhere) = { let st = state(window); (st.desk, st.everywhere) };
        let Some(desk) = desk else { return true };
        match self.find_desk(desk) {
            Some((screen, _)) if everywhere => !self.is_full(screen),
            Some((screen, index)) => self.screens[screen].desks.current == index,
            None => true,
        }
    }

    pub fn put_on_desk(&mut self, window: &Window, id: u32) {
        for member in self.family_of(window) {
            state(&member).desk = Some(id);
        }
    }

    /// Where new windows go on a screen.
    fn open_desk(&self, screen: usize) -> u32 {
        self.screens[screen].desks.plain()
    }

    /// Gives a window that is about to open its desktop.
    pub fn assign_desk(&mut self, window: &Window) {
        if state(window).desk.is_some() {
            return;
        }
        let parent = self.parent_of(window);
        let screen = match &parent {
            Some(parent) => self.screen_of(parent),
            None => self.active_screen(),
        };
        let floats = is_panel(window) || crate::rules::rules(window).level != crate::protocols::window::larkspur_window_v1::Level::Normal;
        let desk = match parent.and_then(|parent| state(&parent).desk) {
            Some(desk) => desk,
            // Palettes lie on what fills the screen. Anything else would hide it.
            None if floats => self.screens[screen].desks.now().id,
            None => self.open_desk(screen),
        };
        state(window).desk = Some(desk);
        if !self.is_on_desk(window) {
            let is_in_use = self.key_window.as_ref() == Some(window) || app(window) == self.front_app;
            if is_in_use {
                self.focus_window(Some(window.clone()));
            } else {
                self.update_hidden(self.front_app.clone().as_ref());
            }
        }
    }

    // --- Going from one to another

    /// Shows another desktop, without giving its windows the keyboard.
    fn turn_to(&mut self, screen: usize, index: usize) {
        let desks = &mut self.screens[screen].desks;
        if index == desks.current || index >= desks.row.len() {
            return;
        }
        let carried = self.carried.as_ref().map(|carried| carried.window.clone());
        if carried.is_some() && !desks.row[index].is_plain() {
            return;
        }
        desks.turn(index);
        let id = desks.now().id;
        if let Some(window) = carried {
            self.put_on_desk(&window, id);
        }
        self.close_menu();
        self.update_hidden(self.front_app.clone().as_ref());
        self.pointer_stale = true;
        self.needs_redraw = true;
    }

    pub fn go_to_desk(&mut self, screen: usize, index: usize) {
        if self.screens.get(screen).is_none_or(|s| s.desks.current == index || index >= s.desks.row.len()) {
            return;
        }
        self.turn_to(screen, index);
        self.focus_desk(screen);
    }

    /// The next one to the left or right on the screen where the mouse is.
    pub fn step_desk(&mut self, by: i32) {
        let screen = self.pointer_screen();
        let desks = &self.screens[screen].desks;
        let to = desks.current as i32 + by;
        if to >= 0 && (to as usize) < desks.row.len() {
            self.go_to_desk(screen, to as usize);
        }
    }

    /// One of the plain desktops, counted from 0.
    pub fn go_to_desktop(&mut self, number: usize) {
        let screen = self.pointer_screen();
        let mut plain = self.screens[screen].desks.row.iter().enumerate().filter(|(_, desk)| desk.is_plain());
        if let Some((index, _)) = plain.nth(number) {
            self.go_to_desk(screen, index);
        }
    }

    pub fn pointer_screen(&self) -> usize {
        self.screen_at(self.seat.get_pointer().unwrap().current_location())
    }

    /// The window in front on a screen gets the keyboard. Without any, the app
    /// in use stays so.
    pub fn focus_desk(&mut self, screen: usize) {
        if let Some(carried) = &self.carried {
            let window = carried.window.clone();
            return self.focus_window(Some(window));
        }
        let front = self.space.elements().rev().find(|w| !is_panel(w) && self.screen_of(w) == screen).cloned();
        let stays = front.is_none().then(|| self.front_app.clone()).flatten();
        self.focus_window(front);
        if let Some(key) = stays {
            self.stay_with(key);
        }
    }

    /// Goes where a window is.
    pub fn show_desk_of(&mut self, window: &Window) {
        if self.is_on_desk(window) {
            return;
        }
        let place = state(window).desk.and_then(|id| self.find_desk(id));
        if let Some((screen, index)) = place {
            let index = match state(window).everywhere {
                true => self.screens[screen].desks.index(self.open_desk(screen)).unwrap_or(index),
                false => index,
            };
            self.turn_to(screen, index);
        }
    }

    // --- Windows that fill the screen

    /// Gives a window that now fills a screen its own place, next to the
    /// desktop it came from.
    pub fn make_full_desk(&mut self, window: &Window, screen: usize) {
        let was_seen = self.is_on_desk(window);
        let from = state(window).desk;
        let origin = from.filter(|id| self.find_desk(*id).is_some()).unwrap_or_else(|| self.open_desk(screen));
        let there = self.find_desk(origin).filter(|(s, _)| *s == screen).map(|(_, index)| index);
        let desk = Desk::new(Some(window.clone()), Some(origin));
        let id = desk.id;
        let desks = &mut self.screens[screen].desks;
        let before = desks.now().id;
        let at = there.unwrap_or(desks.current) + 1;
        desks.insert(at, desk);
        self.put_on_desk(window, id);
        if was_seen {
            let desks = &mut self.screens[screen].desks;
            desks.jump(at);
            desks.under = Some(before);
        }
        self.update_hidden(self.front_app.clone().as_ref());
        self.needs_redraw = true;
    }

    /// The window no longer fills the screen, or is gone: back to where it was.
    pub fn leave_full_desk(&mut self, window: &Window) {
        let is_its = |desk: &Desk| desk.window.as_ref() == Some(window);
        let place = self.screens.iter().enumerate().find_map(|(i, s)| Some((i, s.desks.row.iter().position(is_its)?)));
        let Some((screen, index)) = place else { return };
        let desks = &self.screens[screen].desks;
        let was_current = desks.current == index;
        let origin = desks.row[index].origin.filter(|id| self.find_desk(*id).is_some());
        // A plain one next to it, if its own is gone.
        let left = || (0..index).rev().chain(index..desks.row.len()).find(|i| desks.row[*i].is_plain());
        let target = origin.or_else(|| left().map(|i| desks.row[i].id)).unwrap_or_else(|| desks.plain());
        let gone = self.screens[screen].desks.remove(index).id;
        let members: Vec<_> = self.all_windows().filter(|w| state(w).desk == Some(gone)).cloned().collect();
        members.iter().for_each(|member| state(member).desk = Some(target));
        if was_current {
            let desks = &mut self.screens[screen].desks;
            let to = desks.index(target).unwrap_or(desks.current);
            desks.jump(to);
        }
        self.update_hidden(self.front_app.clone().as_ref());
        self.needs_redraw = true;
    }

    // --- Changing the row

    pub fn add_desk(&mut self, screen: usize) -> Option<u32> {
        let desks = &mut self.screens.get_mut(screen)?.desks;
        if desks.row.len() >= MOST {
            return None;
        }
        let desk = Desk::new(None, None);
        let id = desk.id;
        desks.insert(desks.row.len(), desk);
        self.save_desks();
        self.needs_redraw = true;
        Some(id)
    }

    /// Closes a desktop; its windows go to the one beside it. The last one
    /// stays. What fills a screen becomes a window again.
    pub fn remove_desk(&mut self, id: u32) {
        let Some((screen, index)) = self.find_desk(id) else { return };
        let desks = &self.screens[screen].desks;
        if let Some(window) = desks.row[index].window.clone() {
            return self.leave_fullscreen(&window);
        }
        let beside = (0..index).rev().chain(index + 1..desks.row.len()).find(|i| desks.row[*i].is_plain());
        let Some(beside) = beside.map(|i| desks.row[i].id) else { return };
        let was_current = desks.current == index;
        let members: Vec<_> = self.all_windows().filter(|w| state(w).desk == Some(id)).cloned().collect();
        members.iter().for_each(|member| state(member).desk = Some(beside));
        let desks = &mut self.screens[screen].desks;
        desks.remove(index);
        if was_current {
            let to = desks.index(beside).unwrap_or(desks.current);
            desks.jump(to);
        }
        self.update_hidden(self.front_app.clone().as_ref());
        self.save_desks();
        if was_current && self.active_window().is_none() {
            self.focus_desk(screen);
        }
        self.needs_redraw = true;
    }

    pub fn move_desk(&mut self, id: u32, to: usize) {
        let Some((screen, index)) = self.find_desk(id) else { return };
        self.screens[screen].desks.reorder(index, to);
        self.needs_redraw = true;
    }

    /// Takes a window to a desktop, which may be on another screen.
    pub fn send_to_desk(&mut self, window: &Window, id: u32) {
        let Some((screen, index)) = self.find_desk(id) else { return };
        if !self.screens[screen].desks.row[index].is_plain() || state(window).mode == Mode::Fullscreen {
            return;
        }
        let from = self.screen_of(window);
        if from != screen {
            let origin = self.area(from).loc;
            for member in self.family_of(window) {
                self.settle(&member, screen, |frame| smithay::utils::Rectangle::new(frame.loc - origin, frame.size), true);
                state(&member).away = None;
            }
        }
        self.put_on_desk(window, id);
        let had_focus = self.active_window().is_some_and(|w| self.family_of(window).contains(&w));
        self.update_hidden(self.front_app.clone().as_ref());
        if had_focus && !self.is_on_desk(window) {
            self.focus_desk(from);
        }
        self.needs_redraw = true;
    }

    fn save_desks(&self) {
        let mut saved = read_settings::<Saved>("spaces").unwrap_or_default();
        for screen in self.screens.iter().filter(|s| !s.identity.is_empty()) {
            saved.desktops.insert(screen.identity.clone(), screen.desks.plain_count());
        }
        write_settings("spaces", &saved);
    }

    /// The row of a screen that was just connected.
    pub fn desks_for(identity: &str) -> Desks {
        let saved = read_settings::<Saved>("spaces").unwrap_or_default();
        Desks::new(saved.desktops.get(identity).copied().unwrap_or(1))
    }

    // --- Screens that come and go

    /// After windows of a screen that is gone have moved to the first one: what
    /// was seen there is seen here, and its other desktops join the row.
    pub fn keep_desks(&mut self, lost: Vec<(String, Desks)>) {
        for (identity, desks) in lost {
            let current = desks.now().id;
            // What filled that screen fills this one, in a place of its own.
            let goes_along = |desk: &Desk| desk.id != current || !desk.is_plain();
            let here = self.open_desk(0);
            let order = desks.row.iter().map(|desk| desk.id).collect();
            if !identity.is_empty() {
                self.screens.parked.insert(identity, Parked { order, current });
            }
            for desk in desks.row.into_iter().filter(goes_along) {
                let is_empty = desk.is_plain() && !self.all_windows().any(|w| state(w).desk == Some(desk.id));
                if !is_empty {
                    let row = &mut self.screens[0].desks;
                    row.insert(row.row.len(), desk);
                }
            }
            for window in self.all_windows() {
                let mut st = state(window);
                if st.desk == Some(current) && self.find_desk(current).is_none() {
                    if let Some(away) = &mut st.away {
                        away.desk = Some(current);
                    }
                    st.desk = Some(here);
                }
            }
        }
        self.update_hidden(self.front_app.clone().as_ref());
    }

    /// A screen is back: so are its desktops, wherever they were meanwhile.
    pub fn return_desks(&mut self, screen: usize) {
        let identity = self.screens[screen].identity.clone();
        let Some(parked) = self.screens.parked.remove(&identity) else { return };
        let mut row = Vec::new();
        for id in parked.order {
            match self.find_desk(id) {
                Some((there, _)) if there == screen => {}
                Some((there, index)) => row.push(self.screens[there].desks.remove(index)),
                // A full-screen window may have ended since; a desktop stays.
                None => row.push(Desk::with_id(id, None, None)),
            }
        }
        if row.iter().any(Desk::is_plain) {
            let desks = &mut self.screens[screen].desks;
            desks.row = row;
            desks.used = desks.row.iter().find(|desk| desk.is_plain()).unwrap().id;
            let current = desks.index(parked.current).unwrap_or(0);
            desks.jump(current);
        }
    }

    // --- All the time

    /// Sees to it that every window is where it can be found.
    pub fn check_desks(&mut self) {
        for screen in 0..self.screens.len() {
            let ended = self.screens[screen].desks.row.iter().find_map(|desk| {
                let window = desk.window.as_ref()?;
                let is_over = !self.all_windows().any(|w| w == window) || state(window).mode != Mode::Fullscreen;
                is_over.then(|| window.clone())
            });
            if let Some(window) = ended {
                self.leave_full_desk(&window);
            }
            // Its app was hidden: what is there to see is a desktop.
            let full = self.screens[screen].desks.now().window.clone();
            if full.is_some_and(|window| !self.is_shown(&window)) {
                let to = self.open_desk(screen);
                if let Some(index) = self.screens[screen].desks.index(to) {
                    self.go_to_desk(screen, index);
                }
            }
        }
        if self.carried.is_none() {
            let shown: Vec<_> = self.space.elements().filter(|w| self.parent_of(w).is_none()).cloned().collect();
            for window in shown {
                self.adopt(&window);
            }
        }
    }

    /// A window that was moved to another screen belongs to what is there.
    fn adopt(&mut self, window: &Window) {
        let Some(desk) = state(window).desk else { return };
        let screen = self.screen_of(window);
        if self.find_desk(desk).is_some_and(|(there, _)| there == screen) {
            return;
        }
        let to = self.open_desk(screen);
        self.put_on_desk(window, to);
        if !self.is_on_desk(window) {
            self.focus_window(Some(window.clone()));
        }
    }

    /// The mouse carries a window. At the edge of the screen it is taken along
    /// to the next desktop after a moment.
    pub fn carry(&mut self, window: &Window, at: Point<f64, Logical>) {
        let screen = self.screen_at(at);
        let area = self.area(screen).to_f64();
        let side = match at.x {
            x if x - area.loc.x < 1.0 => -1,
            x if area.loc.x + area.size.w - x < 2.0 => 1,
            _ => 0,
        };
        let beyond = at + Point::from((3.0 * side as f64, 0.0));
        let is_outside = side != 0 && (0..self.screens.len()).all(|i| !self.area(i).to_f64().contains(beyond));
        let old = self.carried.take().and_then(|carried| carried.push);
        let push = is_outside.then(|| old.filter(|(to, _)| *to == side).unwrap_or((side, Instant::now())));
        self.carried = Some(Carried { window: window.clone(), push });
    }

    pub fn put_down(&mut self) {
        self.carried = None;
    }

    /// Returns whether something still moves, or waits.
    pub fn advance_desks(&mut self, dt: f64) -> bool {
        let mut moving = false;
        for screen in self.screens.iter_mut() {
            let moves = screen.desks.advance(dt);
            self.pointer_stale |= moves;
            moving |= moves;
            let under = screen.desks.now().window.as_ref().is_some_and(|window| {
                let st = state(window);
                st.visual.is_some() || st.dissolve.is_some() || st.opacity.value < 1.0
            });
            if !under {
                screen.desks.under = None;
            }
        }
        if let Some((side, since)) = self.carried.as_ref().and_then(|carried| carried.push) {
            moving = true;
            if since.elapsed() >= PUSH {
                self.step_desk(side);
                if let Some(carried) = &mut self.carried {
                    carried.push = Some((side, Instant::now()));
                }
            }
        }
        moving
    }

    /// How a window is drawn on a screen, if it is at all.
    fn look_of(&self, window: &Window, screen: usize) -> Option<(f64, f32)> {
        let (desk, everywhere) = { let st = state(window); (st.desk, st.everywhere) };
        let place = desk.and_then(|id| self.find_desk(id));
        let is_carried = self.carried.as_ref().is_some_and(|carried| self.line_of(window).contains(&carried.window));
        // One that reaches over from the screen beside it does not go along.
        let (Some(desk), Some((there, _))) = (desk.filter(|_| !is_carried), place) else { return Some((0.0, 1.0)) };
        if there != screen {
            return self.is_shown(window).then_some((0.0, 1.0));
        }
        let desks = &self.screens[screen].desks;
        let (away, opacity) = if everywhere {
            let full = desks.row.iter().any(|desk| !desk.is_plain() && desks.look(desk.id).is_some());
            let plain = desks.row.iter().filter(|desk| desk.is_plain()).find_map(|desk| desks.look(desk.id));
            if full { plain? } else { (0.0, 1.0) }
        } else {
            desks.look(desk)?
        };
        Some(((away * (self.area(screen).size.w as f64 + GAP)), opacity))
    }

    /// The windows to draw on a screen, the one in front first.
    pub fn seen_on(&self, screen: usize) -> Vec<Seen> {
        let shown = self.space.elements().rev().map(|w| (w, self.space.element_location(w)));
        let is_moving = self.screens[screen].desks.is_moving() || self.screens[screen].desks.under.is_some();
        let active = self.front_app.as_ref();
        let away = self.hidden.iter().rev().filter(|(w, _)| is_moving && !self.is_kept_away(w, active));
        let mut seen: Vec<_> = shown
            .chain(away.map(|(w, at)| (w, Some(*at))))
            .filter_map(|(window, at)| {
                let (offset, opacity) = self.look_of(window, screen)?;
                Some(Seen { window: window.clone(), at, offset, opacity })
            })
            .collect();
        // What fades away lies in front of what takes its place.
        seen.sort_by_key(|seen| seen.opacity >= 1.0);
        seen
    }

    /// How far each desktop that can be seen is moved to the right.
    pub fn plain_offsets(&self, screen: usize) -> Vec<f64> {
        let desks = &self.screens[screen].desks;
        let width = self.area(screen).size.w as f64 + GAP;
        desks.row.iter().filter(|desk| desk.is_plain()).filter_map(|desk| Some(desks.look(desk.id)?.0 * width)).collect()
    }

    /// The wallpapers to draw, and how far each is moved to the right.
    pub fn backdrops(&self, screen: usize) -> Vec<(&[Id; 2], f64)> {
        let desks = &self.screens[screen].desks;
        let width = self.area(screen).size.w as f64 + GAP;
        let in_row = |desk: &&Desk| desks.under != Some(desk.id) && desks.fade.as_ref().is_none_or(|(old, _)| *old != desk.id);
        desks.row.iter().filter(in_row).filter_map(|desk| Some((&desk.backdrop, desks.look(desk.id)?.0 * width))).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ids(desks: &Desks) -> Vec<u32> {
        desks.row.iter().map(|desk| desk.id).collect()
    }

    #[test]
    fn what_is_seen_stays_when_the_row_changes() {
        let mut desks = Desks::new(3);
        let [a, b, c] = ids(&desks)[..] else { panic!() };
        desks.jump(1);
        desks.insert(0, Desk::new(None, None));
        assert_eq!((desks.now().id, desks.place.value), (b, 2.0));
        desks.remove(0);
        assert_eq!((desks.now().id, desks.place.value), (b, 1.0));
        desks.reorder(0, 2);
        assert_eq!((ids(&desks), desks.now().id, desks.place.value), (vec![b, c, a], b, 0.0));
        desks.remove(1);
        assert_eq!((desks.now().id, desks.current), (b, 0));
    }

    #[test]
    fn the_neighbour_takes_over() {
        let mut desks = Desks::new(3);
        let [a, b, c] = ids(&desks)[..] else { panic!() };
        desks.jump(2);
        desks.remove(2);
        assert_eq!(desks.now().id, b);
        desks.jump(0);
        desks.remove(0);
        assert_eq!((desks.now().id, desks.current), (b, 0));
        assert!(desks.index(a).is_none() && desks.index(c).is_none());
        assert_eq!(desks.plain(), b);
    }

    #[test]
    fn two_are_seen_on_the_way() {
        let mut desks = Desks::new(3);
        let [a, b, c] = ids(&desks)[..] else { panic!() };
        desks.place = Spring::at(0.25);
        assert_eq!(desks.look(a), Some((-0.25, 1.0)));
        assert_eq!(desks.look(b), Some((0.75, 1.0)));
        assert_eq!(desks.look(c), None);
        desks.place = Spring::at(0.0);
        assert_eq!((desks.look(a), desks.look(b)), (Some((0.0, 1.0)), None));
    }

    #[test]
    fn the_bar_goes_along_with_the_desktop() {
        let mut desks = Desks::new(2);
        assert_eq!(desks.plain_share(), 1.0);
        desks.place = Spring::at(0.5);
        assert_eq!(desks.plain_share(), 1.0);
    }

    #[test]
    fn it_arrives() {
        let mut desks = Desks::new(2);
        desks.place.target = 1.0;
        desks.current = 1;
        let steps = (0..240).take_while(|_| desks.advance(1.0 / 120.0)).count();
        assert!((20..120).contains(&steps), "{steps}");
        assert_eq!(desks.place.value, 1.0);
    }
}
