//! The surfaces of the menu bar, which lie above all windows and keep their
//! place at the edge of a screen. Only our own shell may have such surfaces.

use std::cell::RefCell;

use smithay::{
    desktop::{
        find_popup_root_surface, layer_map_for_output, LayerSurface, PopupKind, WindowSurfaceType,
    },
    reexports::wayland_server::{
        protocol::{wl_output::WlOutput, wl_surface::WlSurface},
        Client, Resource,
    },
    utils::{Logical, Point, Rectangle, SERIAL_COUNTER},
    wayland::{
        compositor::{with_states, RectangleKind, SurfaceAttributes},
        shell::{
            wlr_layer::{self, Layer, LayerSurfaceData, WlrLayerShellHandler, WlrLayerShellState},
            xdg::PopupSurface,
        },
    },
};

use crate::{
    capture::is_capture_surface,
    desktop::{is_desktop, is_desktop_app},
    dock::Part,
    keys::KeyFocus,
    lock::is_lock_surface,
    settings::calm,
    overview::Kind,
    spring::Spring,
    state::{ClientState, Larkspur, Role},
    windows::{state, Mode},
};

/// How long the menu bar and the Dock take to slide in or out.
const SLIDE: f64 = 0.3;

/// Whether the part of a surface that takes the mouse is another one than at its last commit.
fn touchable_changed(surface: &WlSurface) -> bool {
    type Parts = Option<Vec<(bool, Rectangle<i32, Logical>)>>;
    #[derive(Default)]
    struct Last(RefCell<Parts>);
    with_states(surface, |states| {
        let now: Parts = states.cached_state.get::<SurfaceAttributes>().current().input_region.as_ref().map(|region| {
            region.rects.iter().map(|(kind, rect)| (matches!(kind, RectangleKind::Add), *rect)).collect()
        });
        states.data_map.insert_if_missing(Last::default);
        let last = states.data_map.get::<Last>().unwrap();
        let changed = *last.0.borrow() != now;
        *last.0.borrow_mut() = now;
        changed
    })
}

pub fn is_shell(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == Role::Shell)
}

impl WlrLayerShellHandler for Larkspur {
    fn shell_state(&mut self) -> &mut WlrLayerShellState {
        &mut self.shell.layers
    }

    fn new_layer_surface(&mut self, surface: wlr_layer::LayerSurface, output: Option<WlOutput>, level: Layer, namespace: String) {
        // The desktop is below all windows, and nothing else is.
        let is_theirs = surface.wl_surface().client().is_some_and(|client| is_desktop_app(&client));
        if is_theirs != (level == Layer::Background) {
            return surface.send_close();
        }
        let wanted = output.and_then(|o| self.screens.iter().position(|s| s.output.owns(&o)));
        let Some(screen) = self.screens.get(wanted.unwrap_or(0)) else { return };
        let layer = LayerSurface::new(surface, namespace);
        if let Err(err) = layer_map_for_output(&screen.output).map_layer(&layer) {
            tracing::warn!("cannot show a part of the shell: {err}");
        }
    }

    fn new_popup(&mut self, _: wlr_layer::LayerSurface, popup: PopupSurface) {
        // Its parent was not known before.
        self.keep_popup_on_screen(&popup);
    }

    fn layer_destroyed(&mut self, surface: wlr_layer::LayerSurface) {
        for screen in self.screens.iter() {
            let mut map = layer_map_for_output(&screen.output);
            let layer = map.layers().find(|l| *l.layer_surface() == surface).cloned();
            if let Some(layer) = layer {
                map.unmap_layer(&layer);
            }
        }
        self.shell.dock.surface_gone(surface.wl_surface());
        self.panel_gone(surface.wl_surface());
        self.forget_overview_part(surface.wl_surface());
        self.shell.shadows.remove(&surface.wl_surface().id());
        // The space stays reserved. The shell is about to start again, and
        // windows should not jump up and down meanwhile.
        self.pointer_stale = true;
        self.needs_redraw = true;
    }
}

