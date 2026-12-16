//! The files on the desktop: surfaces above the wallpaper and below all
//! windows. Files draws them, over a connection that only it gets. In all else
//! it is an app like any other.

use smithay::{
    desktop::{layer_map_for_output, LayerSurface, WindowSurfaceType},
    reexports::wayland_server::{protocol::wl_surface::WlSurface, Client, Resource},
    utils::{Logical, Point},
    wayland::shell::wlr_layer::Layer,
};

use crate::{
    overview::Kind,
    rules::AppKey,
    state::{ClientState, Larkspur, Role},
};

pub fn is_desktop_app(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == Role::Desktop)
}

/// Nothing else lies there.
pub fn is_desktop(layer: &LayerSurface) -> bool {
    layer.layer() == Layer::Background
}

impl Larkspur {
    /// What shows the files on a screen, and where it is.
    pub fn desktop_on(&self, screen: usize) -> Option<(LayerSurface, Point<f64, Logical>)> {
        let map = layer_map_for_output(&self.screens.get(screen)?.output);
        let layer = map.layers().rev().find(|layer| is_desktop(layer))?.clone();
        let at = self.area(screen).loc.to_f64() + map.layer_geometry(&layer)?.loc.to_f64();
        Some((layer, at))
    }

    /// The desktop at a point with no window on it, and where it starts. Its
    /// menus lie above everything and are not meant here.
    pub fn desktop_under(&self, at: Point<f64, Logical>) -> Option<(WlSurface, Point<f64, Logical>)> {
        let is_in_the_way = self.overview.is_active() && self.overview.kind != Some(Kind::Desktop);
        let screen = self.screen_at(at);
        if is_in_the_way || self.lock.is_locked() || self.is_covered(screen) {
            return None;
        }
        let (layer, loc) = self.desktop_on(screen)?;
        let (surface, offset) = layer.surface_under(at - loc, WindowSurfaceType::TOPLEVEL | WindowSurfaceType::SUBSURFACE)?;
        Some((surface, loc + offset.to_f64()))
    }

    /// A press on the desktop turns to the app behind it, which has no window
    /// there. Returns whether there is one.
    pub fn press_desktop(&mut self, at: Point<f64, Logical>) -> bool {
        let Some((layer, _)) = self.desktop_under(at).and_then(|_| self.desktop_on(self.screen_at(at))) else { return false };
        let surface = layer.wl_surface();
        let has_keyboard = self.seat.get_keyboard().and_then(|k| k.current_focus()).is_some_and(|focus| focus.0 == *surface);
        if !has_keyboard {
            self.focus_window(None);
            self.turn_to_desktop(surface.clone());
        }
        true
    }

    /// A click on the wallpaper where no file lies: the windows step aside, as
    /// with Show Desktop, and the next such click brings them back.
    pub fn desktop_clicked(&mut self) {
        if self.lock.is_locked() {
            return;
        }
        match &self.overview.kind {
            Some(Kind::Desktop) if self.overview.is_open => self.close_overview(),
            // Not while the overview, or windows already on their way, are there.
            Some(_) => {}
            None if self.space.elements().any(|window| self.is_on_desk(window)) => self.open_overview(Kind::Desktop),
            None => {}
        }
    }

    /// An app without windows is in use. If it is the one with the desktop,
    /// keys go there.
    pub fn stay_with(&mut self, key: AppKey) {
        let screen = self.screen_at(self.seat.get_pointer().unwrap().current_location());
        let desktop = self.desktop_on(screen).map(|(layer, _)| layer.wl_surface().clone());
        let theirs = desktop.filter(|surface| surface.client().is_some_and(|c| c.id() == key.0) && key.1.is_none());
        self.front_app = Some(key);
        if let Some(surface) = theirs {
            self.turn_to_desktop(surface);
        }
    }

    /// Whether an app is the one with the desktop.
    pub fn has_desktop(&self, key: &AppKey) -> bool {
        key.1.is_none() && (0..self.screens.len()).filter_map(|i| self.desktop_on(i)).any(|(layer, _)| layer.wl_surface().client().is_some_and(|c| c.id() == key.0))
    }

    /// The desktop, if the app behind it is in use and has no window that is.
    pub fn desktop_in_use(&self) -> Option<WlSurface> {
        let (client, _) = self.front_app.as_ref().filter(|key| key.1.is_none() && self.key_window.is_none())?;
        let theirs = |surface: &WlSurface| surface.client().is_some_and(|c| c.id() == *client);
        let here = self.screen_at(self.seat.get_pointer()?.current_location());
        let order = std::iter::once(here).chain((0..self.screens.len()).filter(move |i| *i != here));
        order.filter_map(|i| self.desktop_on(i)).map(|(layer, _)| layer.wl_surface().clone()).find(theirs)
    }

    /// With no window left to use, the app with the desktop is in use, as after
    /// a press on it: its menus show, and keys go to the files there.
    pub fn desktop_takes_over(&mut self) {
        if self.lock.is_locked() {
            return;
        }
        if let Some((layer, _)) = self.desktop_on(self.screen_at(self.seat.get_pointer().unwrap().current_location())) {
            self.turn_to_desktop(layer.wl_surface().clone());
        }
    }

    /// No window has the keyboard, and no app but the shell is in use.
    pub fn nothing_in_use(&self) -> bool {
        let is_shell = |key: &AppKey| self.app_object(key).is_some_and(|app| app.object.client().is_some_and(|c| crate::layers::is_shell(&c)));
        self.active_window().is_none() && self.front_app.as_ref().is_none_or(is_shell)
    }

    fn turn_to_desktop(&mut self, surface: WlSurface) {
        let Some(client) = surface.client() else { return };
        let key = (client.id(), None);
        self.update_hidden(Some(&key));
        self.front_app = Some(key);
        self.focus_layer(surface);
        self.needs_redraw = true;
    }
}
