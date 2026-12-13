//! Interactive window move and resize.

use smithay::{
    input::pointer::{
        AxisFrame, ButtonEvent, GestureHoldBeginEvent, GestureHoldEndEvent, GesturePinchBeginEvent,
        GesturePinchEndEvent, GesturePinchUpdateEvent, GestureSwipeBeginEvent, GestureSwipeEndEvent,
        GestureSwipeUpdateEvent, GrabStartData, MotionEvent, PointerGrab, PointerInnerHandle,
        RelativeMotionEvent,
    },
    reexports::{
        wayland_protocols::xdg::shell::server::xdg_toplevel::{self, ResizeEdge},
        wayland_server::protocol::wl_surface::WlSurface,
    },
    utils::{Logical, Point, Rectangle},
};

use crate::{
    state::Larkspur,
    window::Window,
    windows::{clamp_size, edge_icon, negotiate, request_size, state, Anchor, Mode},
};

pub enum Action {
    Move,
    Resize(ResizeEdge),
}

pub struct WindowGrab {
    pub start: GrabStartData<Larkspur>,
    pub window: Window,
    pub initial: Rectangle<i32, Logical>,
    pub action: Action,
    /// How far the mouse must go before the window follows, so that a click
    /// with an unsteady hand does not nudge it.
    pub slack: f64,
}

impl WindowGrab {
    /// Prepares the window for being dragged. `None` if it may not be now.
    pub fn new(data: &mut Larkspur, window: Window, start: GrabStartData<Larkspur>, action: Action) -> Option<Self> {
        let initial = data.space.element_geometry(&window)?;
        {
            let mut st = state(&window);
            if st.mode == Mode::Fullscreen || st.visual.is_some() {
                return None;
            }
            if let Action::Resize(edge) = action {
                st.anchor = Some(Anchor { edges: edge as u32, initial });
                st.resizing = true;
                data.grab_cursor = Some(edge_icon(edge));
            }
        }
        if let Action::Resize(_) = action {
            data.become_normal(&window);
            window.surface().with_pending_state(|s| {
                s.states.set(xdg_toplevel::State::Resizing);
            });
        }
        Some(Self { start, window, initial, action, slack: 0.0 })
    }
}

type Focus = Option<(WlSurface, Point<f64, Logical>)>;
type Handle<'a> = PointerInnerHandle<'a, Larkspur>;

macro_rules! forward {
    ($($name:ident: $event:ty),* $(,)?) => {$(
        fn $name(&mut self, data: &mut Larkspur, handle: &mut Handle<'_>, event: &$event) {
            handle.$name(data, event)
        }
    )*};
}

impl PointerGrab<Larkspur> for WindowGrab {
    fn motion(&mut self, data: &mut Larkspur, handle: &mut Handle<'_>, _: Focus, event: &MotionEvent) {
        // While a window is being dragged, no app receives the pointer.
        handle.motion(data, None, event);
        let moved = event.location - self.start.location;
        if moved.x.abs().max(moved.y.abs()) < self.slack {
            return;
        }
        self.slack = 0.0;
        let delta = moved.to_i32_round::<i32>();
        match self.action {
            Action::Move => {
                // Always leave enough of the title bar on screen to drag it back.
                let screen = data.area(data.screen_at(event.location));
                let mut to = self.initial.loc + delta;
                let left = screen.loc.x + 80 - self.initial.size.w;
                to.x = to.x.clamp(left, (screen.loc.x + screen.size.w - 80).max(left));
                let top = screen.loc.y + data.shell.bar;
                to.y = to.y.clamp(top, top + (screen.size.h - data.shell.bar - 30).max(0));
                if to != self.initial.loc {
                    let mut st = state(&self.window);
                    st.fits_screen = false;
                    // This is where it belongs from now on.
                    st.away = None;
                }
                data.relocate(&self.window, to);
                data.carry(&self.window, event.location);
            }
            Action::Resize(edge) => {
                let edges = edge as u32;
                let mut size = self.initial.size;
                if edges & ResizeEdge::Right as u32 != 0 {
                    size.w += delta.x;
                } else if edges & ResizeEdge::Left as u32 != 0 {
                    size.w -= delta.x;
                }
                if edges & ResizeEdge::Bottom as u32 != 0 {
                    size.h += delta.y;
                } else if edges & ResizeEdge::Top as u32 != 0 {
                    // The title bar must not leave the top of the screen.
                    let top = data.usable_area(data.screen_at(self.start.location)).loc.y;
                    size.h = (size.h - delta.y).min(self.initial.loc.y + self.initial.size.h - top);
                }
                request_size(&self.window, clamp_size(&self.window, size));
            }
        }
        data.needs_redraw = true;
    }

    fn relative_motion(&mut self, data: &mut Larkspur, handle: &mut Handle<'_>, focus: Focus, event: &RelativeMotionEvent) {
        handle.relative_motion(data, focus, event);
    }

    fn button(&mut self, data: &mut Larkspur, handle: &mut Handle<'_>, event: &ButtonEvent) {
        handle.button(data, event);
        if handle.current_pressed().is_empty() {
            handle.unset_grab(self, data, event.serial, event.time, true);
        }
    }

    fn axis(&mut self, data: &mut Larkspur, handle: &mut Handle<'_>, details: AxisFrame) {
        handle.axis(data, details)
    }

    fn frame(&mut self, data: &mut Larkspur, handle: &mut Handle<'_>) {
        handle.frame(data)
    }

    forward! {
        gesture_swipe_begin: GestureSwipeBeginEvent,
        gesture_swipe_update: GestureSwipeUpdateEvent,
        gesture_swipe_end: GestureSwipeEndEvent,
        gesture_pinch_begin: GesturePinchBeginEvent,
        gesture_pinch_update: GesturePinchUpdateEvent,
        gesture_pinch_end: GesturePinchEndEvent,
        gesture_hold_begin: GestureHoldBeginEvent,
        gesture_hold_end: GestureHoldEndEvent,
    }

    fn start_data(&self) -> &GrabStartData<Larkspur> {
        &self.start
    }

    fn unset(&mut self, data: &mut Larkspur) {
        data.grab_cursor = None;
        data.carried = None;
        data.pointer_stale = true;
        if let Action::Resize(_) = &self.action {
            let toplevel = self.window.surface();
            state(&self.window).resizing = false;
            toplevel.with_pending_state(|state| {
                state.states.unset(xdg_toplevel::State::Resizing);
            });
            toplevel.send_pending_configure();
            negotiate(&self.window);
        }
    }
}
