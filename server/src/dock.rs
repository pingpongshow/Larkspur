//! The Dock as the window server sees it: where it lies, when it hides, and
//! the pictures of minimized windows that are drawn on it.
//!
//! The shell draws the Dock and says where each picture belongs. The pictures
//! themselves stay live and are drawn here, so no app's content ever reaches
//! the shell.

use std::time::{Duration, Instant};

use smithay::{
    desktop::{layer_map_for_output, LayerSurface},
    reexports::wayland_server::{
        backend::{ClientId, ObjectId},
        protocol::wl_surface::WlSurface,
        Client, DataInit, Dispatch, DisplayHandle, Resource, Weak,
    },
    utils::{IsAlive, Logical, Point, Rectangle},
    wayland::{
        compositor::{with_states, Cacheable},
        shell::wlr_layer::{KeyboardInteractivity, Layer, LayerSurfaceCachedState},
    },
};

use crate::{
    capture::is_capture_surface,
    settings::calm,
    shortcuts::read_settings,
    protocols::shell::{
        larkspur_shell_v1::Edge,
        larkspur_shell_window_v1::{self, LarkspurShellWindowV1},
    },
    rules::app,
    spring::Frame,
    state::Larkspur,
    window::Window,
    windows::state,
};

/// How long the mouse rests at the edge before a hidden Dock comes, and before
/// the Dock moves to another screen.
const REVEAL: Duration = Duration::from_millis(120);
const MOVE: Duration = Duration::from_millis(500);
/// After a crash the Dock has this long to come back before we show the
/// minimized windows ourselves.
const ABSENCE: Duration = Duration::from_secs(5);
/// Beyond its thickness, to take its shadow off the screen as well.
const CLEARANCE: f64 = 4.0;

pub struct Dock {
    pub surface: WlSurface,
    pub edge: Edge,
    thickness: f64,
    hides: bool,
    /// It asked for the keyboard.
    has_keyboard: bool,
}

/// What else there is to know about the Dock, also while there is none.
#[derive(Default)]
pub struct DockState {
    pub dock: Option<Dock>,
    /// It was there, and has been gone since.
    lost: Option<Instant>,
    /// The screen against whose edge the mouse is pushed.
    push: Option<(usize, Instant)>,
    /// The screen it is to move to. The time is when it was asked to.
    to: Option<(String, Option<Instant>)>,
    /// Windows shrink into it, instead of curving into it like smoke into a magic lamp.
    pub scales: bool,
}

/// What a surface of the shell is.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Part {
    Bar,
    Dock,
    /// The picture under the mouse during a drag.
    Loose,
    /// What the shell shows over the windows while all of them can be seen.
    Overview,
}

/// The places for pictures on the Dock's surface, by the window's surface.
#[derive(Clone, Default, Debug)]
pub struct Slots(Vec<(ObjectId, Rectangle<f64, Logical>)>);

impl Cacheable for Slots {
    fn commit(&mut self, _: &DisplayHandle) -> Self {
        self.clone()
    }
    fn merge_into(self, into: &mut Self, _: &DisplayHandle) {
        *into = self;
    }
}

/// What of the Dock's settings concerns us.
#[derive(serde::Deserialize)]
struct Choices {
    #[serde(default, rename = "minimizeEffect")]
    effect: String,
}

impl DockState {
    /// The settings may have changed.
    pub fn reload(&mut self) {
        if let Some(Choices { effect }) = read_settings("dock") {
            self.scales = effect == "scale";
        }
    }

    pub fn set(&mut self, surface: WlSurface, edge: Edge, thickness: u32, hides: bool) {
        let has_keyboard = self.dock.as_ref().is_some_and(|dock| dock.surface == surface && dock.has_keyboard);
        self.dock = Some(Dock { surface, edge, thickness: thickness as f64, hides, has_keyboard });
        self.lost = None;
    }

    pub fn surface_gone(&mut self, surface: &WlSurface) {
        if self.dock.take_if(|dock| dock.surface == *surface).is_some() {
            self.lost = Some(Instant::now());
        }
    }

    pub fn is_dock(&self, surface: &WlSurface) -> bool {
        self.dock.as_ref().is_some_and(|dock| dock.surface == *surface)
    }

    /// Without a Dock, minimized windows lie on a plain shelf of our own.
    pub fn is_missing(&self) -> bool {
        self.dock.is_none() && self.lost.is_none_or(|at| at.elapsed() > ABSENCE)
    }

