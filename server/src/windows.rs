//! Window management: zoom, full screen, minimise and the size negotiation
//! with apps.
//!
//! The `Space` always holds a window's final position. While a window moves
//! there, `visual` says where to draw it.

use std::{
    cell::{RefCell, RefMut},
    collections::HashMap,
    sync::atomic::{AtomicU32, Ordering},
    time::{Duration, Instant},
};

use smithay::{
    desktop::{PopupGrab, PopupManager, PopupUngrabStrategy, WindowSurfaceType},
    input::pointer::{CursorIcon, CursorImageStatus, MotionEvent},
    reexports::{
        wayland_protocols::xdg::shell::server::xdg_toplevel::{ResizeEdge, State as XdgState},
        wayland_server::{backend::ObjectId, protocol::wl_surface::WlSurface, Resource},
    },
    utils::{IsAlive, Logical, Point, Rectangle, Serial, Size, SERIAL_COUNTER},
    wayland::{
        compositor::with_states,
        shell::xdg::{SurfaceCachedState, XdgToplevelSurfaceData},
    },
};

use crate::{
    elements::ShaderElement,
    apps::App,
    frame::{Bar, Touch},
    layers::is_shell,
    protocols::window::larkspur_window_v1::{Buttons, LarkspurWindowV1},
    keys::KeyFocus,
    rules::{app, is_panel, is_sheet, rules, standing, AppKey},
    motion::{Dissolve, Lamp},
    settings::calm,
    spring::{Frame, Spring, SpringRect},
    state::Larkspur,
    window::Window,
};

/// How long to wait for an app to redraw at a new size before going on.
const PATIENCE: Duration = Duration::from_secs(1);
const MOTION: f64 = 0.42;

const THUMB: (f64, f64) = (112.0, 64.0);
const SHELF_PADDING: f64 = 8.0;
const SHELF_GAP: f64 = 12.0;
const SHELF_MARGIN: f64 = 8.0;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum Mode {
    #[default]
    Normal,
    Zoomed,
    Fullscreen,
}

/// The rectangle a resize started from, and the edges that move.
#[derive(Clone, Copy)]
pub struct Anchor {
    pub edges: u32,
    pub initial: Rectangle<i32, Logical>,
}

pub struct WindowState {
    pub mode: Mode,
    before_fullscreen: Mode,
    /// The frame to return to after zoom or full screen.
    pub normal: Option<Rectangle<i32, Logical>>,
    /// Still where zooming put it; false once the user has moved it.
    pub fits_screen: bool,
    /// Set while minimised: where the window returns to.
    pub home: Option<Point<i32, Logical>>,
    /// And the place in the Dock it had last. Once it has arrived there, it
    /// moves with the Dock instead of following it.
    pub slot: Option<Frame>,
    pub docked: bool,
    pub visual: Option<SpringRect>,
    /// Roughly how long `visual` takes.
    pub pace: f64,
    /// On its way into the Dock or out of it.
    pub lamp: Option<Lamp>,
    /// What it showed before it went full screen, or left that.
    pub dissolve: Option<Dissolve>,
    /// 1 while it fills the screen, and has no shadow.
    pub cover: Spring,
    /// The frame this window is on its way to.
    pub goal: Option<Rectangle<i32, Logical>>,
    /// While the app redraws itself along the way to `goal`: where its newest
    /// picture belongs. It is never stretched, so text stays sharp throughout.
    pub shown: Option<Point<f64, Logical>>,
    /// Where the picture the app was last asked for will belong.
    pub next_shown: Option<Point<f64, Logical>>,

    /// The next size to ask for.
    wanted: Option<Size<i32, Logical>>,
    /// The last size asked for.
    asked: Option<Size<i32, Logical>>,
    /// A request the app has not answered yet.
    sent: Option<(Serial, Instant)>,
    pub anchor: Option<Anchor>,
    pub resizing: bool,

    /// 1 for the active window, whose shadow is stronger.
    pub emphasis: Spring,
    /// Below 1 while the window fades in.
    pub opacity: Spring,
    /// Counts up, so that older windows can be told from newer ones.
    pub order: u32,
    /// It has been given its first place on screen.
    placed: bool,
    pub extension: Option<LarkspurWindowV1>,
    /// The last state sent to the app: main, blocked.
    pub told: Option<(bool, bool)>,
    standing: Option<(u8, u8, Option<WlSurface>)>,
    /// By screen; those of menus also by their surface.
    pub shadows: HashMap<(u32, Option<ObjectId>), ShaderElement>,
    /// The title bar drawn for it on each screen, and what the mouse does there.
    pub bars: HashMap<u32, Bar>,
    pub touch: Touch,
    /// The scale the app was last told.
    pub scale: Option<f64>,
    /// Where it was before its screen was unplugged.
    pub away: Option<Away>,
    /// The desktop it is on, or on all of them.
    pub desk: Option<u32>,
    pub everywhere: bool,
    /// Its place among all windows side by side.
    pub overview: Option<SpringRect>,
}

