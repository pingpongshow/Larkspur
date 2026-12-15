//! What the user chose for the whole desktop, and how it takes effect at once.
//!
//! The choices are files in `~/.config/larkspur`, which the Settings app
//! writes. Whatever changes there is read again, whoever changed it.

use std::{
    fs,
    os::fd::OwnedFd,
    path::PathBuf,
    sync::atomic::{AtomicBool, Ordering},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use calloop::{
    generic::Generic,
    timer::{TimeoutAction, Timer},
    Interest, LoopHandle, Mode, PostAction,
};
use rustix::fs::inotify;
use serde::Deserialize;

use crate::{
    protocols::app::larkspur_app_v1::{Accent, Appearance, LarkspurAppV1, Motion},
    shortcuts::{read_settings, settings_folder},
    state::Larkspur,
};

static DARK: AtomicBool = AtomicBool::new(false);
static CALM: AtomicBool = AtomicBool::new(false);

/// Whether everything is drawn for the dark.
pub fn dark() -> bool {
    DARK.load(Ordering::Relaxed)
}

/// The user wants as little motion as possible: things fade instead.
pub fn calm() -> bool {
    CALM.load(Ordering::Relaxed)
}

/// The file `appearance.json`. Where it says nothing, variables do, which is
/// how tests choose.
#[derive(Deserialize, Default, Clone, PartialEq, Debug)]
#[serde(default, rename_all = "camelCase")]
struct Choice {
    /// light, dark, or automatic for dark between sunset and sunrise.
    mode: Option<String>,
    /// One of `ACCENTS`.
    accent: Option<String>,
    reduce_motion: Option<bool>,
}

const ACCENTS: [(&str, Accent); 9] = [
    ("blue", Accent::Blue), ("teal", Accent::Teal), ("green", Accent::Green), ("yellow", Accent::Yellow),
    ("orange", Accent::Orange), ("red", Accent::Red), ("pink", Accent::Pink), ("purple", Accent::Purple),
    ("slate", Accent::Slate),
];

/// What apps are told.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Look {
    is_dark: bool,
    accent: Accent,
    is_calm: bool,
}

impl Default for Look {
    fn default() -> Self {
        Self { is_dark: false, accent: Accent::Blue, is_calm: false }
    }
}

impl Look {
    fn of(choice: &Choice, now: f64) -> Self {
        let says = |name: &str, value: &str| std::env::var(name).is_ok_and(|v| v == value);
        let is_dark = match choice.mode.as_deref() {
            Some("light") => false,
            Some("dark") => true,
            Some("automatic") => is_night(now, home_of_clock()),
            _ => says("LARKSPUR_APPEARANCE", "dark"),
        };
        let accent = ACCENTS.iter().find(|(name, _)| choice.accent.as_deref() == Some(name)).map_or(Accent::Blue, |(_, accent)| *accent);
        Self { is_dark, accent, is_calm: choice.reduce_motion.unwrap_or_else(|| says("LARKSPUR_REDUCE_MOTION", "1")) }
    }

    pub fn tell(&self, app: &LarkspurAppV1) {
        if smithay::reexports::wayland_server::Resource::version(app) >= 3 {
            app.preferences(
                if self.is_dark { Appearance::Dark } else { Appearance::Light },
                self.accent,
                if self.is_calm { Motion::Reduced } else { Motion::Full },
            );
        }
    }
}

// --- Day and night

/// The city that the time zone is named after, as degrees north and east. Near
/// enough for the sun, and nobody has to be asked where they are.
pub fn home_of_clock() -> Option<(f64, f64)> {
    let zone = std::env::var("TZ").ok().map(|zone| zone.trim_start_matches(':').to_owned()).filter(|zone| !zone.is_empty());
    let zone = zone.or_else(|| {
        let file = fs::canonicalize("/etc/localtime").ok()?;
        Some(file.to_str()?.split_once("/zoneinfo/")?.1.to_owned())
    })?;
    let table = ["zone.tab", "zone1970.tab"].iter().find_map(|name| {
        let table = fs::read_to_string(format!("/usr/share/zoneinfo/{name}")).ok()?;
        let line = table.lines().filter(|line| !line.starts_with('#')).find(|line| line.split('\t').nth(2) == Some(&zone))?;
        Some(line.split('\t').nth(1)?.to_owned())
    })?;
    coordinates(&table)
}

/// From a form such as +4230+00131 or +404251-0740023.
fn coordinates(text: &str) -> Option<(f64, f64)> {
    let second = text.get(1..)?.find(['+', '-'])? + 1;
    let read = |part: &str, digits: usize| {
        let sign = if part.starts_with('-') { -1.0 } else { 1.0 };
        let number = |range: std::ops::Range<usize>| part.get(range)?.parse::<f64>().ok();
        let (degrees, minutes) = (number(1..1 + digits)?, number(1 + digits..3 + digits)?);
        Some(sign * (degrees + minutes / 60.0 + number(3 + digits..5 + digits).unwrap_or(0.0) / 3600.0))
    };
    Some((read(&text[..second], 2)?, read(&text[second..], 3)?))
}

