//! How the user wants the screens: which mode, how large everything is, how
//! they lie on the desk and which one is the main one.
//!
//! The choices are kept in `displays.json` for each monitor. The Settings app
//! sees and changes them through the protocol `larkspur_displays_v1`.

use std::{collections::HashMap, time::{Duration, Instant}};

use calloop::{timer::{TimeoutAction, Timer}, RegistrationToken};
use serde::{Deserialize, Serialize};
use smithay::{
    output::{Mode, Scale},
    reexports::wayland_server::{backend::ClientId, Client, DataInit, Dispatch, DisplayHandle, GlobalDispatch, New, Resource},
    utils::{Logical, Point, Rectangle, Size, Transform},
};

use crate::{
    protocols::displays::larkspur_displays_v1::{self, LarkspurDisplaysV1},
    screens::Target,
    shortcuts::{read_settings, write_settings},
    state::{ClientState, Larkspur, Role},
};

/// How long the user has to say that a new mode works.
const TRIAL: Duration = Duration::from_secs(15);

#[derive(Serialize, Deserialize, Default, Clone, PartialEq, Debug)]
#[serde(default)]
pub struct Choice {
    /// Width, height and the refresh rate in thousandths of a hertz.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mode: Option<[u32; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub scale: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub position: Option<[i32; 2]>,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub main: bool,
    /// Clockwise, in degrees: 0, 90, 180 or 270.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rotation: Option<u32>,
    /// The identity of the screen that this one shows the same as.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mirror: Option<String>,
}

impl Choice {
    /// Wayland counts the other way round: a picture turned clockwise is a screen turned against it.
    pub fn transform(&self) -> Transform {
        match self.rotation {
            Some(90) => Transform::_270,
            Some(180) => Transform::_180,
            Some(270) => Transform::_90,
            _ => Transform::Normal,
        }
    }
}

/// Clockwise, as the user knows it.
pub fn degrees(transform: Transform) -> u32 {
    match transform {
        Transform::_270 => 90,
        Transform::_180 => 180,
        Transform::_90 => 270,
        _ => 0,
    }
}

type Choices = HashMap<String, Choice>;

#[derive(Default)]
pub struct Displays {
    choices: Choices,
    trial: Option<Trial>,
    listeners: Vec<LarkspurDisplaysV1>,
    /// What they were told last, and whether the night light was on.
    told: (Vec<Description>, bool),
}

struct Trial {
    before: Choices,
    ends: Instant,
    owner: LarkspurDisplaysV1,
    timer: RegistrationToken,
}

#[derive(Clone, PartialEq)]
struct Description {
    identity: String,
    name: String,
    title: String,
    is_internal: bool,
    /// Each with whether it is the preferred one and the one in use.
    modes: Vec<(Mode, bool, bool)>,
    scale: f64,
    natural: f64,
    area: Rectangle<i32, Logical>,
    rotation: u32,
    mirrors: String,
    warms: bool,
}

impl Displays {
    /// Before the first screen is switched on.
    pub fn load(&mut self) {
        self.choices = read_settings("displays").unwrap_or_default();
    }

    pub fn choice(&self, identity: &str) -> Choice {
        self.choices.get(identity).cloned().unwrap_or_default()
    }
}

/// Whole quarters, so that cursor images have whole pixels.
pub fn fit_scale(scale: f64) -> f64 {
    (scale.clamp(1.0, 4.0) * 4.0).round() / 4.0
}