/// A place on a screen that is not connected now.
#[derive(Clone)]
pub struct Away {
    pub identity: String,
    pub frame: Rectangle<i32, Logical>,
    pub desk: Option<u32>,
}

static ORDER: AtomicU32 = AtomicU32::new(0);

pub fn state(window: &Window) -> RefMut<'_, WindowState> {
    let data = window.user_data();
    data.insert_if_missing(|| {
        RefCell::new(WindowState {
            mode: Mode::Normal,
            before_fullscreen: Mode::Normal,
            normal: None,
            fits_screen: false,
            home: None,
            slot: None,
            docked: false,
            visual: None,
            pace: MOTION,
            lamp: None,
            dissolve: None,
            cover: Spring::at(0.0),
            goal: None,
            shown: None,
            next_shown: None,
            wanted: None,
            asked: None,
            sent: None,
            anchor: None,
            resizing: false,
            emphasis: Spring::at(0.0),
            opacity: Spring::at(1.0),
            order: ORDER.fetch_add(1, Ordering::Relaxed),
            placed: false,
            extension: None,
            told: None,
            standing: None,
            shadows: HashMap::new(),
            bars: HashMap::new(),
            touch: Touch::default(),
            scale: None,
            away: None,
            desk: None,
            everywhere: false,
            overview: None,
        })
    });
    data.get::<RefCell<WindowState>>().unwrap().borrow_mut()
}

/// The smallest and largest size an app accepts; zero means no limit.
fn limits(window: &Window) -> (Size<i32, Logical>, Size<i32, Logical>) {
    let (min, max) = with_states(window.surface().wl_surface(), |states| {
        let mut cached = states.cached_state.get::<SurfaceCachedState>();
        let current = cached.current();
        (current.min_size, current.max_size)
    });
    let bar = window.bar();
    let whole = |size: Size<i32, Logical>| if size.h > 0 { (size.w, size.h.saturating_add(bar)).into() } else { size };
    (whole(min), whole(max))
}

pub fn is_fixed_size(window: &Window) -> bool {
    let (min, max) = limits(window);
    max.w > 0 && max.h > 0 && min == max
}

pub fn clamp_size(window: &Window, size: Size<i32, Logical>) -> Size<i32, Logical> {
    let (min, max) = limits(window);
    let clamp = |v: i32, min: i32, max: i32, floor: i32| {
        let v = if max > 0 { v.min(max) } else { v };
        v.max(min).max(floor)
    };
    (clamp(size.w, min.w, max.w, 120), clamp(size.h, min.h, max.h, 60)).into()
}

/// Asks the app for the size in `wanted`, one request at a time, so a slow app
/// is never buried under sizes it has no time to draw.
pub fn negotiate(window: &Window) {
    let toplevel = window.surface();
    let mut st = state(window);
    if st.sent.is_some_and(|(_, at)| at.elapsed() < PATIENCE) {
        return;
    }
    st.sent = None;
    let Some(size) = st.wanted.take() else { return };
    st.asked = Some(size);
    window.set_pending_size(size);
    if let Some(serial) = toplevel.send_pending_configure() {
        st.sent = Some((serial, Instant::now()));
    }
}

pub fn request_size(window: &Window, size: Size<i32, Logical>) {
    state(window).wanted = Some(size);
    negotiate(window);
}

impl Larkspur {
    /// The part of a screen a zoomed window fills.
    pub fn usable_area(&self, screen: usize) -> Rectangle<i32, Logical> {
        let mut area = self.area(screen);
        area.loc.y += self.shell.bar;
        area.size.h -= self.shell.bar;
        let [left, right, bottom] = self.screens.get(screen).map_or([0; 3], |s| s.dock_room);
        area.loc.x += left;
        area.size.w -= left + right;
        area.size.h -= bottom;
        if screen == 0 && !self.shelf.is_empty() && self.shell.dock.is_missing() {
            area.size.h -= (THUMB.1 + 2.0 * SHELF_PADDING + 2.0 * SHELF_MARGIN) as i32;
        }
        area
    }

    pub fn all_windows(&self) -> impl Iterator<Item = &Window> {
        self.space.elements().chain(self.shelf.iter()).chain(self.hidden.iter().map(|(window, _)| window))
    }

    pub fn window_for(&self, surface: &WlSurface) -> Option<Window> {
        self.all_windows()
            .find(|w| w.surface().wl_surface() == surface)
            .cloned()
    }

    pub fn is_minimized(&self, window: &Window) -> bool {
        self.shelf.contains(window)
    }

