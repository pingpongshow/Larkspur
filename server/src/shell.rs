//! What the menu bar and the Dock know of the apps, and what they can do with
//! them: which is in use, what its menu has, hiding, quitting and so on.

use std::{
    collections::HashMap,
    os::fd::{AsFd, OwnedFd},
    sync::Arc,
};

use smithay::{
    input::keyboard::ModifiersState,
    reexports::{
        rustix,
        wayland_server::{
            backend::{ClientId, ObjectId},
            protocol::wl_surface::WlSurface,
            Client, DataInit, Dispatch, DisplayHandle, GlobalDispatch, New, Resource, WEnum,
        },
    },
    wayland::shell::wlr_layer::WlrLayerShellState,
};

use crate::{
    apps::{keys_for, Keys},
    dock::{DockState, ToldWindow},
    elements::ShaderElement,
    keys::{chord, code_named, translate, Translation},
    layers::is_shell,
    menus::{menus, Menus},
    protocols::{
        capture::larkspur_capture_v1::Kind as Wanted,
        shell::{
            larkspur_shell_app_v1::{self, Command, Kind, LarkspurShellAppV1},
            larkspur_shell_v1::{self, LarkspurShellV1, MediaKey, StatusPart, WindowState},
            larkspur_shell_window_v1::{LarkspurShellWindowV1, State as DockWindowState},
        },
        window::larkspur_window_v1::Buttons,
    },
    rules::{app, is_panel, rules, AppKey},
    shortcuts::Press,
    spaces::{given, ToldSpace},
    state::{ClientState, Larkspur, Role},
    window::Window,
    windows::{is_fixed_size, state, Mode},
};

pub struct Shell {
    pub layers: WlrLayerShellState,
    /// Space at the top of every screen that the menu bar takes.
    pub bar: i32,
    pub dock: DockState,
    /// What the keyboard was lent to, such as the search.
    pub panel: Option<WlSurface>,
    /// Those of its menus: by the surface they opened from, then by screen and
    /// their own surface.
    pub shadows: HashMap<ObjectId, HashMap<(u32, Option<ObjectId>), ShaderElement>>,
    /// A shell is running or is meant to.
    expected: bool,
    object: Option<LarkspurShellV1>,
    apps: Vec<Told>,
    pub windows: Vec<ToldWindow>,
    pub spaces: Vec<ToldSpace>,
    /// What it was last told of the overview.
    pub overview: Option<(larkspur_shell_v1::Overview, bool)>,
    front: Option<Front>,
    /// By screen: whether its wallpaper is dark at the top.
    tones: HashMap<String, bool>,
    /// The row of the switcher, and the one chosen.
    switcher: Option<(Vec<AppKey>, AppKey)>,
}

/// An app as the shell knows it.
struct Told {
    key: AppKey,
    object: LarkspurShellAppV1,
    identity: Option<Identity>,
    state: Option<(bool, bool, u32)>,
    menu: u32,
    badge: String,
    icon: u32,
}

#[derive(Clone, PartialEq)]
struct Identity {
    kind: Kind,
    id: String,
    name: String,
    pid: u32,
}

#[derive(Clone, PartialEq)]
struct Front {
    app: Option<AppKey>,
    title: String,
    state: WindowState,
    menus: Menus,
    /// Which of the app's main windows it is, and how many there are.
    rank: (u32, u32),
    screen: String,
}

/// A native app's description of its menu.
#[derive(Clone)]
pub struct MenuFile {
    pub file: Arc<OwnedFd>,
    pub size: u32,
    pub serial: u32,
    /// Counts up, to tell a new one from one already passed on.
    pub number: u32,
}

/// As promised in the protocol.
const LARGEST_MENU: u32 = 1 << 20;

impl MenuFile {
    /// `None` unless it is an ordinary file, as reading anything else could
    /// keep the shell waiting.
    pub fn new(file: OwnedFd, size: u32, serial: u32, number: u32) -> Option<Self> {
        let stat = rustix::fs::fstat(&file).ok()?;
        let is_file = rustix::fs::FileType::from_raw_mode(stat.st_mode) == rustix::fs::FileType::RegularFile;
        (is_file && size <= LARGEST_MENU && stat.st_size as u64 >= size as u64)
            .then(|| Self { file: Arc::new(file), size, serial, number })
    }
}

