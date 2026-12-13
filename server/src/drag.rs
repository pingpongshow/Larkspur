//! Things that apps let the user drag to other apps, and the picture that the
//! app shows under the pointer meanwhile.

use smithay::{
    input::{pointer::MotionEvent, Seat},
    reexports::wayland_server::protocol::{wl_data_source::WlDataSource, wl_surface::WlSurface},
    utils::{IsAlive, Logical, Point, SERIAL_COUNTER},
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
    /// Where the pointer was at first.
    start: Point<f64, Logical>,
}

impl Dragging {
    pub fn icon(&self) -> Option<(&WlSurface, Point<f64, Logical>)> {
        self.icon.as_ref().filter(|icon| icon.alive()).map(|icon| (icon, self.offset.to_f64()))
    }
}

impl Larkspur {
    /// Ends a drag without a drop. The app that lost it learns that too.
    pub fn cancel_drag(&mut self, time: u32) {
        let pointer = self.seat.get_pointer().unwrap();
        // Ending the grab drops on what is below, so first nothing must be.
        let event = MotionEvent { location: pointer.current_location(), serial: SERIAL_COUNTER.next_serial(), time };
        pointer.motion(self, None, &event);
        pointer.unset_grab(self, SERIAL_COUNTER.next_serial(), time);
        pointer.frame(self);
    }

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
        let start = seat.get_pointer().unwrap().current_location();
        if let Some(icon) = &icon {
            let screen = self.screen_at(start);
            set_scale(icon, self.screens[screen].scale());
        }
        self.dragging = Some(Dragging { icon, offset: Point::default(), start });
        self.needs_redraw = true;
    }

    fn dropped(&mut self, _: Option<WlSurface>, is_taken: bool, _: Seat<Self>) {
        let dragging = self.dragging.take().filter(|_| !is_taken);
        if let Some((icon, offset, start)) = dragging.as_ref().and_then(|d| d.icon().map(|(icon, offset)| (icon.clone(), offset, d.start))) {
            // The pointer is locked until this returns.
            self.loop_handle.insert_idle(move |state| state.fly_back(&icon, offset, start));
        }
        self.pointer_stale = true;
        self.needs_redraw = true;
    }
}

impl ServerDndGrabHandler for Larkspur {}