    /// Where the window is drawn right now.
    pub fn drawn_frame(&self, window: &Window) -> Option<Frame> {
        let st = state(window);
        if let Some(lamp) = &st.lamp {
            return Some(lamp.frame());
        }
        match (st.shown, st.visual) {
            (Some(at), _) => Some(Rectangle::new(at, window.geometry().size.to_f64())),
            (None, Some(visual)) => Some(visual.rect()),
            (None, None) => Some(self.place_of(window)?.to_f64()),
        }
    }

    /// Moves a window without changing which windows are in front.
    pub fn relocate(&mut self, window: &Window, to: Point<i32, Logical>) {
        if let Some((_, at)) = self.hidden.iter_mut().find(|(w, _)| w == window) {
            *at = to;
            return;
        }
        let above: Vec<_> = self
            .space
            .elements()
            .skip_while(|w| *w != window)
            .skip(1)
            .filter_map(|w| Some((w.clone(), self.space.element_location(w)?)))
            .collect();
        self.space.map_element(window.clone(), to, false);
        for (window, location) in above {
            self.space.map_element(window, location, false);
        }
        self.needs_redraw = true;
    }

    fn animate_to(&mut self, window: &Window, to: Rectangle<i32, Logical>) {
        let from = self.drawn_frame(window);
        {
            let mut st = state(window);
            if st.visual.is_none() {
                st.visual = from.map(SpringRect::at);
                st.shown = from.map(|f| f.loc);
            }
            if calm() {
                (st.visual, st.shown) = (Some(SpringRect::at(to.to_f64())), Some(to.loc.to_f64()));
            }
            st.pace = MOTION;
            st.goal = Some(to);
            st.anchor = None;
        }
        self.relocate(window, to.loc);
    }

    // --- Zoom and full screen

    pub fn set_mode(&mut self, window: &Window, mode: Mode) {
        self.set_mode_on(window, mode, self.screen_of(window));
    }

    pub fn set_mode_on(&mut self, window: &Window, mode: Mode, screen: usize) {
        let toplevel = window.surface();
        let old = state(window).mode;
        if mode == old || is_fixed_size(window) || self.is_minimized(window) {
            // The protocol promises an answer to every request, even if it is no.
            if toplevel.is_initial_configure_sent() {
                toplevel.send_configure();
            }
            return;
        }
        self.close_menu();
        let is_open = !window.geometry().is_empty();
        let covers = mode == Mode::Fullscreen || old == Mode::Fullscreen;
        let place = self.drawn_frame(window);
        let before = if covers && is_open { self.picture(window, false) } else { None };
        let usable = self.usable_area(screen);
        let (index, screen) = (screen, self.area(screen));
        let to = {
            let mut st = state(window);
            if old == Mode::Normal && is_open {
                st.normal = st.goal.or_else(|| self.place_of(window));
            }
            if mode == Mode::Fullscreen {
                st.before_fullscreen = old;
            }
            st.mode = mode;
            st.fits_screen = mode == Mode::Zoomed;
            match mode {
                Mode::Zoomed => usable,
                Mode::Fullscreen => screen,
                // A window that opened zoomed has no frame to return to.
                Mode::Normal => st.normal.take().unwrap_or_else(|| {
                    let size = clamp_size(window, (usable.size.w * 3 / 5, usable.size.h * 3 / 5).into());
                    let margin = usable.size - size;
                    Rectangle::new(usable.loc + Point::from((margin.w / 2, margin.h / 2)), size)
                }),
            }
        };
        toplevel.with_pending_state(|s| {
            for (state, on) in [
                (XdgState::Maximized, mode == Mode::Zoomed),
                (XdgState::Fullscreen, mode == Mode::Fullscreen),
            ] {
                if on { s.states.set(state) } else { s.states.unset(state) };
            }
        });
        if is_open {
            // The size it has, which then grows or shrinks to the new one. Some
            // apps crash if they are to fill the screen without being told a size.
            window.set_pending_size(window.geometry().size);
            let serial = toplevel.send_configure();
            state(window).sent = Some((serial, Instant::now()));
            self.animate_to(window, to);
            if let Some(before) = before {
                let mut st = state(window);
                (st.shown, st.next_shown) = (None, None);
                st.dissolve = Some(Dissolve::new(before, place.filter(|_| calm())));
                if calm() && mode == Mode::Fullscreen {
                    st.opacity = Spring::at(0.0);
                    st.opacity.target = 1.0;
                }
            }
        } else {
            window.set_pending_size(to.size);
            self.relocate(window, to.loc);
            if toplevel.is_initial_configure_sent() {
                toplevel.send_configure();
            }
        }
        if mode == Mode::Fullscreen {
            self.make_full_desk(window, index);
        } else if old == Mode::Fullscreen {
            let was_key = self.active_window().filter(|w| self.family_of(window).contains(w));
            self.leave_full_desk(window);
            // What was behind it came back, and stays behind.
            if was_key.is_some() && self.is_on_desk(window) {
                self.focus_window(was_key);
            }
        }
    }

