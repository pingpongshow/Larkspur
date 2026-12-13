//! What three and four fingers do on a trackpad. The desktops and the overview
//! follow them, and go on at the same speed when they let go.

use smithay::{
    backend::input::{
        GestureBeginEvent, GestureEndEvent, GesturePinchUpdateEvent as _, GestureSwipeUpdateEvent as _, InputBackend, InputEvent,
    },
    utils::{Logical, Point},
};

use crate::{
    settings::calm,
    overview::{Kind, Pace},
    spring::Spring,
    state::Larkspur,
};

/// How far fingers go for the next desktop, and for the overview. libinput
/// measures as if a trackpad were a mouse, whatever its size.
const WIDTH: f64 = 400.0;
const HEIGHT: f64 = 300.0;
/// Before that nobody knows which way they go.
const SLACK: f64 = 10.0;
/// Where something would be after this many seconds decides where it ends.
const AHEAD: f64 = 0.18;
/// How far four fingers spread to clear the screen.
const SPREAD: f64 = 0.7;

/// A movement of three or more fingers, or a pinch of four.
pub struct Gesture {
    moved: Point<f64, Logical>,
    what: Option<What>,
    pace: Pace,
}

enum What {
    /// The row of desktops of a screen, and where it was.
    Row { screen: usize, from: f64 },
    /// The overview, where it was, and which way opens it: 1 is up.
    Overview { from: f64, up: f64 },
    /// There is nothing to do that way.
    Nothing,
}

/// Past its end the row gives way less and less.
fn soft(place: f64, last: f64) -> f64 {
    let give = |over: f64| 0.22 * (1.0 - (-over * 2.2).exp());
    if place < 0.0 { -give(-place) } else if place > last { last + give(place - last) } else { place }
}

/// Where the row comes to rest: at most one further than it was.
fn landing(from: f64, place: f64, speed: f64, last: usize) -> usize {
    let wanted = (place + speed * AHEAD).round();
    let from = from.round();
    wanted.clamp(from - 1.0, from + 1.0).clamp(0.0, last as f64) as usize
}

impl Larkspur {
    /// Takes the gestures that belong to the system. Returns whether this was one.
    pub fn system_gesture<I: InputBackend>(&mut self, event: &InputEvent<I>) -> bool {
        match event {
            InputEvent::GestureSwipeBegin { event } if event.fingers() >= 3 => self.begin_gesture(),
            InputEvent::GesturePinchBegin { event } if event.fingers() >= 4 => {
                self.begin_gesture();
                let is_clear = self.overview.kind == Some(Kind::Desktop) && self.overview.is_open;
                if is_clear || !self.overview.is_active() {
                    self.begin_overview(Kind::Desktop);
                    let from = if is_clear { 1.0 } else { 0.0 };
                    self.hold_overview(from);
                    self.set_gesture(What::Overview { from, up: 1.0 });
                } else {
                    self.set_gesture(What::Nothing);
                }
            }
            _ if self.gesture.is_none() => return false,
            InputEvent::GestureSwipeUpdate { event } => self.swipe_by(event.delta()),
            InputEvent::GesturePinchUpdate { event } => {
                if let Some(Gesture { what: Some(What::Overview { from, .. }), .. }) = &self.gesture {
                    let progress = from + (event.scale() - 1.0) / SPREAD;
                    self.drag_overview(progress);
                }
            }
            InputEvent::GestureSwipeEnd { event } => self.end_gesture(event.cancelled()),
            InputEvent::GesturePinchEnd { event } => self.end_gesture(event.cancelled()),
            _ => return false,
        }
        true
    }

    fn begin_gesture(&mut self) {
        if self.gesture.is_some() {
            self.end_gesture(true);
        }
        self.gesture = Some(Gesture { moved: Point::default(), what: None, pace: Pace::default() });
    }

    fn set_gesture(&mut self, what: What) {
        if let Some(gesture) = &mut self.gesture {
            gesture.what = Some(what);
        }
    }