/// Pixels that an app shows as its icon while it runs.
pub struct IconFile {
    pub file: Arc<OwnedFd>,
    pub width: u32,
    pub height: u32,
}

/// As promised in the protocol.
const LARGEST_ICON: u32 = 512;

impl IconFile {
    /// `None` unless it is an ordinary file with room for all pixels.
    pub fn new(file: OwnedFd, width: u32, height: u32) -> Option<Self> {
        let stat = rustix::fs::fstat(&file).ok()?;
        let is_file = rustix::fs::FileType::from_raw_mode(stat.st_mode) == rustix::fs::FileType::RegularFile;
        let fits = (1..=LARGEST_ICON).contains(&width) && (1..=LARGEST_ICON).contains(&height);
        (is_file && fits && stat.st_size as u64 >= width as u64 * height as u64 * 4).then(|| Self { file: Arc::new(file), width, height })
    }
}

/// To say that an app shows its usual icon again, as the event needs a file.
fn no_pixels() -> Option<OwnedFd> {
    rustix::fs::memfd_create("larkspur-no-icon", rustix::fs::MemfdFlags::CLOEXEC).ok()
}

impl Shell {
    pub fn new(layers: WlrLayerShellState, expected: bool) -> Self {
        Self {
            layers,
            bar: 0,
            dock: DockState::default(),
            panel: None,
            shadows: HashMap::new(),
            expected,
            object: None,
            apps: Vec::new(),
            windows: Vec::new(),
            spaces: Vec::new(),
            overview: None,
            front: None,
            tones: HashMap::new(),
            switcher: None,
        }
    }

    pub fn is_expected(&self) -> bool {
        self.expected
    }

    pub fn focus_menu_bar(&self) {
        if let Some(object) = &self.object {
            object.focus_menu_bar();
        }
    }

    pub fn show_force_quit(&self) {
        if let Some(object) = &self.object {
            object.show_force_quit();
        }
    }

    pub fn focus_dock(&self) {
        if let Some(object) = &self.object {
            object.focus_dock();
        }
    }

    pub fn search(&self) {
        if let Some(object) = &self.object {
            object.search();
        }
    }

    pub fn log_out(&self) {
        if let Some(object) = &self.object {
            object.log_out();
        }
    }

    pub fn status(&self, part: StatusPart) {
        if let Some(object) = &self.object {
            object.status(part);
        }
    }

    /// Returns whether anybody heard.
    pub fn layouts(&self, names: &[String], index: u32) -> bool {
        self.object.as_ref().map(|object| object.layouts(names.join(","), index)).is_some()
    }

    pub fn media_key(&self, key: MediaKey, pressed: bool, fine: bool) {
        if let Some(object) = &self.object {
            object.media_key(key, pressed as u32, fine as u32);
        }
    }

    /// A finger touched the screen, or the mouse is used again.
    pub fn touched(&self, on: bool) {
        if let Some(object) = self.object.as_ref().filter(|o| o.version() >= 3) {
            object.touched(on as u32);
        }
    }

    pub fn tablet_mode(&self, on: bool, keyboard: bool) {
        if let Some(object) = self.object.as_ref().filter(|o| o.version() >= 3) {
            object.tablet_mode(on as u32, keyboard as u32);
        }
    }

    /// A place to type has the keyboard, or no longer.
    pub fn typing(&self, active: bool, touched: bool) {
        if let Some(object) = self.object.as_ref().filter(|o| o.version() >= 3) {
            object.typing(active as u32, touched as u32);
        }
    }

    pub fn toggle_dock_hiding(&self) {
        if let Some(object) = &self.object {
            object.toggle_dock_hiding();
        }
    }

    /// An app asks for the sound of an alert. It may ask as often as it likes.
    pub fn recording(&self, is_on: bool) {
        if let Some(object) = &self.object {
            object.recording(is_on as u32);
        }
    }

    pub fn bell(&self) {
        if let Some(object) = &self.object {
            object.bell();
        }
    }

    pub fn move_dock(&self, screen: String) {
        if let Some(object) = &self.object {
            object.move_dock(screen);
        }
    }