    /// A zoomed window the user resizes by hand is no longer zoomed.
    pub fn become_normal(&mut self, window: &Window) {
        let mut st = state(window);
        if st.mode == Mode::Zoomed {
            st.mode = Mode::Normal;
            st.fits_screen = false;
            st.normal = None;
            window.surface().with_pending_state(|s| {
                s.states.unset(XdgState::Maximized);
            });
        }
    }

    pub fn leave_fullscreen(&mut self, window: &Window) {
        let mode = match state(window) {
            st if st.mode == Mode::Fullscreen => st.before_fullscreen,
            st => st.mode,
        };
        self.set_mode(window, mode);
    }

    /// Fits zoomed windows to the space left after the shelf came or went.
    pub fn refit_zoomed(&mut self) {
        let windows: Vec<_> = self.space.elements().cloned().collect();
        for window in windows {
            let area = self.usable_area(self.screen_of(&window));
            let current = state(&window).goal.or_else(|| self.space.element_geometry(&window));
            let fits = { let st = state(&window); st.mode == Mode::Zoomed && st.fits_screen };
            if fits && current != Some(area) {
                self.animate_to(&window, area);
            }
        }
    }

    // --- Minimise

    pub fn minimize(&mut self, window: &Window) {
        // A sheet goes along with the window it is attached to.
        let window = &self.base_of(window);
        if !rules(window).allow(Buttons::Minimize) {
            return;
        }
        let Some(location) = self.space.element_location(window) else { return };
        if window.geometry().is_empty() || state(window).mode == Mode::Fullscreen {
            return;
        }
        let surface = window.surface().wl_surface().clone();
        self.close_menu();
        let had_focus = self.active_window().is_none_or(|w| self.line_of(&w).contains(window) || app(&w) == app(window) && is_panel(&w));
        for (popup, _) in PopupManager::popups_for_surface(&surface).collect::<Vec<_>>() {
            let _ = PopupManager::dismiss_popup(&surface, &popup);
        }
        let from = self.drawn_frame(window);
        let has_lamp = self.has_lamp();
        let still = if has_lamp && state(window).lamp.is_none() { self.picture(window, true) } else { None };
        {
            let mut st = state(window);
            st.dissolve = None;
            st.pace = MOTION;
            st.home = Some(location);
            st.anchor = None;
            if st.lamp.is_none() {
                st.slot = None;
            }
            st.docked = false;
            if st.visual.is_none() || st.shown.is_some() {
                st.visual = from.map(SpringRect::at);
            }
            // From here on it shrinks as a picture.
            (st.shown, st.next_shown) = (None, None);
        }
        self.space.unmap_elem(window);
        self.shelf.push(window.clone());
        if let Some(from) = from.filter(|_| has_lamp) {
            self.send_lamp(window, still, from, true);
        }
        window.set_activated(false);
        window.surface().send_pending_configure();
        self.refit_zoomed();
        if had_focus {
            // Without another window the app still stays in front.
            let next = self.successor(window).filter(|next| app(next) == app(window));
            let stays = next.is_none();
            self.focus_window(next);
            if stays {
                if let Some(key) = app(window) {
                    self.stay_with(key);
                }
            }
        }
        self.pointer_stale = true;
    }

    pub fn restore(&mut self, window: &Window) {
        self.close_overview();
        let Some(index) = self.shelf.iter().position(|w| w == window) else { return };
        self.shelf.remove(index);
        let home = state(window).home.take().unwrap_or_default();
        self.space.map_element(window.clone(), home, false);
        // It comes to the desktop in use, wherever it was before.
        let desk = self.screens[self.screen_of(window)].desks.plain();
        self.put_on_desk(window, desk);
        self.refit_zoomed();
        self.focus_window(Some(window.clone()));
        if self.has_lamp() {
            let still = if state(window).lamp.is_none() { self.picture(window, true) } else { None };
            if let Some(home) = self.space.element_geometry(window) {
                self.send_lamp(window, still, home.to_f64(), false);
            }
        }
        state(window).pace = MOTION;
        self.pointer_stale = true;
    }

    pub fn window_closed(&mut self, window: &Window) {
        let had_focus = self.active_window().is_none_or(|w| &w == window);
        self.leave_full_desk(window);
        let next = if had_focus { self.successor(window) } else { self.active_window() };
        // A dialog that this app shows for another one counts as a part of that.
        let goes_back = next.is_some() && next == self.parent_of(window);
        // Closing the last window of a native app does not leave the app. If it
        // ends now, `app_ended` finds another. The shell only shows something
        // now and then, and steps back.
        let stays = (had_focus && !goes_back).then(|| app(window)).flatten().filter(|key| {
            let is_shell = |app: &App| app.object.client().is_some_and(|client| is_shell(&client));
            self.app_object(key).is_some_and(|app| !is_shell(app)) && next.as_ref().and_then(app).as_ref() != Some(key)
        });
        let next = next.filter(|_| stays.is_none());
        self.space.unmap_elem(window);
        self.hidden.retain(|(w, _)| w != window);
        self.main_window.take_if(|w| w == window);
        if let Some(index) = self.shelf.iter().position(|w| w == window) {
            self.shelf.remove(index);
            self.refit_zoomed();
        }
        let is_last = had_focus && next.is_none() && stays.is_none();
        // Even without the keyboard it may have blocked another window.
        self.focus_window(next);
        if let Some(key) = stays {
            self.stay_with(key);
        } else if is_last {
            self.desktop_takes_over();
        }
        self.pointer_stale = true;
        self.needs_redraw = true;
    }

