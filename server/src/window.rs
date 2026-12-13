//! A window as the rest of the server sees it: what the app shows, together
//! with the title bar we draw for apps that have none.

use std::ops::Deref;

use smithay::{
    desktop::{self, space::SpaceElement},
    output::Output,
    reexports::wayland_protocols::xdg::{
        decoration::zv1::server::zxdg_toplevel_decoration_v1::Mode as Decoration,
        shell::server::xdg_toplevel::State as XdgState,
    },
    utils::{IsAlive, Logical, Point, Rectangle, Size},
    wayland::{
        compositor::with_states,
        shell::xdg::{ToplevelState, ToplevelSurface, XdgToplevelSurfaceData},
    },
};

/// The height of a drawn title bar, the same as in native windows.
pub const BAR: i32 = 38;

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Window(desktop::Window);

/// The bar a window has in some state, agreed on or only asked for.
pub fn bar_in(state: &ToplevelState) -> i32 {
    let drawn = state.decoration_mode == Some(Decoration::ServerSide) && !state.states.contains(XdgState::Fullscreen);
    if drawn { BAR } else { 0 }
}

impl Window {
    pub fn new(surface: ToplevelSurface) -> Self {
        Self(desktop::Window::new_wayland_window(surface))
    }

    /// All windows are Wayland ones: X11 apps come through a helper.
    pub fn surface(&self) -> &ToplevelSurface {
        self.0.toplevel().expect("only Wayland windows are made")
    }

    /// The height of the title bar that is drawn for it now.
    pub fn bar(&self) -> i32 {
        bar_in(&self.surface().current_state())
    }

    /// What the app itself shows, within its surface.
    pub fn content(&self) -> Rectangle<i32, Logical> {
        self.0.geometry()
    }

    /// The whole window, title bar included, relative to the app's surface.
    pub fn geometry(&self) -> Rectangle<i32, Logical> {
        self.with_bar(self.content())
    }

    /// As `geometry`, with what the app draws around its window.
    pub fn bbox(&self) -> Rectangle<i32, Logical> {
        let all = self.0.bbox();
        if self.content() == all { self.with_bar(all) } else { all.merge(self.geometry()) }
    }

    pub fn bbox_with_popups(&self) -> Rectangle<i32, Logical> {
        self.0.bbox_with_popups().merge(self.bbox())
    }

    fn with_bar(&self, mut area: Rectangle<i32, Logical>) -> Rectangle<i32, Logical> {
        if !area.is_empty() {
            let bar = self.bar();
            area.loc.y -= bar;
            area.size.h += bar;
        }
        area
    }

    /// Tells the app how large to be, given the size of the whole window.
    pub fn set_pending_size(&self, size: Size<i32, Logical>) {
        self.surface().with_pending_state(|s| s.size = Some((size.w, (size.h - bar_in(s)).max(1)).into()));
    }

    pub fn title(&self) -> String {
        self.described(|data| data.title.clone())
    }

    pub fn app_id(&self) -> String {
        self.described(|data| data.app_id.clone())
    }

    fn described(&self, what: impl FnOnce(&smithay::wayland::shell::xdg::XdgToplevelSurfaceRoleAttributes) -> Option<String>) -> String {
        described(self.surface().wl_surface(), what)
    }
}

fn described(surface: &smithay::reexports::wayland_server::protocol::wl_surface::WlSurface, what: impl FnOnce(&smithay::wayland::shell::xdg::XdgToplevelSurfaceRoleAttributes) -> Option<String>) -> String {
    with_states(surface, |states| what(&states.data_map.get::<XdgToplevelSurfaceData>()?.lock().unwrap())).unwrap_or_default()
}

/// The same for a window of which only the surface is known.
pub fn app_id_of(surface: &smithay::reexports::wayland_server::protocol::wl_surface::WlSurface) -> String {
    described(surface, |data| data.app_id.clone())
}

impl Deref for Window {
    type Target = desktop::Window;
    fn deref(&self) -> &desktop::Window {
        &self.0
    }
}

impl IsAlive for Window {
    fn alive(&self) -> bool {
        self.0.alive()
    }
}

impl SpaceElement for Window {
    fn geometry(&self) -> Rectangle<i32, Logical> {
        self.geometry()
    }
    fn bbox(&self) -> Rectangle<i32, Logical> {
        self.bbox_with_popups()
    }
    fn is_in_input_region(&self, point: &Point<f64, Logical>) -> bool {
        self.0.is_in_input_region(point)
    }
    fn z_index(&self) -> u8 {
        self.0.z_index()
    }
    fn set_activate(&self, activated: bool) {
        SpaceElement::set_activate(&self.0, activated)
    }
    fn output_enter(&self, output: &Output, overlap: Rectangle<i32, Logical>) {
        self.0.output_enter(output, overlap)
    }
    fn output_leave(&self, output: &Output) {
        self.0.output_leave(output)
    }
    fn refresh(&self) {
        SpaceElement::refresh(&self.0)
    }
}