    /// An app as the shell knows it.
    pub fn app_object_told(&self, key: &AppKey) -> Option<LarkspurShellAppV1> {
        self.apps.iter().find(|told| told.key == *key).map(|told| told.object.clone())
    }

    pub fn attention(&self, key: &AppKey) {
        if let Some(told) = self.apps.iter().find(|told| told.key == *key) {
            told.object.attention();
        }
    }

    pub fn menu_used(&self, key: &AppKey, item: u32) {
        if let Some(told) = self.apps.iter().find(|told| told.key == *key) {
            told.object.menu_used(item);
        }
    }
}

impl Larkspur {
    // --- Telling

    /// Tells the shell what changed since the last time.
    pub fn tell_shell(&mut self) {
        let Some(shell) = self.shell.object.clone().filter(|o| o.is_alive()) else { return };
        let Some(client) = shell.client() else { return };
        let mut changed = false;

        let running = self.running_apps();
        self.shell.apps.retain(|told| {
            let stays = running.iter().any(|(key, ..)| *key == told.key);
            if !stays {
                told.object.closed();
                changed = true;
            }
            stays
        });
        for (key, identity, now) in running {
            let index = match self.shell.apps.iter().position(|told| told.key == key) {
                Some(index) => index,
                None => {
                    let made = client.create_resource::<LarkspurShellAppV1, _, Self>(&self.display_handle, shell.version(), key.clone());
                    let Ok(object) = made else { return };
                    shell.app(&object);
                    self.shell.apps.push(Told { key: key.clone(), object, identity: None, state: None, menu: 0, badge: String::new(), icon: 0 });
                    self.shell.apps.len() - 1
                }
            };
            let menu = self.app_object(&key).and_then(|app| app.menu.clone());
            let badge = self.app_object(&key).map_or(String::new(), |app| app.badge.clone());
            let icon = self.app_object(&key).map(|app| (app.icon_number, app.icon.as_ref().map(|icon| (icon.file.clone(), icon.width, icon.height))));
            let told = &mut self.shell.apps[index];
            if told.identity.as_ref() != Some(&identity) {
                told.object.identity(identity.kind, identity.id.clone(), identity.name.clone(), identity.pid);
                told.identity = Some(identity);
                changed = true;
            }
            if told.state != Some(now) {
                told.object.state(now.0 as u32, now.1 as u32, now.2);
                told.state = Some(now);
                changed = true;
            }
            if let Some(menu) = menu.filter(|menu| menu.number != told.menu) {
                told.object.menu(menu.file.as_fd(), menu.size, menu.serial);
                told.menu = menu.number;
                changed = true;
            }
            if told.badge != badge {
                told.object.badge(badge.clone());
                told.badge = badge;
                changed = true;
            }
            if let Some((number, pixels)) = icon.filter(|(number, _)| *number != told.icon && told.object.version() >= 2) {
                match pixels {
                    Some((file, width, height)) => told.object.icon(file.as_fd(), width, height),
                    None => {
                        if let Some(none) = no_pixels() {
                            told.object.icon(none.as_fd(), 0, 0);
                        }
                    }
                }
                told.icon = number;
                changed = true;
            }
        }
        changed |= self.tell_windows_to_shell(&shell, &client);
        changed |= self.tell_spaces(&shell, &client);

        let front = self.front();
        let old = self.shell.front.take();
        let is_new = |same: &dyn Fn(&Front) -> bool| !old.as_ref().is_some_and(same);
        if is_new(&|old| old.app == front.app) {
            let object = front.app.as_ref().and_then(|key| self.shell.apps.iter().find(|told| told.key == *key));
            shell.front(object.map(|told| &told.object));
            changed = true;
        }
        if is_new(&|old| old.title == front.title && old.state == front.state) {
            shell.window(front.title.clone(), front.state);
            changed = true;
        }
        if is_new(&|old| old.app == front.app && old.menus == front.menus && old.rank == front.rank) {
            match (&front.menus.gtk, &front.menus.dbus) {
                (_, Some((bus, path))) => shell.dbus_menu(bus.clone(), path.clone()),
                (Some(gtk), None) => shell.gtk_menu(
                    gtk.bus.clone(), gtk.menu_bar.clone(), gtk.app_menu.clone(), gtk.app_actions.clone(), gtk.window_actions.clone(),
                ),
                (None, None) => shell.no_menu(front.rank.0, front.rank.1),
            }
            changed = true;
        }
        if is_new(&|old| old.screen == front.screen) {
            shell.screen(front.screen.clone());
            changed = true;
        }
        self.shell.front = Some(front);
        let tones: HashMap<_, _> = self.screens.iter().map(|screen| (screen.output.name(), screen.wallpaper.is_dark)).collect();
        for (name, is_dark) in tones.iter().filter(|(name, is_dark)| self.shell.tones.get(*name) != Some(is_dark)) {
            shell.wallpaper_tone(name.clone(), *is_dark as u32);
            changed = true;
        }
        self.shell.tones = tones;
        changed |= self.tell_switcher(&shell);
        if changed {
            shell.done();
        }
    }