/// Whether the sun is down, to about a minute. `now` is in seconds since 1970.
/// Where the place is not known, night is from 19 to 7 o'clock UTC.
pub fn is_night(now: f64, place: Option<(f64, f64)>) -> bool {
    let Some((north, east)) = place else { return !(7.0..19.0).contains(&(now / 3600.0).rem_euclid(24.0)) };
    let days = now / 86_400.0 - 10_957.5;
    let anomaly = (357.529 + 0.985_600_28 * days).to_radians();
    let longitude = (280.459 + 0.985_647_36 * days + 1.915 * anomaly.sin() + 0.020 * (2.0 * anomaly).sin()).to_radians();
    let tilt = 23.439_f64.to_radians();
    let right = (tilt.cos() * longitude.sin()).atan2(longitude.cos()).to_degrees();
    let height = (tilt.sin() * longitude.sin()).asin();
    let hour = (280.460_62 + 360.985_647_37 * days + east - right).to_radians();
    let north = north.to_radians();
    let altitude = (north.sin() * height.sin() + north.cos() * height.cos() * hour.cos()).asin().to_degrees();
    // It sets once its upper edge is gone, and air bends its light.
    altitude < -0.833
}

// --- Taking effect

/// The folder of the settings, which is there from now on.
fn watched() -> Option<(OwnedFd, PathBuf)> {
    let folder = settings_folder()?;
    fs::create_dir_all(&folder).ok()?;
    let notify = inotify::init(inotify::CreateFlags::NONBLOCK | inotify::CreateFlags::CLOEXEC).ok()?;
    use inotify::WatchFlags as W;
    inotify::add_watch(&notify, &folder, W::CLOSE_WRITE | W::MOVED_TO | W::DELETE).ok()?;
    Some((notify, folder))
}

/// Reads the settings now and whenever they change.
pub fn follow(handle: &LoopHandle<'static, Larkspur>, state: &mut Larkspur) {
    state.reload_settings();
    let Some((notify, folder)) = watched() else {
        return tracing::warn!("settings take effect only at the next start");
    };
    tracing::debug!("following {}", folder.display());
    let source = Generic::new(notify, Interest::READ, Mode::Level);
    let added = handle.insert_source(source, |_, notify, state| {
        let mut space = [0u8; 4096];
        while rustix::io::read(&**notify, &mut space).is_ok_and(|count| count > 0) {}
        state.reload_settings();
        Ok(PostAction::Continue)
    });
    // The sun moves by itself, and so may the time zone.
    let clock = handle.insert_source(Timer::from_duration(Duration::from_secs(30)), |_, _, state| {
        state.update_look();
        state.update_night_light();
        state.wallpapers.check_power();
        TimeoutAction::ToDuration(Duration::from_secs(30))
    });
    if added.is_err() || clock.is_err() {
        tracing::warn!("settings take effect only at the next start");
    }
}

impl Larkspur {
    pub fn reload_settings(&mut self) {
        self.shortcuts.reload();
        self.shell.dock.reload();
        self.wallpapers.reload();
        self.wallpapers.check_power();
        self.reload_devices();
        self.reload_displays();
        self.reload_lock();
        self.update_look();
        self.update_night_light();
    }

    fn update_look(&mut self) {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |t| t.as_secs_f64());
        let look = Look::of(&read_settings("appearance").unwrap_or_default(), now);
        if look == self.look {
            return;
        }
        if look.is_dark != self.look.is_dark {
            self.wallpapers.appearance_changed();
        }
        self.look = look;
        DARK.store(look.is_dark, Ordering::Relaxed);
        CALM.store(look.is_calm, Ordering::Relaxed);
        for app in &self.apps {
            look.tell(&app.object);
        }
        self.needs_redraw = true;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_places() {
        let (north, east) = coordinates("+404251-0740023").unwrap();
        assert!((north - 40.714).abs() < 0.001 && (east + 74.006).abs() < 0.001);
        let (north, east) = coordinates("-3352+15113").unwrap();
        assert!((north + 33.867).abs() < 0.001 && (east - 151.217).abs() < 0.001);
        assert_eq!(coordinates(""), None);
        assert_eq!(coordinates("+4"), None);
    }

    #[test]
    fn knows_when_the_sun_sets() {
        let new_york = Some((40.714, -74.006));
        // On 21 June 2026 it rose at 9:25 and set at 0:31 UTC.
        let solstice = 1_782_000_000.0 - 1_782_000_000.0_f64.rem_euclid(86_400.0);
        let at = |hour: f64, minute: f64| solstice + hour * 3600.0 + minute * 60.0;
        assert!(is_night(at(9.0, 15.0), new_york));
        assert!(!is_night(at(9.0, 35.0), new_york));
        assert!(!is_night(at(24.0, 20.0), new_york));
        assert!(is_night(at(24.0, 40.0), new_york));
        // Far in the north it does not set at all then.
        assert!(!(0..24).any(|hour| is_night(at(hour as f64, 0.0), Some((69.65, 18.96)))));
        assert!(is_night(at(3.0, 0.0), None) && !is_night(at(12.0, 0.0), None));
    }

    #[test]
    fn a_file_counts_more_than_variables() {
        let read = |text: &str| Look::of(&serde_json::from_str(text).unwrap(), 0.0);
        assert!(read(r#"{"mode": "dark"}"#).is_dark);
        assert!(!read(r#"{"mode": "light"}"#).is_dark);
        assert_eq!(read(r#"{"accent": "purple"}"#).accent, Accent::Purple);
        assert_eq!(read(r#"{"accent": "plaid", "later": 1}"#).accent, Accent::Blue);
        assert!(read(r#"{"reduceMotion": true}"#).is_calm);
    }
}
