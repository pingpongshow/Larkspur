//! Things that apps let the user drag to other apps, and the picture that the
//! app shows under the pointer meanwhile.

use smithay::{
    input::Seat,
    reexports::wayland_server::protocol::{wl_data_source::WlDataSource, wl_surface::WlSurface},
    utils::{IsAlive, Logical, Point},
    wayland::{
        compositor::{with_states, SurfaceAttributes},
        selection::data_device::{ClientDndGrabHandler, ServerDndGrabHandler},
    },
};

use crate::{screens::set_scale, state::Larkspur};

pub struct Dragging {
    icon: Option<WlSurface>,
    /// Where the picture lies, seen from the pointer.
    offset: Point<i32, Logical>,
}

impl Dragging {
    pub fn icon(&self) -> Option<(&WlSurface, Point<f64, Logical>)> {
        self.icon.as_ref().filter(|icon| icon.alive()).map(|icon| (icon, self.offset.to_f64()))
    }
}

impl Larkspur {
    /// An app moves the picture by attaching the next one with an offset.
    pub fn drag_committed(&mut self, surface: &WlSurface) {
        let Some(dragging) = self.dragging.as_mut().filter(|d| d.icon.as_ref() == Some(surface)) else { return };
        let delta = with_states(surface, |states| {
            states.cached_state.get::<SurfaceAttributes>().current().buffer_delta.take()
        });
        dragging.offset += delta.unwrap_or_default();
    }
}

impl ClientDndGrabHandler for Larkspur {
    fn started(&mut self, _: Option<WlDataSource>, icon: Option<WlSurface>, seat: Seat<Self>) {
        if let Some(icon) = &icon {
            let screen = self.screen_at(seat.get_pointer().unwrap().current_location());
            set_scale(icon, self.screens[screen].scale());
        }
        self.dragging = Some(Dragging { icon, offset: Point::default() });
        self.needs_redraw = true;
    }

    fn dropped(&mut self, _: Option<WlSurface>, _: bool, _: Seat<Self>) {
        self.dragging = None;
        self.pointer_stale = true;
        self.needs_redraw = true;
    }
}

impl ServerDndGrabHandler for Larkspur {}