    /// The edge of the screen where it is, or would be.
    pub fn edge(&self) -> Edge {
        self.dock.as_ref().map_or(Edge::Bottom, |dock| dock.edge)
    }
}

impl Edge {
    /// Which way out of the screen it is.
    fn outward(self) -> Point<f64, Logical> {
        match self {
            Edge::Left => (-1.0, 0.0).into(),
            Edge::Right => (1.0, 0.0).into(),
            _ => (0.0, 1.0).into(),
        }
    }
}

impl Larkspur {
    pub fn part_of(&self, layer: &LayerSurface) -> Part {
        match layer.layer() {
            _ if self.shell.dock.is_dock(layer.wl_surface()) => Part::Dock,
            _ if self.overview.part(layer.wl_surface()).is_some() => Part::Overview,
            Layer::Overlay => Part::Loose,
            _ if is_capture_surface(layer.wl_surface()) => Part::Loose,
            _ => Part::Bar,
        }
    }

    pub fn dock_screen(&self) -> Option<usize> {
        self.layer_screen(&self.shell.dock.dock.as_ref()?.surface)
    }

    /// How far the Dock is moved out of the screen at the moment.
    pub fn dock_slide(&self, screen: usize) -> Point<f64, Logical> {
        let Some(dock) = &self.shell.dock.dock else { return Point::default() };
        let hidden = 1.0 - self.screens[screen].dock.value;
        dock.edge.outward().upscale(hidden * (dock.thickness + CLEARANCE))
    }

    // --- Minimized windows

    /// A place for every minimized window, in the order of the shelf.
    pub fn slots(&self) -> Vec<Frame> {
        if self.shell.dock.is_missing() {
            return self.shelf_slots();
        }
        let dock = self.dock_screen().zip(self.shell.dock.dock.as_ref()).and_then(|(screen, dock)| {
            let origin = self.layer_place(&dock.surface)?.to_f64() + self.dock_slide(screen);
            let slots = with_states(&dock.surface, |states| states.cached_state.get::<Slots>().current().clone());
            Some((screen, origin, slots))
        });
        self.shelf
            .iter()
            .map(|window| {
                let id = window.surface().wl_surface().id();
                let given = dock.as_ref().and_then(|(_, origin, slots)| {
                    let (_, slot) = slots.0.iter().find(|(of, _)| *of == id)?;
                    Some(Frame::new(*origin + slot.loc, slot.size))
                });
                // While the Dock is on its way, keep to what was there before.
                given.or(state(window).slot).unwrap_or_else(|| {
                    let area = self.area(dock.as_ref().map_or(0, |(screen, ..)| *screen)).to_f64();
                    let edge = self.shell.dock.dock.as_ref().map_or(Edge::Bottom, |dock| dock.edge).outward();
                    let (w, h) = (area.size.w / 2.0, area.size.h / 2.0);
                    let middle = area.loc + Point::from((w + edge.x * (w - 40.0), h + edge.y * (h - 40.0)));
                    Frame::new(middle - Point::from((32.0, 20.0)), (64.0, 40.0).into())
                })
            })
            .collect()
    }

    // --- Coming and going

    /// Whether the Dock, or a menu that belongs to it, has the keyboard.
    fn dock_is_in_use(&self) -> bool {
        let Some(dock) = &self.shell.dock.dock else { return false };
        let focus = self.seat.get_keyboard().and_then(|keyboard| keyboard.current_focus()).map(|focus| focus.0);
        let root = |surface: WlSurface| match self.popups.find_popup(&surface) {
            Some(popup) => smithay::desktop::find_popup_root_surface(&popup).ok(),
            None => Some(surface),
        };
        if focus.and_then(root).is_some_and(|root| root == dock.surface) {
            return true;
        }
        // Something is being dragged on it, or from it.
        let pointer = self.seat.get_pointer().unwrap();
        pointer.is_grabbed() && pointer.current_focus().is_some_and(|surface| surface == dock.surface)
    }

    /// Whether the mouse is at the edge of a screen where the Dock would be,
    /// with no other screen beyond.
    fn pushed_edge(&self) -> Option<usize> {
        let dock = self.shell.dock.dock.as_ref()?;
        let pointer = self.seat.get_pointer().unwrap();
        // Not while a window is dragged there.
        if pointer.is_grabbed() && self.dragging.is_none() {
            return None;
        }
        let at = pointer.current_location();
        let screen = self.screen_at(at);
        let beyond = at + dock.edge.outward().upscale(2.0);
        let is_outside = |i: usize| !self.area(i).to_f64().contains(beyond);
        (self.depth(screen, at, dock.edge) < 1.5 && (0..self.screens.len()).all(is_outside)).then_some(screen)
    }