    /// The row of apps that Command-Tab shows. Returns whether it changed.
    fn tell_switcher(&mut self, shell: &LarkspurShellV1) -> bool {
        let now = self.switcher.shown().map(|(apps, chosen)| (apps.to_vec(), chosen.clone()));
        if self.shell.switcher == now {
            return false;
        }
        let object = |key: &AppKey| self.shell.apps.iter().find(|told| told.key == *key).map(|told| &told.object);
        if let Some((apps, _)) = now.as_ref().filter(|(apps, _)| self.shell.switcher.as_ref().is_none_or(|old| old.0 != *apps)) {
            apps.iter().filter_map(object).for_each(|app| shell.switcher_app(app));
        }
        shell.switcher(now.as_ref().and_then(|(_, chosen)| object(chosen)));
        self.shell.switcher = now;
        true
    }

    /// The same for the windows. Returns whether anything changed.
    fn tell_windows_to_shell(&mut self, shell: &LarkspurShellV1, client: &Client) -> bool {
        let windows = self.windows_for_dock();
        let mut changed = false;
        self.shell.windows.retain(|told| {
            let stays = windows.contains(&told.window);
            if !stays {
                told.object.closed();
                changed = true;
            }
            stays
        });
        for window in windows {
            let index = match self.shell.windows.iter().position(|told| told.window == window) {
                Some(index) => index,
                None => {
                    let surface = window.surface().wl_surface().downgrade();
                    let made = client.create_resource::<LarkspurShellWindowV1, _, Self>(&self.display_handle, 1, surface);
                    let Ok(object) = made else { return changed };
                    shell.window_added(&object);
                    self.shell.windows.push(ToldWindow { window: window.clone(), object, app: None, title: None, state: None, size: None, thumbnail: None });
                    self.shell.windows.len() - 1
                }
            };
            let is_minimized = self.is_minimized(&window);
            let mut now = DockWindowState::empty();
            now.set(DockWindowState::Minimized, is_minimized);
            now.set(DockWindowState::Main, self.main_window.as_ref() == Some(&window));
            let size = window.geometry().size;
            let size = is_minimized.then_some((size.w.max(1) as u32, size.h.max(1) as u32));
            let (key, title) = (app(&window), window.title());
            let owner = self.shell.apps.iter().find(|told| Some(&told.key) == key.as_ref()).map(|told| told.object.clone());
            let told = &mut self.shell.windows[index];
            if told.app != key {
                if let Some(owner) = owner {
                    told.object.app(&owner);
                    told.app = key;
                    changed = true;
                }
            }
            if told.title.as_ref() != Some(&title) {
                told.object.title(title.clone());
                told.title = Some(title);
                changed = true;
            }
            // The size first, so that the Dock can make room at once.
            if size.is_some() && told.size != size {
                let (w, h) = size.unwrap();
                told.object.size(w, h);
                told.size = size;
                changed = true;
            }
            if told.state != Some(now) {
                told.object.state(now);
                told.state = Some(now);
                changed = true;
            }
        }
        changed
    }

    /// The apps that Command-Tab goes through. The shell is only one while it
    /// shows a window.
    pub fn switchable_apps(&self) -> Vec<AppKey> {
        let shows = |identity: &Identity, windows: u32| identity.kind != Kind::Shell || windows > 0;
        self.running_apps().into_iter().filter(|(_, id, now)| shows(id, now.2)).map(|(key, ..)| key).collect()
    }

