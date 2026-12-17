//! What an app says about its windows through `larkspur-window-v1`, and the
//! order that follows: sheets stay on their window, palettes above everything,
//! and a window that must be answered first cannot be bypassed.

use smithay::{
    reexports::wayland_server::{
        backend::ClientId, protocol::wl_surface::WlSurface, Client, DataInit, Dispatch, DisplayHandle,
        GlobalDispatch, New, Resource, WEnum, Weak,
    },
    utils::{Logical, Point, Rectangle, SERIAL_COUNTER},
    wayland::{compositor::{get_region_attributes, with_states, Cacheable, RegionAttributes}, shell::xdg::ToplevelSurface},
};

use crate::{
    frame,
    keys::KeyFocus,
    protocols::window::{
        larkspur_window_manager_v1::{self, LarkspurWindowManagerV1},
        larkspur_window_v1::{self, Buttons, LarkspurWindowV1, Level, Role},
    },
    state::{ClientState, Larkspur, Role as ClientRole},
    window::{app_id_of, Window},
    windows::{clamp_size, request_size, state, Mode},
};

/// Stacking layers of Smithay's `Space`; ordinary windows are on 30.
const NORMAL: u8 = 30;
const FLOATING: u8 = 40;
/// No app nests sheets this deep; it only stops a malicious loop.
const DEPTH: usize = 16;

#[derive(Clone, Debug)]
pub struct Rules {
    /// The app speaks the protocol, so the server handles all window edges.
    pub extended: bool,
    pub level: Level,
    pub role: Role,
    pub sheet_parent: Option<Weak<WlSurface>>,
    /// What it was attached to, once it starts to close.
    last_parent: Option<Weak<WlSurface>>,
    /// The window of another program that this is a dialog for. Kept until the
    /// end: programs take their dialogs apart piece by piece.
    pub asked_by: Option<Weak<WlSurface>>,
    pub title_bar: i32,
    exclusions: RegionAttributes,
    /// `None` if the app never said, so all of them work.
    buttons: Option<Buttons>,
    /// Where they are: the middle of the first, and the distance between them.
    button_places: Option<(i32, i32, i32)>,
    pub document: Option<String>,
    pub edited: bool,
    /// With more than one, Command-W is for the app.
    pub tabs: u32,
}

impl Rules {
    /// The area of the window buttons in the window, with their width.
    pub fn button_area(&self) -> Option<(Rectangle<f64, Logical>, f64)> {
        let (x, y, spacing) = self.button_places.filter(|(.., spacing)| (1..100).contains(spacing))?;
        let side = spacing as f64;
        let corner = (x as f64 - side / 2.0, y as f64 - side / 2.0);
        Some((Rectangle::new(corner.into(), (3.0 * side, side).into()), side))
    }
}

impl Default for Rules {
    fn default() -> Self {
        Self {
            extended: false,
            level: Level::Normal,
            role: Role::Document,
            sheet_parent: None,
            last_parent: None,
            asked_by: None,
            title_bar: 0,
            exclusions: RegionAttributes::default(),
            buttons: None,
            button_places: None,
            document: None,
            edited: false,
            tabs: 0,
        }
    }
}

impl Cacheable for Rules {
    fn commit(&mut self, _: &DisplayHandle) -> Self {
        self.clone()
    }
    fn merge_into(self, into: &mut Self, _: &DisplayHandle) {
        *into = self;
    }
}

impl Rules {
    pub fn allow(&self, button: Buttons) -> bool {
        self.buttons.is_none_or(|b| b.contains(button))
    }
}

pub fn rules(window: &Window) -> Rules {
    let bar = window.bar();
    let mut rules = with_states(window.surface().wl_surface(), |states| states.cached_state.get::<Rules>().current().clone());
    if bar > 0 {
        (rules.title_bar, rules.exclusions) = (bar, RegionAttributes::default());
        rules.button_places = Some(frame::BUTTONS);
    }
    rules
}

/// What belongs to one app. X11 apps share a connection, so those also differ
/// by name.
pub type AppKey = (ClientId, Option<String>);