/// Gives every screen its place. The first one is at the origin, and the others
/// go where they are wanted or else to the right, but always so that they touch
/// another and cover none: the mouse has to get everywhere.
pub fn arrangement(screens: &[(Size<i32, Logical>, Option<Point<i32, Logical>>)]) -> Vec<Point<i32, Logical>> {
    /// Two screens share at least this much of an edge.
    const SHARED: i32 = 64;
    let origin = screens.first().and_then(|(_, at)| *at).unwrap_or_default();
    let mut placed: Vec<Rectangle<i32, Logical>> = Vec::new();
    for (size, wanted) in screens {
        let right = placed.iter().map(|r| r.loc.x + r.size.w).max().unwrap_or(0);
        let wanted = wanted.map_or(Point::from((right, 0)), |at| at - origin);
        let free = |at: &Point<i32, Logical>| !placed.iter().any(|r| r.overlaps(Rectangle::new(*at, *size)));
        let at = if placed.is_empty() {
            Point::default()
        } else {
            let sides = placed.iter().flat_map(|r| {
                let along = |want: i32, from: i32, length: i32, own: i32| {
                    let shared = SHARED.min(length).min(own);
                    want.clamp(from - own + shared, from + length - shared)
                };
                let (x, y) = (along(wanted.x, r.loc.x, r.size.w, size.w), along(wanted.y, r.loc.y, r.size.h, size.h));
                [(r.loc.x + r.size.w, y), (r.loc.x - size.w, y), (x, r.loc.y + r.size.h), (x, r.loc.y - size.h)].map(Point::from)
            });
            let distance = |at: &Point<i32, Logical>| {
                let off = (*at - wanted).to_f64();
                (off.x.hypot(off.y) * 16.0) as i64
            };
            sides.filter(free).min_by_key(distance).unwrap_or((right, 0).into())
        };
        placed.push(Rectangle::new(at, *size));
    }
    placed.into_iter().map(|r| r.loc).collect()
}

impl Larkspur {
    /// The file may have changed.
    pub fn reload_displays(&mut self) {
        if self.displays.trial.is_some() {
            return;
        }
        let choices: Choices = read_settings("displays").unwrap_or_default();
        if choices != self.displays.choices {
            self.displays.choices = choices;
            self.apply_displays();
        }
    }

    /// Uses the screens as they are wanted now.
    fn apply_displays(&mut self) {
        let wanted: Vec<_> = self.screens.iter().map(|s| self.displays.choice(&s.identity)).collect();
        let places = self.remember_places();
        let sizes: HashMap<u32, _> = (0..self.screens.len()).map(|i| (self.screens[i].id, self.area(i).size)).collect();
        for (screen, choice) in self.screens.iter_mut().zip(wanted) {
            let now = screen.output.current_mode();
            let mode = screen.mode_for(&choice).filter(|mode| Some(Mode::from(*mode)) != now);
            if let (Some(mode), Target::Display { surface, .. }) = (mode, &mut screen.target) {
                match surface.use_mode(mode) {
                    Ok(()) => {
                        surface.reset_buffers();
                        let old = now.filter(|old| *old != Mode::from(mode));
                        screen.output.change_current_state(Some(Mode::from(mode)), None, None, None);
                        if let Some(old) = old.filter(|old| *old != Mode::from(screen.natural.0.unwrap_or(mode))) {
                            screen.output.delete_mode(old);
                        }
                        tracing::info!("screen {} now has {:?} at {} Hz", screen.name, mode.size(), mode.vrefresh());
                    }
                    Err(err) => tracing::warn!("screen {} cannot show {:?}: {err}", screen.name, mode.size()),
                }
            }
            let scale = choice.scale.map_or(screen.natural.1, fit_scale);
            if scale != screen.scale() {
                screen.output.change_current_state(None, None, Some(Scale::Fractional(scale)), None);
            }
            if choice.transform() != screen.output.current_transform() {
                screen.output.change_current_state(None, Some(choice.transform()), None, None);
                screen.reset_buffers();
                tracing::info!("screen {} is turned {}°", screen.name, degrees(choice.transform()));
            }
            screen.needs_redraw = true;
        }
        self.arrange();
        self.restore_places(places);
        for window in self.all_windows().cloned().collect::<Vec<_>>() {
            let i = self.screen_of(&window);
            if sizes.get(&self.screens[i].id).is_some_and(|size| *size != self.area(i).size) {
                let usable = self.usable_area(i).loc;
                self.settle(&window, i, |r| Rectangle::new(r.loc - usable, r.size), true);
            }
        }
        self.needs_redraw = true;
    }