    /// Every app with a window, and native ones without.
    fn running_apps(&self) -> Vec<(AppKey, Identity, (bool, bool, u32))> {
        let pid = |client: &Client| client.get_credentials(&self.display_handle).map_or(0, |c| c.pid.max(0) as u32);
        let mut out: Vec<(AppKey, Identity, (bool, bool, u32))> = Vec::new();
        for native in &self.apps {
            let Some(client) = native.object.client() else { continue };
            let kind = if is_shell(&client) { Kind::Shell } else { Kind::Native };
            let identity = Identity { kind, id: native.id.clone(), name: native.name.clone(), pid: pid(&client) };
            let key = (client.id(), None);
            let hidden = self.hidden_apps.contains(&key);
            out.push((key, identity, (hidden, false, 0)));
        }
        let mut windows: Vec<&Window> = self.all_windows().collect();
        windows.sort_by_key(|w| state(w).order);
        for window in windows {
            let Some(key) = app(window) else { continue };
            let busy = self.is_busy(window);
            if let Some((.., now)) = out.iter_mut().find(|(k, ..)| *k == key) {
                (now.1, now.2) = (now.1 || busy, now.2 + 1);
                continue;
            }
            let Some(client) = window.surface().wl_surface().client() else { continue };
            let is_x11 = client.get_data::<ClientState>().is_some_and(|c| c.role == Role::X11);
            let id = window.app_id();
            let kind = match keys_for(&id) {
                _ if self.shortcuts.app(&id).is_raw => Kind::Raw,
                Keys::Browser => Kind::Browser,
                Keys::Terminal => Kind::Terminal,
                _ => Kind::Linux,
            };
            let identity = Identity { kind, id, name: String::new(), pid: if is_x11 { 0 } else { pid(&client) } };
            let hidden = self.hidden_apps.contains(&key);
            out.push((key, identity, (hidden, busy, 1)));
        }
        out
    }

    fn front(&self) -> Front {
        let key = self.front_app.clone();
        let main = self.main_window.clone().filter(|w| app(w) == key).or_else(|| self.active_window());
        let mut state_now = WindowState::empty();
        let (mut title, mut offered, mut rank) = (String::new(), Menus::default(), (0, 0));
        if let Some(window) = &main {
            let rules = rules(window);
            let full = state(window).mode == Mode::Fullscreen;
            state_now |= WindowState::Exists;
            state_now.set(WindowState::Closable, rules.allow(Buttons::Close));
            state_now.set(WindowState::Minimizable, rules.allow(Buttons::Minimize) && !full);
            state_now.set(WindowState::Zoomable, rules.allow(Buttons::Zoom) && !is_fixed_size(window));
            state_now.set(WindowState::Fullscreen, full);
            title = window.title();
            // A dialog has the menus of the window it belongs to.
            let base = self.line_of(window).pop().unwrap_or_else(|| window.clone());
            offered = menus(window);
            if offered == Menus::default() {
                offered = menus(&base);
            }
            let mut siblings: Vec<_> = self
                .all_windows()
                .filter(|w| app(w) == key && !is_panel(w) && self.parent_of(w).is_none())
                .map(|w| (state(w).order, w.clone()))
                .collect();
            siblings.sort_by_key(|(order, _)| *order);
            let at = siblings.iter().position(|(_, w)| *w == base).unwrap_or(0);
            rank = (at as u32, siblings.len() as u32);
        }
        let screen = self.screens.get(self.active_screen()).map(|s| s.name.clone()).unwrap_or_default();
        Front { app: key, title, state: state_now, menus: offered, rank, screen }
    }

    // --- Doing

    /// The window of an app that its commands are for.
    fn window_in_front(&self, key: &AppKey) -> Option<Window> {
        let is_theirs = |w: &&Window| app(w).as_ref() == Some(key);
        self.main_window.as_ref().filter(is_theirs).or_else(|| {
            self.space.elements().rev().find(|w| is_theirs(w) && !is_panel(w))
        }).cloned()
    }

    /// Brings an app to the front with all of its windows. Without any, the
    /// last one that was minimized comes back, or the app may open a new one.
    pub fn activate_app(&mut self, key: &AppKey) {
        self.bring_app_forward(key, true);
    }