pub fn app(window: &Window) -> Option<AppKey> {
    let client = window.surface().wl_surface().client()?;
    // A dialog that another program shows for an app, such as the one to open
    // files, counts as part of that app.
    if let Some(parent) = asked_by(window) {
        if let Some(owner) = parent.client() {
            let id = is_shared(&owner).then(|| app_id_of(&parent));
            return Some((owner.id(), id));
        }
    }
    Some((client.id(), is_shared(&client).then(|| window.app_id())))
}

fn asked_by(window: &Window) -> Option<WlSurface> {
    rules(window).asked_by.and_then(|p| p.upgrade().ok())
}

/// Remembers for whom a dialog is, if that is another program.
pub fn parent_changed(toplevel: &ToplevelSurface) {
    let (surface, Some(parent)) = (toplevel.wl_surface(), toplevel.parent()) else { return };
    let asked_by = (parent.client().map(|c| c.id()) != surface.client().map(|c| c.id())).then(|| parent.downgrade());
    with_states(surface, |states| {
        let mut rules = states.cached_state.get::<Rules>();
        rules.pending().asked_by = asked_by.clone();
        rules.current().asked_by = asked_by;
    });
}

/// Whether many apps are behind this client, as with those for X11.
fn is_shared(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == ClientRole::X11)
}

pub fn is_sheet(window: &Window) -> bool {
    rules(window).sheet_parent.is_some_and(|p| p.upgrade().is_ok())
}

pub fn is_panel(window: &Window) -> bool {
    rules(window).role == Role::Panel
}

impl Larkspur {
    /// The window this one belongs to: a sheet's, or that of a dialog.
    pub fn parent_of(&self, window: &Window) -> Option<Window> {
        let surface = match rules(window).sheet_parent.and_then(|p| p.upgrade().ok()) {
            Some(surface) => surface,
            None => window.surface().parent().or_else(|| asked_by(window)).or_else(|| rules(window).last_parent.and_then(|p| p.upgrade().ok()))?,
        };
        self.window_for(&surface).filter(|parent| parent != window)
    }

    /// This window, its parent, and so on.
    pub fn line_of(&self, window: &Window) -> Vec<Window> {
        let mut line = vec![window.clone()];
        while let Some(parent) = self.parent_of(line.last().unwrap()) {
            if line.len() > DEPTH || line.contains(&parent) {
                break;
            }
            line.push(parent);
        }
        line
    }

    /// The window that a sheet is attached to in the end; itself if it is none.
    pub fn base_of(&self, window: &Window) -> Window {
        let mut base = window.clone();
        for _ in 0..DEPTH {
            match self.parent_of(&base).filter(|_| is_sheet(&base)) {
                Some(parent) => base = parent,
                None => break,
            }
        }
        base
    }

    fn sheet_of(&self, window: &Window) -> Option<Window> {
        self.space.elements().find(|w| is_sheet(w) && self.parent_of(w).as_ref() == Some(window)).cloned()
    }

    /// The window to answer before this one can be used.
    pub fn blocker(&self, window: &Window) -> Option<Window> {
        if let Some(sheet) = self.sheet_of(window) {
            return Some(sheet);
        }
        let line = self.line_of(window);
        let app_of = app(window);
        self.space
            .elements()
            .rev()
            .find(|w| rules(w).level == Level::Modal && app(w) == app_of)
            .filter(|modal| !line.contains(modal))
            .cloned()
    }

    /// Whether a point is where the app wants its window to be dragged.
    pub fn in_title_bar(&self, window: &Window, surface: &WlSurface, pos: Point<f64, Logical>) -> bool {
        let Some(frame) = self.drawn_frame(window) else { return false };
        // Menus are surfaces of their own, above the window.
        self.popups.find_popup(surface).is_none()
            && self.on_title_bar(window, pos)
            && !rules(window).exclusions.contains((pos - frame.loc).to_i32_floor::<i32>())
    }