    fn swipe_by(&mut self, delta: Point<f64, Logical>) {
        let Some(gesture) = &mut self.gesture else { return };
        gesture.moved += delta;
        let moved = gesture.moved;
        if gesture.what.is_none() {
            if moved.x.abs().max(moved.y.abs()) < SLACK {
                return;
            }
            // From here on it counts, so that nothing jumps.
            gesture.moved = Point::default();
            let what = if moved.x.abs() > moved.y.abs() { self.grasp_row() } else { self.grasp_overview(moved.y < 0.0) };
            return self.set_gesture(what);
        }
        match &gesture.what {
            Some(What::Row { screen, from }) => {
                let (screen, from) = (*screen, *from);
                let Some(s) = self.screens.get_mut(screen) else { return };
                let place = soft(from - moved.x / WIDTH, (s.desks.row.len() - 1) as f64);
                // With less motion it goes at once, when the fingers have let go.
                if !calm() {
                    s.desks.place = Spring::at(place);
                }
                gesture.pace.add(place);
                self.needs_redraw = true;
                self.pointer_stale = true;
            }
            Some(What::Overview { from, up }) => {
                let progress = from - moved.y * up / HEIGHT;
                self.drag_overview(progress);
            }
            _ => {}
        }
    }

    fn drag_overview(&mut self, progress: f64) {
        let progress = progress.clamp(0.0, 1.0);
        if let Some(gesture) = &mut self.gesture {
            gesture.pace.add(progress);
        }
        self.hold_overview(progress);
    }

    fn grasp_row(&mut self) -> What {
        if self.overview.is_active() && self.overview.kind != Some(Kind::Windows) {
            return What::Nothing;
        }
        let screen = self.pointer_screen();
        self.close_menu();
        let desks = &mut self.screens[screen].desks;
        desks.held = true;
        desks.under = None;
        What::Row { screen, from: desks.place.value }
    }

    /// Up shows all windows, and down those of the app in use. The other way
    /// closes what is open.
    fn grasp_overview(&mut self, is_up: bool) -> What {
        let kind = self.overview.kind.clone().filter(|_| self.overview.is_open);
        let from = self.overview.progress();
        let up = match (&kind, is_up) {
            (Some(Kind::Windows), false) => 1.0,
            (Some(Kind::App(_)), true) | (Some(Kind::Desktop), true) => -1.0,
            (Some(_), _) => return What::Nothing,
            (None, true) => {
                self.begin_overview(Kind::Windows);
                1.0
            }
            (None, false) => {
                let Some(kind) = self.app_overview() else { return What::Nothing };
                self.begin_overview(kind);
                -1.0
            }
        };
        self.hold_overview(from);
        What::Overview { from, up }
    }

    fn end_gesture(&mut self, cancelled: bool) {
        let Some(gesture) = self.gesture.take() else { return };
        let speed = if cancelled { 0.0 } else { gesture.pace.speed() };
        match gesture.what {
            Some(What::Row { screen, from }) => {
                let Some(s) = self.screens.get_mut(screen) else { return };
                let desks = &mut s.desks;
                desks.held = false;
                let place = if calm() { from - gesture.moved.x / WIDTH } else { desks.place.value };
                let to = if cancelled { from.round().max(0.0) as usize } else { landing(from, place, speed, desks.row.len() - 1) };
                if !calm() {
                    desks.place.push(speed);
                }
                let to = to.min(desks.row.len() - 1);
                self.needs_redraw = true;
                self.go_to_desk(screen, to);
            }
            Some(What::Overview { from, .. }) => {
                let place = self.overview.progress();
                let open = if cancelled { from > 0.5 } else { place + speed * AHEAD > 0.5 };
                self.aim_overview(open, speed);
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_row_gives_way_past_its_end() {
        assert_eq!(soft(0.4, 2.0), 0.4);
        assert!(soft(-0.5, 2.0) > -0.2 && soft(-0.5, 2.0) < -0.05);
        assert!(soft(5.0, 2.0) < 2.25);
        assert!(soft(-1.0, 2.0) < soft(-0.5, 2.0));
    }

    #[test]
    fn a_flick_is_enough_but_never_goes_further_than_the_next() {
        assert_eq!(landing(1.0, 1.2, 0.0, 3), 1);
        assert_eq!(landing(1.0, 1.2, 3.0, 3), 2);
        assert_eq!(landing(1.0, 1.6, 0.0, 3), 2);
        assert_eq!(landing(1.0, 1.9, 20.0, 3), 2);
        assert_eq!(landing(1.0, 0.8, -3.0, 3), 0);
        assert_eq!(landing(0.0, -0.2, -9.0, 3), 0);
        assert_eq!(landing(1.0, 1.6, -4.0, 3), 1);
    }
}
