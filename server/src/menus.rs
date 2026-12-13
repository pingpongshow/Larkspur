//! Where the menus of Linux apps are. GTK apps, Firefox and KDE apps can leave
//! out their own menu bar and say for each window where on D-Bus to find it.
//! The shell reads the menus from there; the window server only passes this on.

use std::sync::Mutex;

use smithay::{
    reexports::wayland_server::{
        protocol::wl_surface::WlSurface, Client, DataInit, Dispatch, DisplayHandle, GlobalDispatch, New, Resource, Weak,
    },
    wayland::{compositor::with_states, xdg_system_bell::XdgSystemBellHandler},
};

use crate::{
    protocols::{
        appmenu::{
            org_kde_kwin_appmenu::{self, OrgKdeKwinAppmenu},
            org_kde_kwin_appmenu_manager::{self, OrgKdeKwinAppmenuManager},
        },
        gtk::{
            gtk_shell1::{self, Capability, GtkShell1},
            gtk_surface1::{self, GtkSurface1},
        },
    },
    state::{ClientState, Larkspur, Role},
    window::Window,
};

#[derive(Clone, Debug, Default, PartialEq)]
pub struct GtkMenus {
    pub bus: String,
    pub menu_bar: String,
    pub app_menu: String,
    pub app_actions: String,
    pub window_actions: String,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Menus {
    pub gtk: Option<GtkMenus>,
    pub dbus: Option<(String, String)>,
}

/// D-Bus names have at most this many bytes; paths may be longer, but no
/// honest one is.
const LONGEST: usize = 255;

fn change(surface: &Weak<WlSurface>, change: impl FnOnce(&mut Menus)) {
    let Ok(surface) = surface.upgrade() else { return };
    with_states(&surface, |states| {
        let menus = states.data_map.get_or_insert_threadsafe(Mutex::<Menus>::default);
        change(&mut menus.lock().unwrap());
    });
}

pub fn menus(window: &Window) -> Menus {
    with_states(window.surface().wl_surface(), |states| {
        states.data_map.get::<Mutex<Menus>>().map(|menus| menus.lock().unwrap().clone()).unwrap_or_default()
    })
}

fn is_app(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == Role::App)
}

impl GlobalDispatch<GtkShell1, ()> for Larkspur {
    fn bind(
        state: &mut Self, _: &DisplayHandle, _: &Client, shell: New<GtkShell1>, _: &(), init: &mut DataInit<'_, Self>,
    ) {
        let shell = init.init(shell, ());
        // Without a menu bar to show them in, apps keep their menus themselves.
        let can = if state.shell.is_expected() { Capability::GlobalMenuBar } else { Capability::empty() };
        shell.capabilities(can.bits());
    }

    fn can_view(client: Client, _: &()) -> bool {
        is_app(&client)
    }
}

impl Dispatch<GtkShell1, ()> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &GtkShell1, request: gtk_shell1::Request, _: &(), _: &DisplayHandle,
        init: &mut DataInit<'_, Self>,
    ) {
        match request {
            gtk_shell1::Request::GetGtkSurface { gtk_surface, surface } => {
                init.init(gtk_surface, surface.downgrade());
            }
            gtk_shell1::Request::SystemBell { .. } => state.ring(None),
            _ => {}
        }
    }
}

impl Dispatch<GtkSurface1, Weak<WlSurface>> for Larkspur {
    fn request(
        state: &mut Self, client: &Client, _: &GtkSurface1, request: gtk_surface1::Request, surface: &Weak<WlSurface>,
        _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use gtk_surface1::Request;
        match request {
            Request::SetDbusProperties {
                app_menu_path, menubar_path, window_object_path, application_object_path, unique_bus_name, ..
            } => {
                let text = |s: Option<String>| s.filter(|s| s.len() <= LONGEST).unwrap_or_default();
                let new = GtkMenus {
                    bus: text(unique_bus_name),
                    menu_bar: text(menubar_path),
                    app_menu: text(app_menu_path),
                    app_actions: text(application_object_path),
                    window_actions: text(window_object_path),
                };
                let is_useful = !new.bus.is_empty() && !(new.menu_bar.is_empty() && new.app_menu.is_empty());
                change(surface, |menus| menus.gtk = is_useful.then_some(new));
            }
            // As with xdg-activation, only the app in use may bring up a window.
            Request::Present { .. } => {
                let owner = state.active_window().and_then(|w| w.surface().wl_surface().client());
                let window = surface.upgrade().ok().and_then(|s| state.window_for(&s));
                if let Some(window) = window.filter(|_| owner.is_some_and(|c| c.id() == client.id())) {
                    if window.surface().is_initial_configure_sent() && !state.is_minimized(&window) {
                        state.focus_window(Some(window));
                    }
                }
            }
            _ => {}
        }
    }
}

impl GlobalDispatch<OrgKdeKwinAppmenuManager, ()> for Larkspur {
    fn bind(
        _: &mut Self, _: &DisplayHandle, _: &Client, manager: New<OrgKdeKwinAppmenuManager>, _: &(),
        init: &mut DataInit<'_, Self>,
    ) {
        init.init(manager, ());
    }

    fn can_view(client: Client, _: &()) -> bool {
        is_app(&client)
    }
}

impl Dispatch<OrgKdeKwinAppmenuManager, ()> for Larkspur {
    fn request(
        _: &mut Self, _: &Client, _: &OrgKdeKwinAppmenuManager, request: org_kde_kwin_appmenu_manager::Request, _: &(),
        _: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        if let org_kde_kwin_appmenu_manager::Request::Create { id, surface } = request {
            init.init(id, surface.downgrade());
        }
    }
}

impl Dispatch<OrgKdeKwinAppmenu, Weak<WlSurface>> for Larkspur {
    fn request(
        _: &mut Self, _: &Client, _: &OrgKdeKwinAppmenu, request: org_kde_kwin_appmenu::Request,
        surface: &Weak<WlSurface>, _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        change(surface, |menus| {
            menus.dbus = match request {
                org_kde_kwin_appmenu::Request::SetAddress { service_name, object_path }
                    if (1..=LONGEST).contains(&service_name.len()) && (1..=LONGEST).contains(&object_path.len()) =>
                {
                    Some((service_name, object_path))
                }
                _ => None,
            }
        });
    }
}