    /// The same, where `fully` is false if an app without windows on the
    /// screen comes to the front just like that.
    pub fn bring_app_forward(&mut self, key: &AppKey, fully: bool) {
        let family = self.kin(key);
        self.close_overview();
        self.hidden_apps.retain(|hidden| !family.contains(hidden));
        self.update_hidden(Some(key));
        for member in &family {
            self.raise_app(member);
        }
        if let Some(window) = family.iter().rev().find_map(|member| self.window_in_front(member)) {
            return self.focus_window(Some(window));
        }
        let is_theirs = |w: &&Window| app(w).is_some_and(|key| family.contains(&key));
        // On another desktop, where it was last in front.
        let elsewhere = self.hidden.iter().rev().map(|(w, _)| w);
        let elsewhere = elsewhere.filter(|w| is_theirs(w) && !is_panel(w) && !self.is_on_desk(w)).next().cloned();
        if let Some(window) = elsewhere {
            return self.focus_window(Some(window));
        }
        let minimized = self.shelf.iter().rev().find(is_theirs).cloned();
        if let Some(window) = minimized.filter(|_| fully) {
            return self.restore(&window);
        }
        if let Some(native) = self.app_object(key).filter(|_| fully) {
            native.object.reopen();
        }
        self.focus_window(None);
        self.stay_with(key.clone());
    }

    /// The app that has the keyboard is recording a shortcut, so every key is its own.
    pub fn is_recording_keys(&self) -> bool {
        let Some(recorder) = &self.capturing_keys else { return false };
        let focus = self.seat.get_keyboard().and_then(|keyboard| keyboard.current_focus());
        focus.and_then(|focus| focus.0.client()).is_some_and(|client| client.id() == *recorder)
    }

    pub fn unhide_app(&mut self, key: &AppKey) {
        let family = self.kin(key);
        self.hidden_apps.retain(|hidden| !family.contains(hidden));
        self.update_hidden(self.front_app.clone().as_ref());
        // It comes back behind what is in use.
        if let Some(window) = self.active_window() {
            self.focus_window(Some(window));
        }
        self.windows_changed();
    }

    /// All windows of an app in front of the others, in the order they have.
    fn raise_app(&mut self, key: &AppKey) {
        let windows: Vec<_> = self.space.elements().filter(|w| app(w).as_ref() == Some(key)).cloned().collect();
        for window in windows {
            self.space.raise_element(&window, false);
        }
        self.needs_redraw = true;
    }

    pub fn hide_app(&mut self, key: &AppKey) {
        let family = self.kin(key);
        for member in &family {
            if !self.hidden_apps.contains(member) {
                self.hidden_apps.push(member.clone());
            }
        }
        self.close_menu();
        if self.front_app.as_ref().is_some_and(|front| family.contains(front)) {
            let is_other = |w: &&Window| app(w).is_none_or(|key| !family.contains(&key)) && !is_panel(w);
            let next = self.space.elements().rev().find(is_other).cloned();
            self.focus_window(next);
        } else {
            self.update_hidden(self.front_app.clone().as_ref());
        }
        self.windows_changed();
    }

    pub fn hide_others(&mut self, key: &AppKey) {
        let family = self.kin(key);
        let others: Vec<_> = self.all_windows().filter_map(app).filter(|other| !family.contains(other)).collect();
        for other in others {
            if !self.hidden_apps.contains(&other) {
                self.hidden_apps.push(other);
            }
        }
        self.update_hidden(Some(key));
        self.windows_changed();
    }

    pub fn show_all(&mut self) {
        self.hidden_apps.clear();
        self.update_hidden(self.front_app.clone().as_ref());
        // Those that come back must not cover what is in use.
        if let Some(window) = self.active_window() {
            self.focus_window(Some(window));
        }
        self.windows_changed();
    }

    fn windows_changed(&mut self) {
        self.pointer_stale = true;
        self.needs_redraw = true;
    }

    /// Gives the keyboard back first if a menu of the shell had it, as the
    /// command is for the window that was in use before.
    pub fn finish_shell_menu(&mut self) {
        self.popups.cleanup();
        self.forget_closed_menu();
    }