    fn set_displays(&mut self, owner: &LarkspurDisplaysV1, new: Choices, is_trial: bool) {
        let mut choices = self.displays.choices.clone();
        for (identity, mut choice) in new {
            choice.rotation = choice.rotation.filter(|r| [90, 180, 270].contains(r));
            choice.mirror = choice.mirror.filter(|m| *m != identity && !m.is_empty());
            if choice == Choice::default() {
                choices.remove(&identity);
            } else {
                choices.insert(identity, choice);
            }
        }
        if choices == self.displays.choices {
            return;
        }
        if !is_trial {
            self.end_trial(true);
            self.displays.choices = choices;
            write_settings("displays", &self.displays.choices);
            return self.apply_displays();
        }
        // A second change during a trial still goes back to what was there first.
        let before = match self.displays.trial.take() {
            Some(old) => {
                self.loop_handle.remove(old.timer);
                old.before
            }
            None => self.displays.choices.clone(),
        };
        let timer = self.loop_handle.insert_source(Timer::from_duration(Duration::from_secs(1)), |_, _, state| {
            let Some(trial) = &state.displays.trial else { return TimeoutAction::Drop };
            let left = trial.ends.saturating_duration_since(Instant::now()).as_secs_f64().round() as u32;
            trial.owner.trial(left);
            if left > 0 {
                return TimeoutAction::ToDuration(Duration::from_secs(1));
            }
            state.end_trial(false);
            TimeoutAction::Drop
        });
        let Ok(timer) = timer else { return };
        self.displays.choices = choices;
        self.displays.trial = Some(Trial { before, ends: Instant::now() + TRIAL, owner: owner.clone(), timer });
        self.apply_displays();
        owner.trial(TRIAL.as_secs() as u32);
    }

    fn end_trial(&mut self, keep: bool) {
        let Some(trial) = self.displays.trial.take() else { return };
        self.loop_handle.remove(trial.timer);
        if keep {
            write_settings("displays", &self.displays.choices);
        } else {
            self.displays.choices = trial.before;
            self.apply_displays();
        }
        trial.owner.trial(0);
    }

    /// Tells the Settings app what has changed.
    pub fn tell_displays(&mut self) {
        if self.displays.listeners.is_empty() {
            return;
        }
        let all = ((0..self.screens.len()).map(|i| self.describe(i)).collect(), self.night_light.is_on());
        if all != self.displays.told {
            self.displays.told = all;
            self.displays.listeners.iter().for_each(|listener| tell(listener, &self.displays.told.0, self.displays.told.1));
        }
    }

    fn describe(&self, i: usize) -> Description {
        let screen = &self.screens[i];
        let now = screen.output.current_mode();
        let natural = screen.natural.0.map(Mode::from).or(now);
        let mut modes: Vec<(Mode, bool, bool)> = Vec::new();
        for mode in screen.modes.iter().map(|m| Mode::from(*m)).chain(now) {
            if !modes.iter().any(|(m, ..)| *m == mode) {
                modes.push((mode, Some(mode) == natural, Some(mode) == now));
            }
        }
        let model = screen.output.physical_properties().model;
        Description {
            identity: screen.identity.clone(),
            name: screen.name.clone(),
            title: if model == "Unknown" { String::new() } else { model },
            is_internal: screen.is_internal,
            modes,
            scale: screen.scale(),
            natural: screen.natural.1,
            area: self.area(i),
            rotation: degrees(screen.output.current_transform()),
            mirrors: self.mirror_source(i).map(|s| self.screens[s].identity.clone()).unwrap_or_default(),
            warms: screen.warms,
        }
    }
}

