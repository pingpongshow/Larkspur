//! Fingers on a touch screen. Apps that know touch get the fingers as they are,
//! and the toolkit makes of them what a trackpad and a mouse would do. Where the
//! window server answers itself, as on title bars, window edges and the overview,
//! or the app knows only the mouse, one finger is the mouse: a tap clicks, a
//! finger that moves drags, and one held still clicks with the other button.

use std::{collections::HashSet, time::Duration};

use smithay::{
    backend::input::{
        AbsolutePositionEvent, ButtonState, Event, InputBackend, KeyState, Switch, SwitchState, SwitchToggleEvent,
        TabletToolButtonEvent, TabletToolTipEvent, TabletToolTipState, TouchEvent, TouchSlot,
    },
    input::{
        pointer::{self, GrabStartData},
        touch::{DownEvent, MotionEvent, UpEvent},
    },
    reexports::{
        calloop::{
            timer::{TimeoutAction, Timer},
            RegistrationToken,
        },
        wayland_server::{backend::ObjectId, protocol::wl_surface::WlSurface, Resource},
    },
    utils::{Logical, Point, Serial, Size, SERIAL_COUNTER},
};

use crate::state::Larkspur;

/// As the kernel numbers them.
const BTN_LEFT: u32 = 0x110;
const BTN_RIGHT: u32 = 0x111;
const BTN_MIDDLE: u32 = 0x112;
/// The buttons on the side of a pen.
const BTN_STYLUS: u32 = 0x14b;
const BTN_STYLUS2: u32 = 0x14c;
/// Held this long without moving, a finger that is the mouse clicks with the other button.
const LONG_PRESS: Duration = Duration::from_millis(550);
/// How far a finger may wander and still count as held still, in points.
const SLOP: f64 = 10.0;

impl Touch {
    /// For tests: how many places to type are in use.
    pub fn typing_count(&self) -> usize {
        self.typing.len()
    }
}

#[derive(Default)]
pub struct Touch {
    /// The finger that is the mouse.
    mouse: Option<MouseFinger>,
    /// Fingers given to an app, and the surface the first one went to.
    apps: HashSet<TouchSlot>,
    first: Option<(WlSurface, Point<f64, Logical>)>,
    /// Something went down or up since the last frame.
    unsent: bool,
    long_press: Option<RegistrationToken>,
    /// From the last touch until the mouse moves, there is no pointer to show.
    pub hides_cursor: bool,
    /// The keyboard is folded away or taken off, as the computer says.
    pub is_tablet: bool,
    /// Places to type that apps have in use, and what they are about to change.
    typing: HashSet<ObjectId>,
    pub typing_pending: Vec<(ObjectId, bool)>,
}

struct MouseFinger {
    slot: TouchSlot,
    start: Point<f64, Logical>,
    /// The button is down: the finger moved, or a window is being moved for an app.
    pressed: bool,
    /// Held still: the other button was clicked, and the rest of the touch is left out.
    held: bool,
}

/// Where a first finger goes.
enum Target {
    App(WlSurface, Point<f64, Logical>),
    Mouse,
}

impl Larkspur {
    /// Touch screens stand for the built-in screen, or else the main one, turned as it is.
    fn touch_point<B: InputBackend>(&self, event: &impl AbsolutePositionEvent<B>) -> Point<f64, Logical> {
        let index = self.screens.iter().position(|s| s.is_internal).unwrap_or(0);
        let area = self.area(index).to_f64();
        let transform = self.screens.get(index).map(|s| s.output.current_transform()).unwrap_or_default();
        // The panel itself knows nothing of how the picture on it is turned.
        let native: Size<f64, Logical> = transform.transform_size(area.size);
        let on_panel = Point::from((event.x_transformed(1) * native.w, event.y_transformed(1) * native.h));
        // Smithay's transform turns the panel's points into the picture's: a screen turned 90°
        // clockwise shows the top left of the picture at the panel's top right.
        area.loc + transform.transform_point_in(on_panel, &native)
    }

    fn listens_to_touch(&self, surface: &WlSurface) -> bool {
        self.seat.get_touch().is_some_and(|touch| touch.listens(surface))
    }

    fn touch_target(&mut self, at: Point<f64, Logical>) -> Target {
        let pointer = self.seat.get_pointer().unwrap();
        // A menu is open, or something is being dragged: the mouse knows what to do.
        if pointer.is_grabbed() || self.dragging.is_some() {
            return Target::Mouse;
        }
        let app = |state: &Self, (surface, origin): (WlSurface, Point<f64, Logical>)| {
            if state.listens_to_touch(&surface) { Target::App(surface, origin) } else { Target::Mouse }
        };
        if let Some(under) = self.layer_under(at) {
            return app(self, under);
        }
        if self.lock.is_locked() || self.overview.is_active() || self.minimized_under(at).is_some() || self.edge_under(at).is_some() {
            return Target::Mouse;
        }
        match self.window_under(at) {
            Some((window, Some((surface, origin)))) => {
                if self.blocker(&window).is_some() || self.in_title_bar(&window, &surface, at) {
                    return Target::Mouse;
                }
                self.focus_window(Some(window));
                self.ask_if_alive(&surface);
                app(self, (surface, origin))
            }
            Some((_, None)) => Target::Mouse,
            None => match self.desktop_under(at) {
                Some(desktop) => {
                    self.press_desktop(at);
                    app(self, desktop)
                }
                None => Target::Mouse,
            },
        }
    }