    /// As `in_title_bar`, controls of the app included.
    pub fn on_title_bar(&self, window: &Window, pos: Point<f64, Logical>) -> bool {
        let height = rules(window).title_bar as f64;
        let frame = self.drawn_frame(window).filter(|_| height > 0.0);
        frame.is_some_and(|frame| Rectangle::new(frame.loc, (frame.size.w, height).into()).contains(pos))
    }

    // --- Order

    fn raise_with_children(&mut self, window: &Window, last: &[Window], depth: usize) {
        self.space.raise_element(window, false);
        if depth > DEPTH {
            return;
        }
        let mut children: Vec<_> =
            self.space.elements().filter(|w| self.parent_of(w).as_ref() == Some(window)).cloned().collect();
        // The branch that was asked for goes in front of its siblings.
        children.sort_by_key(|w| last.contains(w));
        for child in children {
            self.raise_with_children(&child, last, depth + 1);
        }
    }

    fn raise(&mut self, window: &Window) {
        let line = self.line_of(window);
        let root = line.last().unwrap().clone();
        self.raise_with_children(&root, &line, 0);
    }

    /// Brings a window to the front and gives it the keyboard, or what must be
    /// answered first. `None` clears focus.
    pub fn focus_window(&mut self, window: Option<Window>) {
        if let Some(window) = &window {
            self.show_desk_of(window);
        }
        let app_of = window.as_ref().and_then(app);
        let family = app_of.as_ref().map(|key| self.kin(key)).unwrap_or_default();
        self.hidden_apps.retain(|hidden| !family.contains(hidden));
        self.update_hidden(app_of.as_ref());
        let mut key = None;
        // A sheet that waits its turn leaves the keyboard to the one before it.
        let shown = window.and_then(|w| self.line_of(&w).into_iter().find(|w| self.is_shown(w)));
        if let Some(mut window) = shown {
            self.raise(&window);
            for _ in 0..DEPTH {
                let Some(blocker) = self.blocker(&window) else { break };
                window = blocker;
                self.raise(&window);
            }
            let wanted = self.key_for(window);
            // A panel leaves it to the desktop as well.
            if self.leaves_keyboard(&wanted) && self.desktop_in_use().is_some() && app(&wanted) == self.front_app {
                self.tell_windows();
                self.pointer_stale = true;
                self.needs_redraw = true;
                return;
            }
            key = Some(wanted);
        }
        self.give_keyboard(key);
    }

    fn leaves_keyboard(&self, window: &Window) -> bool {
        is_panel(window) && rules(window).level != Level::Modal && !is_sheet(window)
    }

    /// A panel leaves the keyboard to the window being worked in.
    fn key_for(&self, window: Window) -> Window {
        if !self.leaves_keyboard(&window) {
            return window;
        }
        let app_of = app(&window);
        let usable = |w: &Window| app(w) == app_of && self.blocker(w).is_none();
        let current = self.active_window().filter(|w| usable(w));
        let document = || self.space.elements().rev().find(|w| !is_panel(w) && usable(w)).cloned();
        current.or_else(document).unwrap_or(window)
    }

    fn give_keyboard(&mut self, key: Option<Window>) {
        self.key_window = key.clone();
        self.front_app = key.as_ref().and_then(app);
        self.main_window = key.as_ref().and_then(|key| {
            let base = self.base_of(key);
            if !is_panel(&base) {
                return Some(base);
            }
            let app_of = app(key);
            let current = self.main_window.take().filter(|w| app(w) == app_of && self.is_shown(w));
            current.or_else(|| self.space.elements().rev().find(|w| !is_panel(w) && app(w) == app_of).cloned())
        });
        for window in self.space.elements() {
            window.set_activated(Some(window) == key.as_ref() || Some(window) == self.main_window.as_ref());
            // The first configuration answers the first commit, and not before.
            let toplevel = window.surface();
            if toplevel.is_initial_configure_sent() {
                toplevel.send_pending_configure();
            }
        }
        let surface = key.map(|w| KeyFocus(w.surface().wl_surface().clone()));
        let keyboard = self.seat.get_keyboard().unwrap();
        if keyboard.current_focus() != surface && !self.keeps_keyboard_from(surface.as_ref().map(|s| &s.0)) {
            keyboard.set_focus(self, surface, SERIAL_COUNTER.next_serial());
        }
        self.tell_windows();
        self.pointer_stale = true;
        self.needs_redraw = true;
    }