fn tell(listener: &LarkspurDisplaysV1, all: &[Description], night: bool) {
    for (i, d) in all.iter().enumerate() {
        listener.display(d.identity.clone(), d.name.clone(), d.title.clone(), d.is_internal as u32);
        for (mode, is_preferred, is_current) in &d.modes {
            listener.mode(mode.size.w as u32, mode.size.h as u32, mode.refresh as u32, *is_preferred as u32, *is_current as u32);
        }
        listener.scale(d.scale, d.natural);
        listener.place(d.area.loc.x, d.area.loc.y, d.area.size.w, d.area.size.h, (i == 0) as u32);
        if listener.version() >= 2 {
            listener.options(d.rotation, d.mirrors.clone(), d.warms as u32);
        }
    }
    if listener.version() >= 2 {
        listener.night_light(night as u32);
    }
    listener.done();
}

impl GlobalDispatch<LarkspurDisplaysV1, ()> for Larkspur {
    fn bind(state: &mut Self, _: &DisplayHandle, _: &Client, new: New<LarkspurDisplaysV1>, _: &(), init: &mut DataInit<'_, Self>) {
        let listener = init.init(new, ());
        state.displays.told = ((0..state.screens.len()).map(|i| state.describe(i)).collect(), state.night_light.is_on());
        tell(&listener, &state.displays.told.0, state.displays.told.1);
        state.displays.listeners.push(listener);
    }

    fn can_view(client: Client, _: &()) -> bool {
        client.get_data::<ClientState>().is_some_and(|c| c.role.is_app() && c.container.is_none() || c.role == Role::Shell)
    }
}

impl Dispatch<LarkspurDisplaysV1, ()> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, object: &LarkspurDisplaysV1, request: larkspur_displays_v1::Request, _: &(),
        _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_displays_v1::Request;
        match request {
            Request::Set { choices, trial } => match serde_json::from_str(&choices) {
                Ok(choices) => state.set_displays(object, choices, trial != 0),
                Err(err) => tracing::warn!("choices for screens that make no sense: {err}"),
            },
            Request::Keep => state.end_trial(true),
            Request::Revert => state.end_trial(false),
            _ => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurDisplaysV1, _: &()) {
        state.displays.listeners.retain(|listener| listener != object);
        if state.displays.trial.as_ref().is_some_and(|trial| trial.owner.id() == object.id()) {
            state.end_trial(false);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn places(screens: &[((i32, i32), Option<(i32, i32)>)]) -> Vec<(i32, i32)> {
        let screens: Vec<_> = screens.iter().map(|(size, at)| (Size::from(*size), at.map(Point::from))).collect();
        arrangement(&screens).into_iter().map(|at| (at.x, at.y)).collect()
    }

    #[test]
    fn screens_lie_where_they_are_wanted() {
        let (small, large) = ((1280, 800), (2560, 1440));
        assert_eq!(places(&[(small, None), (large, None), (small, None)]), [(0, 0), (1280, 0), (3840, 0)]);
        assert_eq!(places(&[(small, Some((0, 0))), (large, Some((-600, -1440)))]), [(0, 0), (-600, -1440)]);
        // The main one is the origin, whatever the numbers were before.
        assert_eq!(places(&[(large, Some((1280, 0))), (small, Some((0, 100)))]), [(0, 0), (-1280, 100)]);
    }

    #[test]
    fn screens_always_touch_and_never_overlap() {
        let size = (1000, 800);
        assert_eq!(places(&[(size, None), (size, Some((1200, 30)))]), [(0, 0), (1000, 30)]);
        assert_eq!(places(&[(size, None), (size, Some((900, 10)))]), [(0, 0), (1000, 10)]);
        assert_eq!(places(&[(size, None), (size, Some((0, 0)))])[1].0.abs(), 0);
        // Corner to corner the mouse could not cross.
        let at = places(&[(size, None), (size, Some((1000, 800)))])[1];
        assert!(at == (1000, 736) || at == (936, 800), "{at:?}");
        let three = places(&[(size, None), (size, Some((1000, 0))), (size, Some((1000, 5)))]);
        assert!(three[2] != three[1], "{three:?}");
    }

    #[test]
    fn scales_come_in_quarters() {
        assert_eq!([0.2, 1.3, 1.9, 9.0, 1.5].map(fit_scale), [1.0, 1.25, 2.0, 4.0, 1.5]);
    }
}
