//! Which app is behind a connection, and what it is.

use smithay::{
    desktop::find_popup_root_surface,
    reexports::wayland_server::{
        backend::ClientId, protocol::wl_surface::WlSurface, Client, DataInit, Dispatch, DisplayHandle,
        GlobalDispatch, New, Resource,
    },
};

use crate::{
    protocols::app::{
        larkspur_app_manager_v1::{self, LarkspurAppManagerV1},
        larkspur_app_v1::{self, LarkspurAppV1},
    },
    rules::app,
    state::{ClientState, Larkspur, Role},
    window::Window,
};

/// A running native app.
pub struct App {
    pub object: LarkspurAppV1,
    pub id: String,
    pub name: String,
}

/// Which shortcuts an app understands.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Keys {
    /// Built for Larkspur; it gets the keyboard unchanged.
    Native,
    Linux,
    /// As `Linux`, with Back and Forward.
    Browser,
    /// Control belongs to the program inside, so it must never be faked.
    Terminal,
}

/// Compared without the domain and in lower case, so that the many ways to
/// package the same app all match.
const BROWSERS: &[&str] = &[
    "firefox", "firefox-esr", "librewolf", "chromium", "chromium-browser", "google-chrome", "chrome",
    "brave-browser", "browser", "microsoft-edge", "vivaldi-stable", "vivaldi", "epiphany", "falkon",
];
const TERMINALS: &[&str] = &[
    "foot", "footclient", "kitty", "alacritty", "ghostty", "wezterm", "terminal", "console", "ptyxis",
    "konsole", "xterm", "tilix", "terminator", "xfce4-terminal", "wayland-terminal", "blackbox",
];

pub fn keys_for(app_id: &str) -> Keys {
    let name = app_id.rsplit('.').next().unwrap_or_default().to_lowercase();
    if BROWSERS.contains(&name.as_str()) {
        Keys::Browser
    } else if TERMINALS.contains(&name.as_str()) {
        Keys::Terminal
    } else {
        Keys::Linux
    }
}

impl Larkspur {
    pub fn native_app(&self, client: &ClientId) -> Option<&App> {
        self.apps.iter().find(|app| app.object.client().is_some_and(|c| c.id() == *client))
    }

    /// The window of a surface, also when it is one of the window's menus.
    pub fn window_or_parent(&self, surface: &WlSurface) -> Option<Window> {
        match self.popups.find_popup(surface) {
            Some(popup) => self.window_for(&find_popup_root_surface(&popup).ok()?),
            None => self.window_for(surface),
        }
    }

    pub fn keys_of(&self, surface: &WlSurface) -> Keys {
        if surface.client().is_some_and(|c| self.native_app(&c.id()).is_some()) {
            return Keys::Native;
        }
        self.window_or_parent(surface).map_or(Keys::Linux, |w| keys_for(&w.app_id()))
    }

    /// Asks an app to quit. Linux apps have no such request, so all of their
    /// windows are asked to close, which lets them offer to save.
    pub fn quit_app(&self, window: &Window) {
        let Some(client) = window.surface().wl_surface().client() else { return };
        if let Some(app) = self.native_app(&client.id()) {
            app.object.quit();
            return;
        }
        let key = app(window);
        for other in self.all_windows().filter(|w| app(w) == key) {
            other.surface().send_close();
        }
    }
}

impl GlobalDispatch<LarkspurAppManagerV1, ()> for Larkspur {
    fn bind(
        _: &mut Self, _: &DisplayHandle, _: &Client, manager: New<LarkspurAppManagerV1>, _: &(),
        init: &mut DataInit<'_, Self>,
    ) {
        init.init(manager, ());
    }

    /// The input method works for other apps and is never one itself.
    fn can_view(client: Client, _: &()) -> bool {
        client.get_data::<ClientState>().is_some_and(|c| c.role == Role::App)
    }
}

impl Dispatch<LarkspurAppManagerV1, ()> for Larkspur {
    fn request(
        state: &mut Self, client: &Client, manager: &LarkspurAppManagerV1,
        request: larkspur_app_manager_v1::Request, _: &(), _: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        use larkspur_app_manager_v1::{Error, Request};
        if let Request::CreateApp { id, app_id, name } = request {
            let object = init.init(id, ());
            if state.native_app(&client.id()).is_some() {
                manager.post_error(Error::AlreadyCreated, "this connection already has an app");
            } else if !(1..=255).contains(&app_id.len()) {
                manager.post_error(Error::InvalidId, "an app identifier has 1 to 255 bytes");
            } else {
                state.apps.push(App { object, id: app_id, name });
            }
        }
    }
}

impl Dispatch<LarkspurAppV1, ()> for Larkspur {
    fn request(
        state: &mut Self, client: &Client, object: &LarkspurAppV1, request: larkspur_app_v1::Request,
        _: &(), _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_app_v1::Request;
        match request {
            Request::SetName { name } => {
                if let Some(app) = state.apps.iter_mut().find(|app| app.object == *object) {
                    app.name = name;
                }
            }
            Request::Hide => {
                let windows: Vec<_> = state.all_windows().cloned().collect();
                for window in windows {
                    let owner = window.surface().wl_surface().client();
                    if owner.is_some_and(|c| c.id() == client.id()) {
                        state.minimize(&window);
                    }
                }
            }
            _ => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurAppV1, _: &()) {
        state.apps.retain(|app| app.object != *object);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognises_apps_however_they_are_packaged() {
        for id in ["firefox-esr", "org.mozilla.firefox", "Chromium"] {
            assert_eq!(keys_for(id), Keys::Browser, "{id}");
        }
        for id in ["foot", "org.gnome.Terminal", "com.mitchellh.ghostty", "Alacritty"] {
            assert_eq!(keys_for(id), Keys::Terminal, "{id}");
        }
        for id in ["", "org.gnome.TextEditor", "code"] {
            assert_eq!(keys_for(id), Keys::Linux, "{id}");
        }
    }
}