    /// Tells apps which window is the main one and which have to wait.
    fn tell_windows(&self) {
        for window in self.all_windows() {
            let now = (self.main_window.as_ref() == Some(window), self.blocker(window).is_some());
            let mut st = state(window);
            if let Some(object) = st.extension.clone().filter(|_| st.told != Some(now)) {
                object.state(now.0 as u32, now.1 as u32);
                st.told = Some(now);
                let toplevel = window.surface();
                if toplevel.is_initial_configure_sent() {
                    toplevel.send_configure();
                }
            }
        }
    }

    /// The window to turn to when this one goes away.
    pub fn successor(&self, window: &Window) -> Option<Window> {
        let usable = |w: &&Window| *w != window && !is_panel(w) && !self.line_of(w).contains(window);
        let app_of = app(window);
        let parent = self.parent_of(window).filter(|w| self.is_shown(w));
        parent
            .or_else(|| self.space.elements().rev().find(|w| usable(w) && app(w) == app_of).cloned())
            .or_else(|| self.space.elements().rev().find(usable).cloned())
    }

    // --- Hiding

    pub fn is_shown(&self, window: &Window) -> bool {
        self.space.elements().any(|w| w == window)
    }

    fn should_hide(&self, window: &Window, active: Option<&AppKey>) -> bool {
        !self.is_on_desk(window) || self.is_kept_away(window, active)
    }

    /// Whether it would be out of sight even on the desktop in use.
    pub fn is_kept_away(&self, window: &Window, active: Option<&AppKey>) -> bool {
        let others = || self.all_windows().any(|w| app(w) == app(window) && rules(w).level != Level::Floating) || app(window).is_some_and(|key| self.has_desktop(&key));
        let idle = rules(window).level == Level::Floating && app(window).as_ref() != active && others();
        // Its window is in the Dock, or another sheet came first.
        let order = state(window).order;
        let line = self.line_of(window);
        let waits = is_sheet(window)
            && self.all_windows().any(|w| {
                w != window && is_sheet(w) && state(w).order < order && self.parent_of(w).as_ref() == line.get(1)
            });
        let hidden = app(window).is_some_and(|key| self.hidden_apps.contains(&key));
        hidden || idle || waits || line[1..].iter().any(|w| self.is_minimized(w))
            || line.get(1).is_some_and(|parent| line.len() < DEPTH && self.is_kept_away(parent, active))
    }

    /// Takes away windows that should not be seen now and brings back the others.
    pub fn update_hidden(&mut self, active: Option<&AppKey>) {
        let hide: Vec<_> = self.space.elements().filter(|w| self.should_hide(w, active)).cloned().collect();
        let show: Vec<_> = self.hidden.iter().filter(|(w, _)| !self.should_hide(w, active)).cloned().collect();
        for window in hide {
            let at = self.space.element_location(&window).unwrap_or_default();
            self.space.unmap_elem(&window);
            window.set_activated(false);
            window.surface().send_pending_configure();
            self.hidden.push((window, at));
        }
        for (window, at) in show {
            self.hidden.retain(|(w, _)| *w != window);
            self.space.map_element(window.clone(), at, false);
            if is_sheet(&window) {
                self.appear(&window);
            }
        }
    }

    // --- Arrival

    /// The app set new rules, or the window is about to open.
    pub fn rules_changed(&mut self, window: &Window) {
        // A child of a palette must not end up behind it.
        let floats = self.line_of(window).iter().any(|w| matches!(rules(w).level, Level::Floating | Level::Above));
        let layer = if floats { FLOATING } else { NORMAL };
        window.override_z_index(layer);
        let parent = self.parent_of(window);
        let old = self.active_window();
        // A new window takes over unless another app is in use.
        let opens = !window.surface().is_initial_configure_sent();
        // A dialog on another desktop does not take the user there.
        let is_elsewhere = parent.as_ref().is_some_and(|parent| !self.is_on_desk(parent)) && app(window) != self.front_app;
        let target = if opens && !is_elsewhere { Some(window.clone()) } else if opens { old } else { parent.or(old) };
        self.focus_window(target);
    }