    pub fn touch_down<B: InputBackend>(&mut self, event: B::TouchDownEvent) {
        let (slot, time, at) = (event.slot(), event.time_msec(), self.touch_point(&event));
        self.show_touch();
        // Only one finger is the mouse; the others are left out meanwhile.
        if self.touch.mouse.is_some() {
            return;
        }
        let touch = self.seat.get_touch().unwrap();
        // More fingers go where the first went, so that the app sees them together.
        let target = match self.touch.first.clone() {
            Some((surface, origin)) if surface.is_alive() => Target::App(surface, origin),
            _ if !self.touch.apps.is_empty() => return,
            _ => self.touch_target(at),
        };
        match target {
            Target::App(surface, origin) => {
                self.touch.first.get_or_insert((surface.clone(), origin));
                self.touch.apps.insert(slot);
                let serial = SERIAL_COUNTER.next_serial();
                touch.down(self, Some((surface, origin)), &DownEvent { slot, location: at, serial, time });
                self.touch.unsent = true;
            }
            Target::Mouse => {
                self.touch.mouse = Some(MouseFinger { slot, start: at, pressed: false, held: false });
                self.pointer_moved(at, time);
                self.wait_for_long_press();
            }
        }
    }

    pub fn touch_motion<B: InputBackend>(&mut self, event: B::TouchMotionEvent) {
        let (slot, time, at) = (event.slot(), event.time_msec(), self.touch_point(&event));
        if let Some(finger) = self.touch.mouse.as_mut().filter(|f| f.slot == slot) {
            if finger.held {
                return;
            }
            if !finger.pressed {
                if (at.x - finger.start.x).hypot(at.y - finger.start.y) < SLOP {
                    return;
                }
                finger.pressed = true;
                self.stop_waiting_for_long_press();
                self.press_button(BTN_LEFT, ButtonState::Pressed, time);
            }
            self.pointer_moved(at, time);
        } else if self.touch.apps.contains(&slot) {
            // What is below matters to a file that is dragged.
            let under = self.surface_under(at);
            self.seat.get_touch().unwrap().motion(self, under, &MotionEvent { slot, location: at, time });
            self.touch.unsent = true;
        }
    }

    pub fn touch_up<B: InputBackend>(&mut self, event: B::TouchUpEvent) {
        let (slot, time) = (event.slot(), event.time_msec());
        if self.touch.mouse.as_ref().is_some_and(|f| f.slot == slot) {
            let finger = self.touch.mouse.take().unwrap();
            self.stop_waiting_for_long_press();
            if finger.held {
                return;
            }
            if !finger.pressed {
                self.press_button(BTN_LEFT, ButtonState::Pressed, time);
            }
            self.press_button(BTN_LEFT, ButtonState::Released, time);
        } else if self.touch.apps.remove(&slot) {
            let serial = SERIAL_COUNTER.next_serial();
            self.seat.get_touch().unwrap().up(self, &UpEvent { slot, serial, time });
            self.touch.unsent = true;
            if self.touch.apps.is_empty() {
                self.touch.first = None;
            }
        }
    }

    pub fn touch_frame(&mut self) {
        if std::mem::take(&mut self.touch.unsent) {
            self.seat.get_touch().unwrap().frame(self);
        }
    }

    /// The touch screen gave up, as when the computer is folded.
    pub fn touch_cancel(&mut self) {
        if let Some(finger) = self.touch.mouse.take() {
            self.stop_waiting_for_long_press();
            if finger.pressed {
                let time = self.start_time.elapsed().as_millis() as u32;
                self.press_button(BTN_LEFT, ButtonState::Released, time);
            }
        }
        if !self.touch.apps.is_empty() {
            self.seat.get_touch().unwrap().cancel(self);
            self.touch.apps.clear();
            self.touch.first = None;
        }
        self.touch.unsent = false;
    }

    pub fn switch_toggled<B: InputBackend>(&mut self, event: B::SwitchToggleEvent) {
        if event.switch() == Some(Switch::TabletMode) {
            self.touch.is_tablet = event.state() == SwitchState::On;
            self.tell_tablet_mode();
        }
    }