    pub fn active_window(&self) -> Option<Window> {
        // An open menu holds the keyboard on behalf of its window, and one of
        // the menu bar on behalf of the window in use.
        let focus = self.seat.get_keyboard()?.current_focus()?.0;
        self.window_or_parent(&focus).or_else(|| self.layer_screen(&focus).and(self.key_window.clone()))
    }

    /// An app is gone. If it was in use, the next one takes over.
    pub fn app_ended(&mut self, key: &AppKey) {
        self.hidden_apps.retain(|hidden| hidden != key);
        if self.front_app.as_ref() == Some(key) && self.active_window().is_none() {
            let next = self.space.elements().rev().find(|w| app(w).as_ref() != Some(key) && !is_panel(w)).cloned();
            let is_last = next.is_none();
            self.focus_window(next);
            if is_last {
                self.desktop_takes_over();
            }
        }
    }

    /// Full-screen windows cover the shelf.
    pub fn shelf_is_hidden(&self) -> bool {
        self.is_covered(0)
    }

    /// Whether a full-screen window is all there is to see on a screen.
    pub fn is_covered(&self, screen: usize) -> bool {
        if self.overview.is_active() || self.screens.get(screen).is_none_or(|s| s.desks.is_moving()) {
            return false;
        }
        self.space.elements().rev().find(|w| self.screen_of(w) == screen).is_some_and(|w| {
            let st = state(w);
            st.mode == Mode::Fullscreen && st.visual.is_none()
        })
    }

    /// A place for every minimised window, centred at the bottom of the screen.
    pub fn shelf_slots(&self) -> Vec<Frame> {
        let screen = self.screen().to_f64();
        let sizes: Vec<Size<f64, Logical>> = self
            .shelf
            .iter()
            .map(|w| {
                let size = w.geometry().size.to_f64();
                let factor = (THUMB.0 / size.w.max(1.0)).min(THUMB.1 / size.h.max(1.0)).min(1.0);
                (size.w * factor, size.h * factor).into()
            })
            .collect();
        let total = sizes.iter().map(|s| s.w + SHELF_GAP).sum::<f64>() - SHELF_GAP;
        let fit = ((screen.size.w - 4.0 * SHELF_MARGIN) / total.max(1.0)).min(1.0);
        let mut x = screen.loc.x + (screen.size.w - total * fit) / 2.0;
        let middle = screen.loc.y + screen.size.h - SHELF_MARGIN - SHELF_PADDING - THUMB.1 / 2.0;
        sizes
            .into_iter()
            .map(|s| {
                let size = Size::from((s.w * fit, s.h * fit));
                let slot = Rectangle::new((x, middle - size.h / 2.0).into(), size);
                x += size.w + SHELF_GAP * fit;
                slot
            })
            .collect()
    }

    pub fn minimized_under(&self, pos: Point<f64, Logical>) -> Option<Window> {
        if self.shelf_is_hidden() || !self.shell.dock.is_missing() {
            return None;
        }
        let slots = self.shelf_slots();
        self.shelf.iter().zip(slots).find(|(_, slot)| slot.contains(pos)).map(|(w, _)| w.clone())
    }

    // --- Motion

