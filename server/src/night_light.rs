//! Warmer colours in the evening, as the user wants them: the curves of each
//! display are bent towards red, which costs nothing while drawing and leaves
//! screenshots and recordings as they are.
//!
//! The choices are kept in `night-light.json`, which the Settings app writes.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use calloop::{timer::{TimeoutAction, Timer}, RegistrationToken};
use serde::{Deserialize, Serialize};
use smithay::reexports::drm::control::Device as _;

use crate::{
    screens::Target,
    settings::{home_of_clock, is_night},
    shortcuts::{read_settings, write_settings},
    state::Larkspur,
};

/// How long the colours take to change, so that nobody is startled.
const FADE: Duration = Duration::from_secs(2);
const STEP: Duration = Duration::from_millis(40);

#[derive(Serialize, Deserialize, Clone, PartialEq, Debug)]
#[serde(default, rename_all = "camelCase")]
pub struct Choice {
    /// "off", "sun" from sunset to sunrise, or "custom" from `from` to `to`.
    pub schedule: String,
    /// Minutes after midnight, in local time.
    pub from: u32,
    pub to: u32,
    /// 0 is a little warmer, 1 the warmest.
    pub warmth: f64,
    /// Turned on or off by hand, at `since` in seconds since 1970, until the
    /// schedule turns it the other way or else until the next morning.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub manual: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub since: Option<f64>,
}

impl Default for Choice {
    fn default() -> Self {
        Self { schedule: "off".into(), from: 22 * 60, to: 7 * 60, warmth: 0.5, manual: None, since: None }
    }
}

impl Choice {
    fn scheduled(&self, now: f64) -> bool {
        match self.schedule.as_str() {
            "sun" => is_night(now, home_of_clock()),
            "custom" => {
                let minute = local_minute(now);
                if self.from <= self.to { (self.from..self.to).contains(&minute) } else { minute >= self.from || minute < self.to }
            }
            _ => false,
        }
    }

    /// What was set by hand, while it holds.
    fn by_hand(&self, now: f64) -> Option<bool> {
        let (on, since) = (self.manual?, self.since?);
        let lasts = if self.schedule == "off" {
            // Until seven in the morning.
            let minute = local_minute(since) as f64;
            let left = (7.0 * 60.0 - minute).rem_euclid(24.0 * 60.0);
            now < since + if left == 0.0 { 24.0 * 3600.0 } else { left * 60.0 }
        } else {
            // Until the schedule changes, looking a minute at a time, and a day at most.
            let was = self.scheduled(since);
            now >= since && now < since + 86_400.0 && (0..=((now - since) / 60.0) as u32).all(|m| self.scheduled(since + f64::from(m) * 60.0) == was)
        };
        lasts.then_some(on)
    }

    pub fn is_on(&self, now: f64) -> bool {
        self.by_hand(now).unwrap_or_else(|| self.scheduled(now))
    }

    pub fn kelvin(&self) -> f64 {
        5500.0 - self.warmth.clamp(0.0, 1.0) * (5500.0 - 2700.0)
    }
}

/// Minutes after midnight where the computer is.
fn local_minute(at: f64) -> u32 {
    let time = at as libc::time_t;
    let mut parts: libc::tm = unsafe { std::mem::zeroed() };
    extern "C" {
        fn tzset();
    }
    unsafe {
        tzset();
        libc::localtime_r(&time, &mut parts);
    }
    (parts.tm_hour * 60 + parts.tm_min) as u32
}

/// The colour of light of a temperature, for white at 6500 K, from 0 to 1.
pub fn white(kelvin: f64) -> [f64; 3] {
    // After the blackbody curve, as Tanner Helland fitted it, and made relative to daylight.
    fn raw(kelvin: f64) -> [f64; 3] {
        let t = kelvin.clamp(1000.0, 40_000.0) / 100.0;
        let red = if t <= 66.0 { 255.0 } else { 329.698_727_446 * (t - 60.0).powf(-0.133_204_759_2) };
        let green = if t <= 66.0 { 99.470_802_586_1 * t.ln() - 161.119_568_166_1 } else { 288.122_169_528_3 * (t - 60.0).powf(-0.075_514_849_2) };
        let blue = if t >= 66.0 { 255.0 } else if t <= 19.0 { 0.0 } else { 138.517_731_223_1 * (t - 10.0).ln() - 305.044_792_730_7 };
        [red, green, blue].map(|c| c.clamp(0.0, 255.0) / 255.0)
    }
    let (now, day) = (raw(kelvin), raw(6500.0));
    [0, 1, 2].map(|i| (now[i] / day[i]).min(1.0))
}

/// The curves of a display with that many steps, for white of this colour.
pub fn curves(length: usize, white: [f64; 3]) -> [Vec<u16>; 3] {
    white.map(|part| (0..length).map(|i| (i as f64 / (length - 1).max(1) as f64 * part * 65535.0).round() as u16).collect())
}

#[derive(Default)]
pub struct NightLight {
    pub choice: Choice,
    /// From 0, as by day, to 1, as warm as chosen.
    pub strength: f64,
    goal: f64,
    fade: Option<RegistrationToken>,
    /// The curves last given to each display, so that nothing is sent twice.
    told: Vec<(u32, [u16; 3])>,
}