    fn command(&mut self, key: &AppKey, command: Command) {
        self.finish_shell_menu();
        let window = self.window_in_front(key);
        match (command, window) {
            (Command::Activate, _) => self.activate_app(key),
            (Command::Hide, _) => self.hide_app(key),
            (Command::HideOthers, _) => self.hide_others(key),
            (Command::ShowAll, _) => self.show_all(),
            // As with the key, which an app may know itself.
            (Command::Quit, _)
                if self.app_object(key).is_none()
                    && self.active_window().is_some_and(|w| app(&w).as_ref() == Some(key)) =>
            {
                self.press_shortcut(key, "q", 8)
            }
            (Command::Quit, _) => self.quit_app(key),
            (Command::ForceQuit, _) => self.force_quit(key),
            (Command::BringAllToFront, _) => {
                self.raise_app(key);
                let window = self.active_window().filter(|w| app(w).as_ref() == Some(key));
                if let Some(window) = window {
                    self.focus_window(Some(window));
                }
            }
            (Command::CloseWindow, Some(window)) => {
                // Like the close button, it does not get past a sheet.
                if rules(&window).allow(Buttons::Close) && self.blocker(&window).is_none() {
                    window.surface().send_close();
                }
            }
            (Command::Minimize, Some(window)) => self.minimize(&window),
            (Command::Zoom, Some(window)) => {
                if rules(&window).allow(Buttons::Zoom) && self.blocker(&window).is_none() {
                    self.toggle_zoom(&window);
                }
            }
            (Command::Fullscreen, Some(window)) => self.toggle_fullscreen(&window),
            _ => {}
        }
    }

    /// Types a Command-key shortcut into an app that does not know them.
    fn press_shortcut(&mut self, key: &AppKey, name: &str, modifiers: u32) {
        self.finish_shell_menu();
        let Some(window) = self.active_window().filter(|w| app(w).as_ref() == Some(key)) else { return };
        let held = ModifiersState {
            shift: modifiers & 1 != 0,
            ctrl: modifiers & 2 != 0,
            alt: modifiers & 4 != 0,
            logo: modifiers & 8 != 0,
            ..Default::default()
        };
        let Some((code, letter)) = code_named(self, name) else {
            return tracing::debug!("no key types {name:?}");
        };
        let surface = window.surface().wl_surface().clone();
        let (keys, time) = (self.keys_of(&surface), self.start_time.elapsed().as_millis() as u32);
        if let Some(rules) = self.rules_for_keys(&surface).filter(|_| !keys.is_raw()) {
            let press = Press::new(&held, code, letter);
            let wanted = rules.chosen(&press).or_else(|| self.shortcuts.known(&rules, keys, &press)).map(<[_]>::to_vec);
            if let Some(wanted) = wanted {
                self.press_named((code + 8).into(), &wanted, time);
                return self.release_chord(time);
            }
        }
        let chords = match translate(keys, &held, code, letter) {
            Translation::Chords(chords) => chords,
            Translation::Same => vec![chord(&held, code)],
            Translation::Nothing => return,
            Translation::CloseWindow => return self.command(key, Command::CloseWindow),
            Translation::QuitApp => return self.quit_app(key),
        };
        self.press_chords((code + 8).into(), &chords, time);
        self.release_chord(time);
    }
}

// --- Protocol

impl GlobalDispatch<LarkspurShellV1, ()> for Larkspur {
    fn bind(
        state: &mut Self, _: &DisplayHandle, _: &Client, shell: New<LarkspurShellV1>, _: &(),
        init: &mut DataInit<'_, Self>,
    ) {
        // The latest one counts; everything is told to it afresh.
        state.shell.object = Some(init.init(shell, ()));
        state.shell.apps.clear();
        state.shell.windows.clear();
        state.shell.spaces.clear();
        state.shell.overview = None;
        state.shell.front = None;
        state.shell.switcher = None;
        state.shell.tones.clear();
        state.devices.forget_told();
        state.close_overview();
        state.shell.recording(state.capture.is_recording());
        state.tell_tablet_mode();
    }

    fn can_view(client: Client, _: &()) -> bool {
        is_shell(&client)
    }
}