    /// An app's place to type is in use, or no longer.
    pub fn typed_in(&mut self, id: ObjectId, on: bool) {
        let was = !self.touch.typing.is_empty();
        if on { self.touch.typing.insert(id); } else { self.touch.typing.remove(&id); }
        let is = !self.touch.typing.is_empty();
        if is != was || on {
            self.shell.typing(is, self.touch.hides_cursor);
        }
    }

    pub fn tell_tablet_mode(&self) {
        self.shell.tablet_mode(self.touch.is_tablet, self.devices.has_letters());
    }

    /// A key of the on-screen keyboard, as if typed on a real one.
    pub fn press_screen_key(&mut self, key: u32, pressed: bool) {
        // Kernel numbers are those of xkb, less 8.
        if key < 0x300 {
            let state = if pressed { KeyState::Pressed } else { KeyState::Released };
            let time = self.start_time.elapsed().as_millis() as u32;
            self.press_key((key + 8).into(), state, time);
        }
    }

    /// A finger touched the screen: the pointer has no place there.
    fn show_touch(&mut self) {
        if !self.touch.hides_cursor {
            self.touch.hides_cursor = true;
            self.needs_redraw = true;
            self.shell.touched(true);
        }
    }

    /// A pen over the screen is the pointer: it moves it while it hovers, its tip clicks and its
    /// button clicks with the other one. It is on the same screen as the fingers.
    pub fn pen_moved<B: InputBackend>(&mut self, event: &impl AbsolutePositionEvent<B>) {
        self.show_pointer();
        let at = self.touch_point(event);
        self.pointer_moved(at, event.time_msec());
    }

    pub fn pen_tip<B: InputBackend>(&mut self, event: &impl TabletToolTipEvent<B>) {
        self.pen_moved(event);
        let state = match event.tip_state() {
            TabletToolTipState::Down => ButtonState::Pressed,
            TabletToolTipState::Up => ButtonState::Released,
        };
        self.press_button(BTN_LEFT, state, event.time_msec());
    }

    pub fn pen_button<B: InputBackend>(&mut self, event: &impl TabletToolButtonEvent<B>) {
        let button = match event.button() {
            BTN_STYLUS => BTN_RIGHT,
            BTN_STYLUS2 => BTN_MIDDLE,
            _ => return,
        };
        self.press_button(button, event.button_state(), event.time_msec());
    }

    /// The mouse or trackpad is used again.
    pub fn show_pointer(&mut self) {
        if self.touch.hides_cursor {
            self.touch.hides_cursor = false;
            self.needs_redraw = true;
            self.shell.touched(false);
        }
    }

    fn wait_for_long_press(&mut self) {
        self.stop_waiting_for_long_press();
        let token = self.loop_handle.insert_source(Timer::from_duration(LONG_PRESS), |_, _, state| {
            state.touch.long_press = None;
            let Some(finger) = state.touch.mouse.as_mut().filter(|f| !f.pressed && !f.held) else { return TimeoutAction::Drop };
            finger.held = true;
            let time = state.start_time.elapsed().as_millis() as u32;
            state.press_button(BTN_RIGHT, ButtonState::Pressed, time);
            state.press_button(BTN_RIGHT, ButtonState::Released, time);
            TimeoutAction::Drop
        });
        self.touch.long_press = token.ok();
    }

    fn stop_waiting_for_long_press(&mut self) {
        if let Some(token) = self.touch.long_press.take() {
            self.loop_handle.remove(token);
        }
    }

    /// An app asks to move or resize its window as a finger drags: from now on that
    /// finger is the mouse, its button held down. Returns where the grab starts.
    pub fn touch_as_mouse(&mut self, surface: &WlSurface, serial: Serial) -> Option<GrabStartData<Self>> {
        let touch = self.seat.get_touch()?;
        if !touch.has_grab(serial) {
            return None;
        }
        let start = touch.grab_start_data()?;
        let (focus, _) = start.focus.as_ref()?;
        if !focus.id().same_client_as(&surface.id()) || !self.touch.apps.contains(&start.slot) {
            return None;
        }
        touch.cancel(self);
        self.touch.apps.clear();
        self.touch.first = None;
        self.touch.unsent = false;
        self.touch.mouse = Some(MouseFinger { slot: start.slot, start: start.location, pressed: true, held: false });
        let time = self.start_time.elapsed().as_millis() as u32;
        let pointer = self.seat.get_pointer().unwrap();
        let motion = pointer::MotionEvent { location: start.location, serial: SERIAL_COUNTER.next_serial(), time };
        pointer.motion(self, None, &motion);
        pointer.frame(self);
        Some(GrabStartData { focus: None, button: BTN_LEFT, location: start.location })
    }

    /// The surface at a point, whoever it belongs to.
    fn surface_under(&self, at: Point<f64, Logical>) -> Option<(WlSurface, Point<f64, Logical>)> {
        self.layer_under(at)
            .or_else(|| self.window_under(at).and_then(|(_, under)| under))
            .or_else(|| self.desktop_under(at))
    }
}