    /// Finds a place for a window once its size is known.
    pub fn place_new(&mut self, window: &Window) {
        self.assign_desk(window);
        let mut size = window.geometry().size;
        let rules = rules(window);
        let screen = self.usable_area(match self.parent_of(window) {
            Some(parent) => self.screen_of(&parent),
            None => self.active_screen(),
        });
        let to = if is_sheet(window) {
            return self.place_sheets();
        } else if let Some(parent) = self.parent_of(window).and_then(|w| self.space.element_geometry(&w)) {
            parent.loc + Point::from(((parent.size.w - size.w) / 2, (parent.size.h - size.h) / 3))
        } else if rules.level == Level::Modal {
            screen.loc + Point::from(((screen.size.w - size.w) / 2, (screen.size.h - size.h) / 3))
        } else if rules.level == Level::Floating {
            let same = |w: &&Window| *w != window && rules_level(w) == Level::Floating;
            let step = 28 * self.space.elements().filter(same).count() as i32;
            screen.loc + Point::from((screen.size.w - size.w - 24 - step, 60 + step))
        } else if state(window).mode == Mode::Normal {
            // Not under the Dock or beyond an edge, if it can be made to fit.
            let fitting = clamp_size(window, (size.w.min(screen.size.w), size.h.min(screen.size.h)).into());
            if fitting != size {
                request_size(window, fitting);
                size = fitting;
            }
            self.space.element_location(window).unwrap_or(screen.loc)
        } else {
            return;
        };
        let room = (screen.size - size).to_point();
        let to = Point::from((to.x.clamp(screen.loc.x, screen.loc.x + room.x.max(0)), to.y.clamp(screen.loc.y, screen.loc.y + room.y.max(0))));
        self.relocate(window, to);
    }

    /// Keeps sheets on their windows, also while those move.
    pub fn place_sheets(&mut self) {
        let sheets: Vec<_> = self.space.elements().filter(|w| is_sheet(w)).cloned().collect();
        for sheet in sheets {
            let Some(parent) = self.parent_of(&sheet) else { continue };
            let Some(frame) = self.drawn_frame(&parent) else { continue };
            let full = state(&parent).mode == Mode::Fullscreen;
            let top = if full { 0 } else { rules(&parent).title_bar };
            let x = frame.loc.x + (frame.size.w - sheet.geometry().size.w as f64) / 2.0;
            let to = Point::from((x, frame.loc.y + top as f64)).to_i32_round();
            if self.space.element_location(&sheet) != Some(to) {
                self.relocate(&sheet, to);
            }
        }
    }
}

fn rules_level(window: &Window) -> Level {
    rules(window).level
}

// --- Protocol

impl GlobalDispatch<LarkspurWindowManagerV1, ()> for Larkspur {
    fn bind(
        _: &mut Self, _: &DisplayHandle, _: &Client, manager: New<LarkspurWindowManagerV1>, _: &(),
        init: &mut DataInit<'_, Self>,
    ) {
        init.init(manager, ());
    }
}

impl Dispatch<LarkspurWindowManagerV1, ()> for Larkspur {
    fn request(
        data: &mut Self, _: &Client, manager: &LarkspurWindowManagerV1,
        request: larkspur_window_manager_v1::Request, _: &(), _: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        let larkspur_window_manager_v1::Request::GetWindow { id, toplevel } = request else { return };
        let surface = data.xdg_shell_state.get_toplevel(&toplevel).map(|t| t.wl_surface().clone());
        let window = surface.as_ref().and_then(|s| data.window_for(s));
        let object = init.init(id, surface.as_ref().map(|s| s.downgrade()));
        let (Some(surface), Some(window)) = (surface, window) else { return };
        if state(&window).extension.is_some() {
            let error = larkspur_window_manager_v1::Error::AlreadyExtended;
            return manager.post_error(error, "this window already has a larkspur_window_v1");
        }
        state(&window).extension = Some(object);
        with_states(&surface, |states| states.cached_state.get::<Rules>().pending().extended = true);
    }
}