impl NightLight {
    /// On now, or getting there.
    pub fn is_on(&self) -> bool {
        self.goal > 0.0
    }
}

impl Larkspur {
    /// The file may have changed, or the time.
    pub fn update_night_light(&mut self) {
        self.night_light.choice = read_settings("night-light").unwrap_or_default();
        let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |t| t.as_secs_f64());
        let choice = &self.night_light.choice;
        // What was set by hand is over: the app sees so too.
        if choice.manual.is_some() && choice.by_hand(now).is_none() {
            let mut kept = choice.clone();
            (kept.manual, kept.since) = (None, None);
            write_settings("night-light", &kept);
            self.night_light.choice = kept;
        }
        let goal = if self.night_light.choice.is_on(now) { 1.0 } else { 0.0 };
        if goal == self.night_light.goal && self.night_light.fade.is_none() {
            return self.apply_night_light();
        }
        self.night_light.goal = goal;
        self.tell_displays();
        if self.night_light.fade.is_some() {
            return;
        }
        let fade = self.loop_handle.insert_source(Timer::immediate(), |_, _, state| {
            let light = &mut state.night_light;
            let step = STEP.as_secs_f64() / FADE.as_secs_f64();
            light.strength = if light.goal > light.strength { (light.strength + step).min(light.goal) } else { (light.strength - step).max(light.goal) };
            let is_done = light.strength == light.goal;
            state.apply_night_light();
            if is_done {
                state.night_light.fade = None;
                return TimeoutAction::Drop;
            }
            TimeoutAction::ToDuration(STEP)
        });
        self.night_light.fade = fade.ok();
    }

    /// Gives every display its curves, as warm as it is now.
    pub fn apply_night_light(&mut self) {
        let light = &self.night_light;
        let full = white(light.choice.kelvin());
        let now = [0, 1, 2].map(|i| 1.0 - (1.0 - full[i]) * light.strength);
        let key = now.map(|c| (c * 65535.0).round() as u16);
        let mut told = Vec::new();
        for screen in self.screens.iter().filter(|s| s.warms) {
            let Target::Display { surface, crtc, .. } = &screen.target else { continue };
            if light.told.contains(&(screen.id, key)) {
                told.push((screen.id, key));
                continue;
            }
            let device = surface.surface();
            let Ok(length) = device.get_crtc(*crtc).map(|info| info.gamma_length() as usize) else { continue };
            let [red, green, blue] = curves(length, now);
            match device.set_gamma(*crtc, &red, &green, &blue) {
                Ok(()) => told.push((screen.id, key)),
                Err(err) => tracing::warn!("cannot change the colours of {}: {err}", screen.name),
            }
        }
        if !told.is_empty() && told != self.night_light.told && (self.night_light.strength == 0.0 || self.night_light.strength == 1.0) {
            tracing::info!("night light at {:.0} K, {:.0}%", self.night_light.choice.kelvin(), self.night_light.strength * 100.0);
        }
        self.night_light.told = told;
    }

    /// After another program had the displays, which may have changed their curves.
    pub fn forget_night_light(&mut self) {
        self.night_light.told.clear();
        self.apply_night_light();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn daylight_is_white_and_evening_is_warm() {
        assert_eq!(white(6500.0), [1.0, 1.0, 1.0]);
        let [r, g, b] = white(3400.0);
        assert!(r == 1.0 && g < 0.85 && g > 0.7 && b < 0.65 && b > 0.4, "{r} {g} {b}");
        let warmer = white(2700.0);
        assert!(warmer[1] < g && warmer[2] < b);
    }

    #[test]
    fn curves_go_from_black_to_the_white() {
        let [red, _, blue] = curves(256, [1.0, 0.8, 0.5]);
        assert_eq!((red[0], red[255], blue[255]), (0, 65535, 32768));
        assert!(blue.windows(2).all(|w| w[0] <= w[1]));
    }

    #[test]
    fn a_custom_schedule_goes_past_midnight() {
        let choice = Choice { schedule: "custom".into(), from: 22 * 60, to: 7 * 60, ..Choice::default() };
        std::env::set_var("TZ", "UTC");
        let midnight = 1_767_225_600.0; // 2026-01-01 00:00 UTC
        assert!(choice.is_on(midnight + 3600.0) && !choice.is_on(midnight + 12.0 * 3600.0) && choice.is_on(midnight + 23.0 * 3600.0));
        // On by hand at noon lasts until it would come on anyway, and then goes with the schedule.
        let by_hand = Choice { manual: Some(true), since: Some(midnight + 12.0 * 3600.0), ..choice.clone() };
        assert!(by_hand.is_on(midnight + 15.0 * 3600.0) && by_hand.is_on(midnight + 23.0 * 3600.0) && !by_hand.is_on(midnight + 31.0 * 3600.0));
        // Off by hand at night lasts until morning.
        let off = Choice { manual: Some(false), since: Some(midnight + 3600.0), ..choice };
        assert!(!off.is_on(midnight + 2.0 * 3600.0) && off.is_on(midnight + 23.0 * 3600.0));
        // Without a schedule, on until seven.
        let plain = Choice { manual: Some(true), since: Some(midnight + 20.0 * 3600.0), ..Choice::default() };
        assert!(plain.is_on(midnight + 30.0 * 3600.0) && !plain.is_on(midnight + 31.5 * 3600.0));
    }
}