    /// How far a point is from the edge of a screen.
    fn depth(&self, screen: usize, at: Point<f64, Logical>, edge: Edge) -> f64 {
        let area = self.area(screen).to_f64();
        match edge {
            Edge::Left => at.x - area.loc.x,
            Edge::Right => area.loc.x + area.size.w - at.x,
            _ => area.loc.y + area.size.h - at.y,
        }
    }

    fn shows_dock(&self, screen: usize) -> bool {
        let Some(dock) = self.shell.dock.dock.as_ref().filter(|_| self.dock_screen() == Some(screen)) else { return false };
        if self.shell.dock.to.is_some() {
            return false;
        }
        let is_away = !self.overview.is_active() && self.is_full(screen);
        if !is_away && !dock.hides || self.dock_is_in_use() {
            return true;
        }
        let at = self.seat.get_pointer().unwrap().current_location();
        if self.screens[screen].dock.target != 1.0 {
            return self.shell.dock.push.is_some_and(|(there, since)| there == screen && since.elapsed() >= REVEAL);
        }
        self.screen_at(at) == screen
            && (self.depth(screen, at, dock.edge) < dock.thickness
                || self.layer_under(at).is_some_and(|(surface, _)| surface == dock.surface))
    }

    /// Returns whether the Dock moves, or is about to.
    pub fn advance_dock(&mut self, dt: f64, slide: f64) -> bool {
        let Some(dock) = &self.shell.dock.dock else { return false };
        let hides = dock.hides;
        let edge = self.pushed_edge();
        let push = &mut self.shell.dock.push;
        *push = edge.map(|screen| push.filter(|(there, _)| *there == screen).unwrap_or((screen, Instant::now())));
        let push = *push;

        let home = self.dock_screen();
        let mut moving = false;
        if let (Some((screen, since)), Some(home)) = (push, home) {
            if screen != home && self.shell.dock.to.is_none() {
                moving = true;
                if since.elapsed() >= MOVE {
                    self.shell.dock.to = Some((self.screens[screen].name.clone(), None));
                }
            } else if hides || self.screens[home].dock.target != 1.0 {
                moving = since.elapsed() < REVEAL;
            }
        }
        for i in 0..self.screens.len() {
            let target = if self.shows_dock(i) { 1.0 } else { 0.0 };
            let (share, is_moving) = (self.screens[i].desks.plain_share(), self.screens[i].desks.is_moving());
            let place = &mut self.screens[i].dock;
            place.target = target;
            if is_moving && share > 0.0 && share < 1.0 && !hides && home == Some(i) && !self.overview.is_active() && !calm() {
                // It comes and goes with the desktop it is on.
                *place = crate::spring::Spring::at(share);
                moving = true;
            } else if place.settled(0.004) {
                *place = crate::spring::Spring::at(target);
            } else {
                place.step(dt, slide);
                moving = true;
                self.pointer_stale = true;
            }
        }
        // Out of sight, it can go to the other screen.
        let is_gone = home.is_none_or(|home| self.screens[home].dock.value == 0.0);
        let home = home.map(|home| self.screens[home].name.clone());
        if let Some((to, asked)) = &mut self.shell.dock.to {
            let gave_up = asked.is_some_and(|at| at.elapsed() > Duration::from_secs(2));
            if home.as_ref() == Some(to) || gave_up || !self.screens.iter().any(|s| s.name == *to) {
                self.shell.dock.to = None;
                moving = true;
            } else if is_gone && asked.is_none() {
                *asked = Some(Instant::now());
                let to = to.clone();
                self.shell.move_dock(to);
            } else {
                moving = true;
            }
        }
        moving
    }