    /// Advances every animation. Returns whether any is still running.
    pub fn advance_windows(&mut self, dt: f64) -> bool {
        self.place_sheets();
        let bars_move = self.advance_bars(dt) | self.advance_lock(dt);
        let slots = self.slots();
        let mut active = bars_move | self.advance_ghosts(dt);
        active |= self.advance_desks(dt);
        active |= self.advance_overview(dt);
        let mut arrived = false;

        let shelf = self.shell.dock.is_missing().then(|| slots.first().zip(slots.last())).flatten();
        let panel = shelf.map(|(first, last)| {
            let height = THUMB.1 + 2.0 * SHELF_PADDING;
            let x = first.loc.x - SHELF_PADDING;
            let y = self.screen().size.h as f64 - SHELF_MARGIN - height;
            let width = last.loc.x + last.size.w + SHELF_PADDING - x;
            Frame::new((x, y).into(), (width, height).into())
        });
        if let Some(panel) = panel {
            if self.panel_opacity.value < 0.01 {
                self.panel = SpringRect::at(panel);
            }
            self.panel.aim(panel);
        }
        self.panel_opacity.target = if panel.is_some() { 1.0 } else { 0.0 };
        if !self.panel.settled() || !self.panel_opacity.settled(0.005) {
            self.panel.step(dt, MOTION);
            self.panel_opacity.step(dt, MOTION);
            active = true;
        } else {
            self.panel_opacity = Spring::at(self.panel_opacity.target);
        }

        let windows: Vec<_> = self.all_windows().cloned().collect();
        for window in &windows {
            let slot = self.shelf.iter().position(|w| w == window).map(|i| slots[i]);
            let frame = self.place_of(window);
            let is_active = window
                .surface()
                .with_pending_state(|s| s.states.contains(XdgState::Activated));

            let mut st = state(window);
            st.emphasis.target = if is_active { 1.0 } else { 0.0 };
            if st.emphasis.settled(0.005) {
                st.emphasis = Spring::at(st.emphasis.target);
            } else {
                st.emphasis.step(dt, 0.25);
                active = true;
            }

            if st.opacity.settled(0.005) {
                st.opacity = Spring::at(st.opacity.target);
            } else {
                st.opacity.step(dt, 0.2);
                active = true;
            }

            st.cover.target = if st.mode == Mode::Fullscreen { 1.0 } else { 0.0 };
            if calm() || st.cover.settled(0.005) {
                st.cover = Spring::at(st.cover.target);
            } else {
                st.cover.step(dt, MOTION);
                active = true;
            }

            if st.lamp.is_some() {
                if st.advance_lamp(dt, slot) {
                    active = true;
                    continue;
                }
                arrived = true;
                active = true;
            }
            let fits = st.goal.is_none_or(|goal| goal.size == window.geometry().size);
            if st.dissolve.as_mut().is_some_and(|dissolve| !dissolve.advance(dt, fits)) {
                st.dissolve = None;
            }
            active |= st.dissolve.is_some();

            let Some(mut visual) = st.visual else { continue };
            let Some(to) = slot.or(st.goal.or(frame).map(|r| r.to_f64())) else { continue };
            if slot.is_some() && st.docked {
                visual = SpringRect::at(to);
            } else {
                visual.aim(to);
                visual.step(dt, st.pace);
            }
            st.visual = Some(visual);
            let moving = !visual.settled();
            st.docked = slot.is_some() && !moving;
            st.slot = slot;

            if let Some(goal) = st.goal {
                // Let the app redraw at sizes along the way, and at the end
                // at exactly the right one.
                let live = st.shown.is_some();
                let size = if moving && live { visual.rect().size.to_i32_round() } else { goal.size };
                st.wanted = (st.asked != Some(size)).then_some(size);
                let ready = st.sent.is_none_or(|(_, at)| at.elapsed() >= PATIENCE);
                if live && ready {
                    let at = if moving { visual.rect().loc } else { goal.loc.to_f64() };
                    if st.wanted.is_some() {
                        st.next_shown = Some(at);
                    } else {
                        // Only the position changes; there is nothing to wait for.
                        st.shown = Some(at);
                    }
                }
                drop(st);
                negotiate(window);
                st = state(window);
                if !moving && st.asked == Some(goal.size) && st.sent.is_none() {
                    st.goal = None;
                }
            }
            if !moving && st.goal.is_none() && slot.is_none() {
                (st.visual, st.shown, st.next_shown) = (None, None, None);
                arrived = true;
            }
            active |= moving || st.goal.is_some();
        }
        self.pointer_stale |= arrived;
        active
    }

    /// A window drew a new frame: settle its size and position.
    pub fn window_committed(&mut self, window: &Window) {
        let answered = with_states(window.surface().wl_surface(), |states| {
            states.data_map.get::<XdgToplevelSurfaceData>().unwrap().lock().unwrap().current_serial
        });
        let size = window.geometry().size;
        let location = self.space.element_location(window);
        let mut move_to = None;
        {
            let mut st = state(window);
            if let (Some((sent, _)), Some(answered)) = (st.sent, answered) {
                if answered.is_no_older_than(&sent) {
                    st.sent = None;
                    if let Some(at) = st.next_shown.take() {
                        st.shown = Some(at);
                    }
                }
            }
            if let (Some(Anchor { edges, initial }), Some(mut location)) = (st.anchor, location) {
                // Dragging the left or top edge must leave the opposite one still.
                if edges & ResizeEdge::Left as u32 != 0 {
                    location.x = initial.loc.x + initial.size.w - size.w;
                }
                if edges & ResizeEdge::Top as u32 != 0 {
                    location.y = initial.loc.y + initial.size.h - size.h;
                }
                move_to = Some(location);
                if !st.resizing && st.sent.is_none() && st.wanted.is_none() {
                    st.anchor = None;
                }
            }
        }
        if let Some(to) = move_to.filter(|to| Some(*to) != location) {
            self.relocate(window, to);
        }
        negotiate(window);
        let standing = standing(window);
        if state(window).standing.as_ref() != Some(&standing) {
            let is_new = state(window).standing.replace(standing).is_none();
            if !is_new || !window.surface().is_initial_configure_sent() {
                self.rules_changed(window);
            }
        }
        if !size.is_empty() && !std::mem::replace(&mut state(window).placed, true) {
            self.place_new(window);
            self.appear(window);
        }
        if self.is_minimized(window) || self.overview.is_active() && !self.is_shown(window) {
            self.schedule_shelf_frames();
        }
    }

