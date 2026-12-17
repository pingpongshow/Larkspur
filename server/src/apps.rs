//! Which app is behind a connection, and what it is.

use std::rc::Rc;

use smithay::{
    desktop::find_popup_root_surface,
    reexports::wayland_server::{
        backend::ClientId, protocol::wl_surface::WlSurface, Client, DataInit, Dispatch, DisplayHandle,
        GlobalDispatch, New, Resource,
    },
    input::keyboard::{Keycode, ModifiersState},
};

use crate::{
    protocols::app::{
        larkspur_app_manager_v1::{self, LarkspurAppManagerV1},
        larkspur_app_v1::{self, LarkspurAppV1},
    },
    keys::kernel_code,
    rules::{app, AppKey},
    shell::{IconFile, MenuFile},
    shortcuts::AppRules,
    state::{ClientState, Larkspur, Role},
    window::Window,
};

/// A running native app.
pub struct App {
    pub object: LarkspurAppV1,
    /// Whose it is. The object cannot tell any more once the connection has ended.
    pub client: ClientId,
    pub id: String,
    pub name: String,
    pub menu: Option<MenuFile>,
    pub badge: String,
    /// What it shows as its icon now, if not its usual one.
    pub icon: Option<IconFile>,
    /// Counts each change of the icon, to tell the shell of it once.
    pub icon_number: u32,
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
    /// Shows another computer, for example, and gets the keyboard unchanged.
    Raw,
}

impl Keys {
    pub fn is_raw(self) -> bool {
        matches!(self, Keys::Native | Keys::Raw)
    }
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

    /// The native app behind a key, if it is one.
    pub fn app_object(&self, key: &AppKey) -> Option<&App> {
        self.native_app(&key.0).filter(|_| key.1.is_none())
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
        let Some(window) = self.window_or_parent(surface) else { return Keys::Linux };
        let id = window.app_id();
        if self.shortcuts.app(&id).is_raw { Keys::Raw } else { keys_for(&id) }
    }

    /// The rules for an app that is not native.
    pub fn rules_for_keys(&self, surface: &WlSurface) -> Option<Rc<AppRules>> {
        if surface.client().is_some_and(|c| self.native_app(&c.id()).is_some()) {
            return None;
        }
        let id = self.window_or_parent(surface).map_or(String::new(), |w| w.app_id());
        Some(self.shortcuts.app(&id))
    }

    /// Asks an app to quit. Linux apps have no such request, so all of their
    /// windows are asked to close, which lets them offer to save.
    pub fn quit_app(&self, key: &AppKey) {
        for member in self.kin(key) {
            if let Some(app) = self.app_object(&member) {
                app.object.quit();
                continue;
            }
            for window in self.all_windows().filter(|w| app(w).as_ref() == Some(&member)) {
                window.surface().send_close();
            }
        }
    }

    /// Lets the icon of an app jump in the Dock, unless it is in use.
    pub fn ask_for_attention(&self, key: &AppKey) {
        if self.front_app.as_ref() != Some(key) {
            self.shell.attention(key);
        }
    }

    /// Nothing has the keyboard, but a native app in use still gets shortcuts.
    pub fn send_shortcut(&self, code: Keycode, mods: ModifiersState) {
        let app = self.front_app.as_ref().and_then(|key| self.app_object(key));
        if let Some(app) = app.filter(|app| mods.logo && app.object.version() >= 2) {
            app.object.shortcut(kernel_code(code), mods.serialized.depressed, mods.serialized.layout_effective);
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
        client.get_data::<ClientState>().is_some_and(|c| c.role.is_app() || matches!(c.role, Role::Shell | Role::Lock | Role::Capture))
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
                state.look.tell(&object);
                // These only want to know the look. They are no apps to switch to.
                if crate::lock::is_lock(client) || crate::capture::is_capture(client) {
                    return;
                }
                // An app in a container can't pass for another one.
                let contained = client.get_data::<ClientState>().and_then(|c| c.container.clone());
                let app_id = contained.unwrap_or(app_id);
                state.apps.push(App { object, client: client.id(), id: app_id, name, menu: None, badge: String::new(), icon: None, icon_number: 0 });
            }
        }
    }
}

impl Dispatch<LarkspurAppV1, ()> for Larkspur {
    fn request(
        state: &mut Self, client: &Client, object: &LarkspurAppV1, request: larkspur_app_v1::Request,
        _: &(), _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_app_v1::{Error, Request};
        match request {
            Request::SetName { name } => {
                if let Some(app) = state.apps.iter_mut().find(|app| app.object == *object) {
                    app.name = name;
                }
            }
            Request::Hide => state.hide_app(&(client.id(), None)),
            Request::SetMenu { description, size, serial } => {
                let Some(app) = state.apps.iter_mut().find(|app| app.object == *object) else { return };
                let number = app.menu.as_ref().map_or(1, |menu| menu.number.wrapping_add(1));
                match MenuFile::new(description, size, serial, number) {
                    Some(menu) => app.menu = Some(menu),
                    None => object.post_error(Error::InvalidMenu, "a menu must be a regular file of at most 1 MiB"),
                }
            }
            Request::SetBadge { text } => {
                if let Some(app) = state.apps.iter_mut().find(|app| app.object == *object) {
                    app.badge = text.chars().filter(|c| !c.is_control()).take(16).collect();
                }
            }
            Request::SetIcon { pixels, width, height } => {
                let Some(app) = state.apps.iter_mut().find(|app| app.object == *object) else { return };
                if width == 0 || height == 0 {
                    app.icon = None;
                } else {
                    match IconFile::new(pixels, width, height) {
                        Some(icon) => app.icon = Some(icon),
                        None => return object.post_error(Error::InvalidIcon, "an icon is a regular file of width times height pixels, each side at most 512"),
                    }
                }
                app.icon_number = app.icon_number.wrapping_add(1);
            }
            Request::RequestAttention => state.ask_for_attention(&(client.id(), None)),
            Request::CaptureKeys { active } => {
                if active != 0 {
                    state.capturing_keys = Some(client.id());
                } else if state.capturing_keys == Some(client.id()) {
                    state.capturing_keys = None;
                }
            }
            Request::MenuUsed { item } => state.shell.menu_used(&(client.id(), None), item),
            Request::DesktopClicked if crate::desktop::is_desktop_app(client) => state.desktop_clicked(),
            _ => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurAppV1, _: &()) {
        let Some(index) = state.apps.iter().position(|app| app.object == *object) else { return };
        let client = state.apps.remove(index).client;
        state.capturing_keys.take_if(|capturing| *capturing == client);
        state.app_ended(&(client, None));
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