impl Larkspur {
    /// What lies on a screen and where, the topmost first.
    pub fn layers_on(&self, screen: usize) -> Vec<(LayerSurface, Point<f64, Logical>)> {
        let Some(s) = self.screens.get(screen) else { return Vec::new() };
        let origin = self.area(screen).loc.to_f64();
        let map = layer_map_for_output(&s.output);
        let place = |layer: &LayerSurface| {
            (!is_lock_surface(layer.wl_surface())).then_some(())?;
            let (shown, slide) = match self.part_of(layer) {
                Part::Bar => (s.bar.value, Point::from((0.0, (s.bar.value - 1.0) * self.shell.bar as f64))),
                Part::Dock => (s.dock.value, self.dock_slide(screen)),
                Part::Loose => (1.0, Point::default()),
                // It comes down a little as it appears.
                Part::Overview if calm() => (self.overview.progress(), Point::default()),
                Part::Overview => (self.overview.progress(), Point::from((0.0, -28.0 * (1.0 - self.overview.progress())))),
            };
            (shown > 0.001).then_some(())?;
            Some((layer.clone(), origin + slide + map.layer_geometry(layer)?.loc.to_f64()))
        };
        let (loose, rest): (Vec<_>, Vec<_>) = map.layers().rev().filter(|layer| !is_desktop(layer)).partition(|layer| self.part_of(layer) == Part::Loose);
        let (overview, rest): (Vec<_>, Vec<_>) = rest.into_iter().partition(|layer| self.part_of(layer) == Part::Overview);
        // What takes pictures lies above all.
        let (tools, loose): (Vec<_>, Vec<_>) = loose.into_iter().partition(|layer| is_capture_surface(layer.wl_surface()));
        tools.into_iter().chain(loose).chain(rest).chain(overview).filter_map(place).collect()
    }

    /// The surface of the shell at a point, and where it starts.
    pub fn layer_under(&self, at: Point<f64, Logical>) -> Option<(WlSurface, Point<f64, Logical>)> {
        if self.lock.is_locked() {
            return self.lock_under(at);
        }
        let screen = self.screen_at(at);
        // Menus of the desktop lie above all windows.
        let menu = self.desktop_on(screen).and_then(|(layer, loc)| {
            let (surface, offset) = layer.surface_under(at - loc, WindowSurfaceType::POPUP)?;
            Some((surface, loc + offset.to_f64()))
        });
        menu.or_else(|| self.layers_on(screen).into_iter().find_map(|(layer, loc)| {
            // On its way out it no longer reacts.
            if self.part_of(&layer) == Part::Overview && !self.overview.is_open {
                return None;
            }
            let (surface, offset) = layer.surface_under(at - loc, WindowSurfaceType::ALL)?;
            Some((surface, loc + offset.to_f64()))
        }))
    }

    /// The screen of a surface of the shell, or of a menu that belongs to one.
    pub fn layer_screen(&self, surface: &WlSurface) -> Option<usize> {
        let root = match self.popups.find_popup(surface) {
            Some(popup) => find_popup_root_surface(&popup).ok()?,
            None => surface.clone(),
        };
        self.screens.iter().position(|s| layer_map_for_output(&s.output).layers().any(|l| *l.wl_surface() == root))
    }

    /// Where a layer surface is, or the parent of its menus.
    pub fn layer_place(&self, root: &WlSurface) -> Option<Point<i32, Logical>> {
        let screen = self.layer_screen(root)?;
        let map = layer_map_for_output(&self.screens[screen].output);
        let layer = map.layer_for_surface(root, WindowSurfaceType::TOPLEVEL)?;
        Some(self.area(screen).loc + map.layer_geometry(layer)?.loc)
    }

    /// Whether the keyboard is with a menu of the shell, on behalf of the app
    /// in use.
    pub fn shell_has_keyboard(&self) -> Option<usize> {
        self.layer_screen(&self.seat.get_keyboard()?.current_focus()?.0)
    }

    /// A surface of the shell drew something, or asks where to go.
    pub fn layer_committed(&mut self, surface: &WlSurface) {
        let Some(screen) = self.layer_screen(surface).filter(|_| self.popups.find_popup(surface).is_none()) else { return };
        let output = self.screens[screen].output.clone();
        let mut map = layer_map_for_output(&output);
        // First the place, so that the first answer has the right size.
        map.arrange();
        let top = map.non_exclusive_zone().loc.y;
        let mut is_first = false;
        if let Some(layer) = map.layer_for_surface(surface, WindowSurfaceType::TOPLEVEL) {
            let configured = with_states(surface, |states| {
                states.data_map.get::<LayerSurfaceData>().is_some_and(|data| data.lock().unwrap().initial_configure_sent)
            });
            if !configured {
                layer.layer_surface().send_configure();
                is_first = true;
            }
        }
        drop(map);
        // The desktop came after everything else had closed, as after the welcome.
        if is_first && surface.client().is_some_and(|client| is_desktop_app(&client)) && self.nothing_in_use() {
            self.desktop_takes_over();
        }
        if is_lock_surface(surface) {
            return self.lock_committed();
        }
        // It can open, or slide in, right below the mouse, which need not move for it.
        self.pointer_stale |= is_capture_surface(surface) || touchable_changed(surface);
        if top != self.shell.bar {
            self.shell.bar = top;
            self.make_room();
        }
        self.dock_committed(surface, screen);
    }