/// The surface of the window; `None` if that was gone before this was made.
type Owner = Option<Weak<WlSurface>>;

impl Dispatch<LarkspurWindowV1, Owner> for Larkspur {
    fn request(
        data: &mut Self, _: &Client, object: &LarkspurWindowV1, request: larkspur_window_v1::Request,
        owner: &Owner, _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_window_v1::{Error, Request};
        let invalid = || object.post_error(Error::InvalidValue, "unknown level, role or button set");
        let Some(surface) = owner.as_ref().and_then(|o| o.upgrade().ok()) else { return };
        let change = |change: &mut dyn FnMut(&mut Rules)| {
            with_states(&surface, |states| change(states.cached_state.get::<Rules>().pending()));
        };
        match request {
            Request::SetLevel { level: WEnum::Value(level) } => change(&mut |r| r.level = level),
            Request::SetRole { role: WEnum::Value(role) } => change(&mut |r| r.role = role),
            Request::SetLevel { .. } | Request::SetRole { .. } => invalid(),
            Request::SetSheetParent { parent } => {
                let parent = parent.and_then(|p| p.data::<Owner>().cloned().flatten()).and_then(|p| p.upgrade().ok());
                // Follow the chain of what was asked for, committed or not.
                let mut above = parent.clone();
                for _ in 0..DEPTH {
                    let Some(next) = above else { break };
                    if next == surface {
                        return object.post_error(Error::InvalidParent, "a window cannot be its own sheet");
                    }
                    above = with_states(&next, |states| states.cached_state.get::<Rules>().pending().sheet_parent.clone())
                        .and_then(|p| p.upgrade().ok());
                }
                change(&mut |r| r.sheet_parent = parent.as_ref().map(|p| p.downgrade()));
            }
            Request::SetTitleBar { height, exclusions } => {
                let region = exclusions.map(|r| get_region_attributes(&r)).unwrap_or_default();
                change(&mut |r| (r.title_bar, r.exclusions) = (height.max(0), region.clone()));
            }
            Request::SetButtons { enabled, x, y, spacing } => match enabled {
                WEnum::Value(buttons) => change(&mut |r| {
                    (r.buttons, r.button_places) = (Some(buttons), Some((x, y, spacing)));
                }),
                WEnum::Unknown(_) => invalid(),
            },
            Request::SetDocument { uri, edited } => {
                change(&mut |r| (r.document, r.edited) = (uri.clone(), edited != 0));
            }
            Request::SetTabs { count } => with_states(&surface, |states| {
                let mut rules = states.cached_state.get::<Rules>();
                rules.pending().tabs = count;
                rules.current().tabs = count;
            }),
            Request::RequestKeyboard => {
                let Some(window) = data.window_for(&surface).filter(|w| data.is_shown(w)) else { return };
                let active = data.active_window().is_some_and(|w| app(&w) == app(&window));
                if active && data.blocker(&window).is_none() {
                    data.give_keyboard(Some(window));
                }
            }
            Request::Activate => {
                let Some(window) = data.window_for(&surface) else { return };
                if data.front_app.is_none() || app(&window) != data.front_app {
                    return;
                }
                if data.is_minimized(&window) {
                    data.restore(&window);
                } else if window.surface().is_initial_configure_sent() {
                    data.focus_window(Some(window));
                }
            }
            Request::Destroy => {
                // Its parent takes over once it has closed.
                change(&mut |r| *r = Rules { last_parent: r.sheet_parent.take(), ..Rules::default() });
                if let Some(window) = data.window_for(&surface) {
                    state(&window).extension = None;
                }
            }
        }
    }
}

/// What in the rules affects other windows, to notice changes.
pub fn standing(window: &Window) -> (u8, u8, Option<WlSurface>) {
    let r = rules(window);
    (r.level as u8, r.role as u8, r.sheet_parent.and_then(|p| p.upgrade().ok()))
}