    /// The Dock drew something: see whether it wants the keyboard, and how much
    /// space it takes.
    pub fn dock_committed(&mut self, surface: &WlSurface, screen: usize) {
        let wants = with_states(surface, |states| states.cached_state.get::<LayerSurfaceCachedState>().current().keyboard_interactivity);
        let wants = wants == KeyboardInteractivity::Exclusive;
        if !self.shell.dock.is_dock(surface) {
            // A panel where one types, such as the search.
            let had = self.shell.panel.as_ref() == Some(surface);
            if wants && !had {
                self.shell.panel = Some(surface.clone());
                self.close_menu();
                self.focus_layer(surface.clone());
            } else if had && !wants {
                self.panel_gone(surface);
            }
        } else {
            let dock = self.shell.dock.dock.as_mut().unwrap();
            // Only a change counts: a click on a window takes it away again.
            if std::mem::replace(&mut dock.has_keyboard, wants) != wants {
                if wants {
                    self.close_menu();
                    self.focus_layer(surface.clone());
                } else if self.seat.get_keyboard().unwrap().current_focus().is_some_and(|focus| focus.0 == *surface) {
                    self.return_keyboard();
                }
            }
        }
        let area = self.area(screen);
        let zone = layer_map_for_output(&self.screens[screen].output).non_exclusive_zone();
        let room = [zone.loc.x, area.size.w - zone.loc.x - zone.size.w, area.size.h - zone.loc.y - zone.size.h];
        let mut changed = std::mem::replace(&mut self.screens[screen].dock_room, room) != room;
        if self.shell.dock.is_dock(surface) {
            for (i, other) in self.screens.iter_mut().enumerate().filter(|(i, _)| *i != screen) {
                let _ = i;
                changed |= std::mem::take(&mut other.dock_room) != [0; 3];
            }
        }
        if changed {
            self.refit_zoomed();
        }
    }
}

// --- Protocol

/// A window as the shell knows it.
pub struct ToldWindow {
    pub window: Window,
    pub object: LarkspurShellWindowV1,
    pub app: Option<crate::rules::AppKey>,
    pub title: Option<String>,
    pub state: Option<larkspur_shell_window_v1::State>,
    pub size: Option<(u32, u32)>,
    /// Its place in the overview, and on which screen.
    pub thumbnail: Option<(String, Frame)>,
}

impl Larkspur {
    /// The windows that the Dock may show, the oldest first.
    pub fn windows_for_dock(&self) -> Vec<Window> {
        let mut windows: Vec<_> = self
            .all_windows()
            .filter(|w| w.alive() && !w.geometry().is_empty() && app(w).is_some())
            .filter(|w| self.is_minimized(w) || self.parent_of(w).is_none() && !crate::rules::is_panel(w))
            .cloned()
            .collect();
        windows.sort_by_key(|w| state(w).order);
        windows
    }

    /// Brings one window to the front, wherever it is now.
    fn activate_window(&mut self, window: &Window) {
        self.close_overview();
        if let Some(key) = app(window) {
            self.hidden_apps.retain(|hidden| *hidden != key);
            self.update_hidden(Some(&key));
        }
        if self.is_minimized(window) {
            self.restore(window);
        } else {
            self.focus_window(Some(window.clone()));
        }
    }
}

impl Dispatch<LarkspurShellWindowV1, Weak<WlSurface>> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &LarkspurShellWindowV1, request: larkspur_shell_window_v1::Request,
        surface: &Weak<WlSurface>, _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_shell_window_v1::Request;
        let Ok(surface) = surface.upgrade() else { return };
        match request {
            Request::Activate => {
                state.finish_shell_menu();
                if let Some(window) = state.window_for(&surface) {
                    state.activate_window(&window);
                }
            }
            Request::Place { x, y, width, height } => {
                let Some(dock) = &state.shell.dock.dock else { return };
                with_states(&dock.surface, |states| {
                    let mut cached = states.cached_state.get::<Slots>();
                    let slots = &mut cached.pending().0;
                    slots.retain(|(of, _)| *of != surface.id());
                    if width > 0.0 && height > 0.0 {
                        slots.push((surface.id(), Rectangle::new((x, y).into(), (width, height).into())));
                    }
                });
            }
            Request::Drag => {
                if let Some(window) = state.window_for(&surface) {
                    state.drag_from_overview(&window);
                }
            }
            Request::Drop => state.drop_in_overview(),
            Request::Destroy => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurShellWindowV1, surface: &Weak<WlSurface>) {
        state.shell.windows.retain(|told| told.object != *object);
        if let (Ok(surface), Some(dock)) = (surface.upgrade(), &state.shell.dock.dock) {
            if dock.surface.is_alive() {
                with_states(&dock.surface, |states| {
                    states.cached_state.get::<Slots>().pending().0.retain(|(of, _)| *of != surface.id());
                });
            }
        }
    }
}