    // --- What is under the pointer

    /// The window at a point, the surface in it, and where that surface starts.
    /// Allows for windows being drawn at another size while they move. There is no
    /// surface where the mouse is our business: a title bar that we draw, or an
    /// app that does not answer.
    #[allow(clippy::type_complexity)]
    pub fn window_under(&self, pos: Point<f64, Logical>) -> Option<(Window, Option<(WlSurface, Point<f64, Logical>)>)> {
        self.space.elements().rev().find_map(|window| {
            let frame = self.drawn_frame(window)?;
            let geometry = window.geometry().to_f64();
            if geometry.is_empty() {
                return None;
            }
            let inside = Point::<f64, Logical>::from((
                (pos.x - frame.loc.x) * geometry.size.w / frame.size.w + geometry.loc.x,
                (pos.y - frame.loc.y) * geometry.size.h / frame.size.h + geometry.loc.y,
            ));
            match window.surface_under(inside, WindowSurfaceType::ALL) {
                // An app that does not answer is left alone.
                Some(_) if self.is_busy(window) => Some((window.clone(), None)),
                Some((surface, offset)) => Some((window.clone(), Some((surface, pos - (inside - offset.to_f64()))))),
                None => {
                    let mut bar = frame;
                    bar.size.h = window.bar() as f64 * frame.size.h / geometry.size.h;
                    bar.contains(pos).then(|| (window.clone(), None))
                }
            }
        })
    }

    /// A window edge just outside the frame, which makes edges easier to grab.
    pub fn edge_under(&self, pos: Point<f64, Logical>) -> Option<(Window, ResizeEdge)> {
        if self.overview.is_active() {
            return None;
        }
        const REACH: f64 = 5.0;
        const INSIDE: f64 = 4.0;
        const CORNER: f64 = 14.0;
        for window in self.space.elements().rev() {
            let frame = self.drawn_frame(window)?;
            if frame.size.w < 1.0 || frame.size.h < 1.0 {
                continue;
            }
            // An app that draws its own shadow also handles its own edges.
            let mut drawn = window.bbox().to_f64();
            drawn.loc += frame.loc - window.geometry().loc.to_f64();
            // Larkspur apps leave the edges to us, so a frozen one can still be resized.
            let inner = if rules(window).extended { INSIDE } else { 0.0 };
            let content = Frame::new(
                frame.loc + Point::from((inner, inner)),
                ((frame.size.w - 2.0 * inner).max(0.0), (frame.size.h - 2.0 * inner).max(0.0)).into(),
            );
            if content.contains(pos) || (inner == 0.0 && drawn.contains(pos)) {
                return None;
            }
            let fixed = is_fixed_size(window) || is_sheet(window) || self.blocker(window).is_some();
            if fixed && frame.contains(pos) {
                return None;
            }
            let st = state(window);
            let (x, y) = (pos.x - frame.loc.x, pos.y - frame.loc.y);
            let (w, h) = (frame.size.w, frame.size.h);
            let near = x >= -REACH && y >= -REACH && x < w + REACH && y < h + REACH;
            if !near || st.visual.is_some() || st.mode == Mode::Fullscreen || fixed {
                if frame.contains(pos) {
                    return None;
                }
                continue;
            }
            let mut edges = 0;
            if y < CORNER { edges |= ResizeEdge::Top as u32 }
            else if y >= h - CORNER { edges |= ResizeEdge::Bottom as u32 }
            if x < CORNER { edges |= ResizeEdge::Left as u32 }
            else if x >= w - CORNER { edges |= ResizeEdge::Right as u32 }
            return ResizeEdge::try_from(edges).ok().map(|e| (window.clone(), e));
        }
        None
    }

    /// Closes the open menu and gives the pointer and keyboard back.
    pub fn close_menu(&mut self) {
        if let Some(mut menu) = self.menu.take() {
            menu.ungrab(PopupUngrabStrategy::All);
            self.release_menu(&menu);
            self.return_keyboard();
        }
    }

    /// Gives them back at once when the app has closed its menu itself.
    /// Otherwise the next movement or click would be lost.
    pub fn forget_closed_menu(&mut self) {
        if let Some(menu) = self.menu.take_if(|menu| menu.has_ended()) {
            self.release_menu(&menu);
            self.return_keyboard();
        }
    }