    /// A panel has closed, or needs no keys any more.
    pub fn panel_gone(&mut self, surface: &WlSurface) {
        if self.shell.panel.as_ref() != Some(surface) {
            return;
        }
        self.shell.panel = None;
        if self.keeps_keyboard_from(None) {
            return;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        if keyboard.current_focus().is_some_and(|focus| focus.0 == *surface) {
            let focus = self.key_window.as_ref().map(|w| w.surface().wl_surface().clone()).or_else(|| self.desktop_in_use()).map(KeyFocus);
            keyboard.set_focus(self, focus, SERIAL_COUNTER.next_serial());
        }
    }

    pub fn focus_layer(&mut self, surface: WlSurface) {
        if self.keeps_keyboard_from(Some(&surface)) {
            return;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        keyboard.set_focus(self, Some(KeyFocus(surface)), SERIAL_COUNTER.next_serial());
    }

    /// Moves windows out from under the menu bar when it first appears.
    fn make_room(&mut self) {
        self.refit_zoomed();
        let windows: Vec<_> = self.space.elements().cloned().collect();
        for window in windows {
            let top = self.usable_area(self.screen_of(&window)).loc.y;
            let Some(at) = self.space.element_location(&window) else { continue };
            if at.y < top && state(&window).mode == Mode::Normal && !crate::rules::is_sheet(&window) {
                self.relocate(&window, (at.x, top).into());
            }
        }
    }

    /// The menu bar hides beside a full-screen window, until the mouse goes to
    /// the top of the screen.
    fn shows_bar(&self, screen: usize) -> bool {
        if let Some(kind) = &self.overview.kind {
            return *kind == Kind::Desktop;
        }
        if !self.is_full(screen) || self.shell_has_keyboard() == Some(screen) {
            return true;
        }
        let pointer = self.seat.get_pointer().unwrap();
        let at = pointer.current_location();
        if self.screen_at(at) != screen || self.shell.bar == 0 {
            return false;
        }
        let depth = at.y - self.area(screen).loc.y as f64;
        let is_coming = self.screens[screen].bar.target == 1.0;
        // Not while something is dragged past it.
        if is_coming { depth < self.shell.bar as f64 } else { depth < 1.0 && !pointer.is_grabbed() }
    }

    /// Slides the menu bars in or out. Returns whether any still moves.
    pub fn advance_bars(&mut self, dt: f64) -> bool {
        let mut moving = self.advance_dock(dt, SLIDE);
        for i in 0..self.screens.len() {
            moving |= self.screens[i].wallpaper.advance(dt);
            let target = if self.shows_bar(i) { 1.0 } else { 0.0 };
            let (share, is_moving) = (self.screens[i].desks.plain_share(), self.screens[i].desks.is_moving());
            let bar = &mut self.screens[i].bar;
            if self.overview.is_active() && self.overview.kind != Some(Kind::Desktop) && !calm() {
                // It makes way for the row of desktops, as far as that has come.
                let shown = (1.0 - 2.0 * self.overview.progress()).max(0.0) * share;
                moving |= bar.value != shown;
                *bar = Spring::at(shown);
                continue;
            }
            if is_moving && share > 0.0 && share < 1.0 && !calm() {
                // Between a desktop and a window that fills the screen.
                *bar = Spring::at(share);
                moving = true;
                continue;
            }
            bar.target = target;
            if bar.settled(0.005) {
                *bar = Spring::at(target);
            } else {
                bar.step(dt, SLIDE);
                moving = true;
                self.pointer_stale = true;
            }
        }
        moving
    }

    /// The part of a screen that menus may cover.
    pub fn menu_area(&self, screen: usize) -> Rectangle<i32, Logical> {
        let mut area = self.area(screen);
        if !self.is_covered(screen) {
            area.loc.y += self.shell.bar;
            area.size.h -= self.shell.bar;
        }
        area
    }

    /// The root of a menu: a window, or the menu bar.
    pub fn may_have_menus(&self, root: &WlSurface) -> bool {
        self.window_for(root).is_some() || self.layer_screen(root).is_some()
    }

    pub fn is_shell_popup(&self, popup: &PopupKind) -> bool {
        find_popup_root_surface(popup).is_ok_and(|root| self.layer_screen(&root).is_some())
    }
}

smithay::delegate_layer_shell!(Larkspur);