impl Dispatch<LarkspurShellV1, ()> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &LarkspurShellV1, request: larkspur_shell_v1::Request, _: &(), _: &DisplayHandle,
        _: &mut DataInit<'_, Self>,
    ) {
        match &request {
            larkspur_shell_v1::Request::UseLayout { index } => state.use_layout(*index),
            larkspur_shell_v1::Request::Lock => state.lock(),
            larkspur_shell_v1::Request::PressKey { key, pressed } => state.press_screen_key(*key, *pressed != 0),
            larkspur_shell_v1::Request::RemotePoint { screen, x, y, width, height } => state.remote_point(screen, *x, *y, *width, *height),
            larkspur_shell_v1::Request::RemoteMove { dx, dy } => state.remote_move(*dx, *dy),
            larkspur_shell_v1::Request::RemoteButton { button, pressed } => state.remote_button(*button, *pressed != 0),
            larkspur_shell_v1::Request::RemoteScroll { dx, dy, steps_x, steps_y, finished } => {
                state.remote_scroll(*dx, *dy, (*steps_x, *steps_y), *finished != 0)
            }
            larkspur_shell_v1::Request::RemoteKey { key, is_symbol, pressed } => state.remote_typed(*key, *is_symbol != 0, *pressed != 0),
            larkspur_shell_v1::Request::Wake => {
                state.somebody_is_there();
            }
            larkspur_shell_v1::Request::TakePicture { kind: WEnum::Value(kind) } => {
                use larkspur_shell_v1::Picture;
                state.take_picture(match kind { Picture::Screen => Wanted::Screen, Picture::Area => Wanted::Area, Picture::Share => Wanted::Share, _ => Wanted::Panel }, false)
            }
            larkspur_shell_v1::Request::StopRecording => state.stop_recording(),
            larkspur_shell_v1::Request::EndSession => {
                tracing::info!("logging out");
                state.loop_signal.stop()
            }
            larkspur_shell_v1::Request::ShowOverview { kind: WEnum::Value(kind) } => state.show_overview(*kind),
            larkspur_shell_v1::Request::SetOverviewPart { surface, top } => state.set_overview_part(surface.clone(), *top),
            larkspur_shell_v1::Request::AddSpace { screen } => {
                if let Some(index) = state.screens.iter().position(|s| s.name == *screen) {
                    state.add_desk(index);
                }
            }
            larkspur_shell_v1::Request::PlaceNewSpace { surface, x, y, width, height } => {
                state.place_space(surface, None, given(*x, *y, *width, *height), 0.0);
            }
            _ => {}
        }
        if let larkspur_shell_v1::Request::SetDock { surface, edge, thickness, hides } = request {
            let edge = edge.into_result().unwrap_or(larkspur_shell_v1::Edge::Bottom);
            state.shell.dock.set(surface, edge, thickness.min(1000), hides != 0);
            state.needs_redraw = true;
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurShellV1, _: &()) {
        if state.shell.object.as_ref() == Some(object) {
            state.shell.object = None;
            state.shell.apps.clear();
            state.shell.windows.clear();
            state.shell.spaces.clear();
            state.shell.front = None;
            state.shell.switcher = None;
            state.shell.tones.clear();
            state.shell.overview = None;
            // Nobody would be there to leave it with the mouse.
            state.close_overview();
        }
    }
}

impl Dispatch<LarkspurShellAppV1, AppKey> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, object: &LarkspurShellAppV1, request: larkspur_shell_app_v1::Request,
        key: &AppKey, _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_shell_app_v1::{Error, Request};
        match request {
            Request::Command { command: WEnum::Value(command) } => state.command(key, command),
            Request::Command { .. } => object.post_error(Error::InvalidCommand, "unknown command"),
            Request::UpdateMenu { serial } => {
                if let Some(native) = state.app_object(key).filter(|app| app.object.version() >= 2) {
                    native.object.update_menu(serial);
                }
            }
            Request::Choose { item } => {
                state.finish_shell_menu();
                if let Some(native) = state.app_object(key).filter(|app| app.object.version() >= 2) {
                    native.object.choose(item);
                }
            }
            Request::PointSwitcher { clicked } => state.point_switcher_at(key, clicked != 0),
            Request::Press { key: name, modifiers } => state.press_shortcut(key, &name, modifiers),
            Request::Destroy => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurShellAppV1, _: &AppKey) {
        state.shell.apps.retain(|told| told.object != *object);
    }
}