    /// After a menu of the shell the window in use gets the keyboard again, or
    /// the panel that is open. A
    /// menu of a window gives it back to that window, also when what was chosen
    /// has already opened another one, such as a sheet.
    pub fn return_keyboard(&mut self) {
        if self.keeps_keyboard_from(None) {
            return;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        let window = || self.key_window.as_ref().map(|w| w.surface().wl_surface().clone()).or_else(|| self.desktop_in_use());
        let wanted = self.shell.panel.clone().or_else(window).map(KeyFocus);
        let is_behind = || {
            let now = keyboard.current_focus();
            wanted.is_some() && now != wanted && now.is_none_or(|now| self.all_windows().any(|w| *w.surface().wl_surface() == now.0))
        };
        if self.shell_has_keyboard().is_some() || is_behind() {
            keyboard.set_focus(self, wanted, SERIAL_COUNTER.next_serial());
        }
    }

    pub fn release_menu(&mut self, menu: &PopupGrab<Self>) {
        let pointer = self.seat.get_pointer().unwrap();
        // A drag that started in the menu may have taken over since.
        if pointer.has_grab(menu.serial()) {
            let time = self.start_time.elapsed().as_millis() as u32;
            pointer.unset_grab(self, SERIAL_COUNTER.next_serial(), time);
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        if keyboard.has_grab(menu.serial()) {
            keyboard.unset_grab(self);
        }
        self.pointer_stale = true;
    }

    /// Tells apps about the pointer after windows moved underneath it.
    pub fn refresh_pointer(&mut self) {
        if !std::mem::take(&mut self.pointer_stale) {
            return;
        }
        let pointer = self.seat.get_pointer().unwrap();
        if !pointer.is_grabbed() || self.dragging.is_some() {
            let location = pointer.current_location();
            self.point_at(location, self.start_time.elapsed().as_millis() as u32);
        }
    }

    pub fn point_at(&mut self, location: Point<f64, Logical>, time: u32) {
        let pointer = self.seat.get_pointer().unwrap();
        self.edge_cursor = None;
        let (mut under, mut bar) = (None, None);
        if let Some(surface) = self.layer_under(location) {
            under = Some(surface);
        } else if self.lock.is_locked() {
            self.cursor_status = crate::lock::plain_cursor();
        } else if self.overview.is_active() {
            // The shell lies over the windows, and they are elsewhere now.
            under = self.desktop_under(location);
            if under.is_none() {
                self.cursor_status = CursorImageStatus::default_named();
            }
        } else if pointer.is_grabbed() || self.minimized_under(location).is_none() {
            let hit = self
                .window_under(location)
                // A window that has to wait does not react to the mouse.
                .filter(|(window, ..)| pointer.is_grabbed() || self.blocker(window).is_none());
            if let Some((window, surface)) = hit {
                bar = surface.is_none().then_some(window);
                under = surface;
            } else if self.window_under(location).is_none() {
                under = self.desktop_under(location);
            }
            if !pointer.is_grabbed() {
                if let Some((_, edge)) = self.edge_under(location) {
                    (under, bar) = (None, None);
                    self.edge_cursor = Some(edge_icon(edge));
                }
            }
        }
        self.hover_frame(bar.as_ref(), location);
        if let Some((surface, _)) = &under {
            self.ask_if_alive(&surface.clone());
        }
        let serial = SERIAL_COUNTER.next_serial();
        pointer.motion(self, under, &MotionEvent { location, serial, time });
        pointer.frame(self);
        if let Some(window) = &bar {
            // Nobody else sets the pointer shape here.
            let shape = if self.is_busy(window) { CursorIcon::Wait } else { CursorIcon::Default };
            self.cursor_status = CursorImageStatus::Named(shape);
        }
        self.needs_redraw = true;
    }

    pub fn forget_dead_windows(&mut self) {
        self.shelf.retain(|w| w.alive());
        self.hidden.retain(|(w, _)| w.alive());
        self.main_window.take_if(|w| !w.alive());
        self.carried.take_if(|carried| !carried.window.alive());
        self.key_window.take_if(|w| !w.alive());
        self.title_click.take_if(|(w, ..)| !w.alive());
        self.held_button.take_if(|(w, _)| !w.alive());
    }
}

pub fn edge_icon(edge: ResizeEdge) -> CursorIcon {
    match edge {
        ResizeEdge::Left | ResizeEdge::Right => CursorIcon::EwResize,
        ResizeEdge::Top | ResizeEdge::Bottom => CursorIcon::NsResize,
        ResizeEdge::TopLeft | ResizeEdge::BottomRight => CursorIcon::NwseResize,
        ResizeEdge::TopRight | ResizeEdge::BottomLeft => CursorIcon::NeswResize,
        _ => CursorIcon::Default,
    }
}
