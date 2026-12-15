//! The locked screen, the login screen, and displays that rest.
//!
//! The window server itself keeps the screen locked. A program of ours asks for
//! the password, but if it fails, the desktop stays hidden and it is started
//! again. While locked, nothing but its surfaces is drawn or gets any input.

use std::time::{Duration, Instant};

use calloop::timer::{TimeoutAction, Timer};
use serde::Deserialize;
use smithay::{
    desktop::{layer_map_for_output, LayerSurface, WindowSurfaceType},
    backend::renderer::element::Id,
    input::pointer::CursorImageStatus,
    reexports::wayland_server::{
        backend::ClientId, protocol::wl_surface::WlSurface, Client, DataInit, Dispatch, DisplayHandle, GlobalDispatch,
        New, Resource,
    },
    utils::{IsAlive, Logical, Point, SERIAL_COUNTER},
    wayland::{
        idle_inhibit::IdleInhibitHandler,
        idle_notify::{IdleNotifierHandler, IdleNotifierState},
    },
};

use crate::{
    keys::KeyFocus,
    logind::{self, Logind},
    protocols::lock::larkspur_lock_v1::{self, Kind, LarkspurLockV1},
    screens::Target,
    settings::calm,
    shortcuts::read_settings,
    spring::Spring,
    state::{ClientState, Larkspur, Role},
};

/// How long the lock screen takes to cover the desktop, or to leave it.
const FADE: f64 = 0.45;
/// And how long displays take to go dark.
const DIM: f64 = 0.9;

/// The settings file, `lock.json`.
#[derive(Deserialize, Clone, PartialEq, Debug)]
#[serde(default, rename_all = "camelCase")]
struct Choice {
    /// Minutes without any input until displays go dark; 0 for never.
    display_off: f64,
    display_off_on_battery: f64,
    /// Seconds in the dark until the password is needed; less than 0 for never.
    ask_after: f64,
    /// Minutes without any input until the computer sleeps, once displays are
    /// dark; 0 for never.
    sleep: f64,
    sleep_on_battery: f64,
}

impl Default for Choice {
    fn default() -> Self {
        Self { display_off: 10.0, display_off_on_battery: 4.0, ask_after: 5.0, sleep: 0.0, sleep_on_battery: 15.0 }
    }
}

impl Choice {
    /// How long nothing may happen until displays go dark.
    fn patience(&self, on_battery: bool) -> Option<Duration> {
        let minutes = if on_battery { self.display_off_on_battery } else { self.display_off };
        (minutes > 0.0).then(|| Duration::from_secs_f64((minutes * 60.0).clamp(5.0, 86_400.0)))
    }

    fn sleep_after(&self, on_battery: bool) -> Option<Duration> {
        let minutes = if on_battery { self.sleep_on_battery } else { self.sleep };
        (minutes > 0.0).then(|| Duration::from_secs_f64((minutes * 60.0).clamp(60.0, 86_400.0)))
    }

    fn ask_after(&self) -> Option<Duration> {
        (self.ask_after >= 0.0).then(|| Duration::from_secs_f64(self.ask_after.min(86_400.0)))
    }
}

pub struct Lock {
    /// What asks for the password. Without it the screen cannot be locked.
    command: Option<String>,
    /// There is no session behind it.
    pub is_login: bool,
    is_locked: bool,
    object: Option<LarkspurLockV1>,
    is_running: bool,
    /// How much of the desktop is covered, and how much of the rest shows.
    cover: Spring,
    shown: Spring,
    pub names: [Id; 2],
    told_layout: Option<String>,

    choice: Choice,
    last_input: Instant,
    /// 1 when displays are dark.
    pub dim: Spring,
    pub shade: Id,
    pub is_dark: bool,
    dark_since: Option<Instant>,
    /// When the computer was last asked to sleep by itself.
    tried_to_sleep: Option<Instant>,
    /// What must not go dark, such as a video.
    inhibitors: Vec<WlSurface>,
    pub notifier: IdleNotifierState<Larkspur>,
    logind: Option<Logind>,
}

impl Lock {
    pub fn new(dh: &DisplayHandle, handle: &calloop::LoopHandle<'static, Larkspur>) -> Self {
        let says = |name: &str| std::env::var(name).ok().filter(|value| !value.is_empty());
        let (command, is_login) = (says("LARKSPUR_LOCK"), says("LARKSPUR_LOGIN").is_some());
        dh.create_global::<Larkspur, LarkspurLockV1, _>(1, ());
        smithay::wayland::idle_inhibit::IdleInhibitManagerState::new::<Larkspur>(dh);
        Self {
            command,
            is_login,
            is_locked: is_login,
            object: None,
            is_running: false,
            cover: Spring::at(if is_login { 1.0 } else { 0.0 }),
            shown: Spring::at(0.0),
            names: [Id::new(), Id::new()],
            told_layout: None,
            choice: Choice::default(),
            last_input: Instant::now(),
            dim: Spring::at(0.0),
            shade: Id::new(),
            is_dark: false,
            dark_since: None,
            tried_to_sleep: None,
            inhibitors: Vec::new(),
            notifier: IdleNotifierState::new(dh, handle.clone()),
            logind: logind::start(handle),
        }
    }

    pub fn is_locked(&self) -> bool {
        self.is_locked
    }

    /// Nothing of the desktop can be seen.
    pub fn hides_all(&self) -> bool {
        self.is_locked && self.cover.value > 0.999
    }

    pub fn cover(&self) -> f32 {
        self.cover.value.clamp(0.0, 1.0) as f32
    }

    pub fn opacity(&self) -> f32 {
        (self.shown.value * self.cover.value).clamp(0.0, 1.0) as f32
    }

    pub fn describe(&self) -> String {
        format!(
            "locked={} login={} running={} connected={} cover={:.2} shown={:.2} dark={} dim={:.2} inhibitors={}\n",
            self.is_locked, self.is_login, self.is_running, self.object.is_some(), self.cover.value, self.shown.value,
            self.is_dark, self.dim.value, self.inhibitors.len()
        )
    }
}

pub fn is_lock(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == Role::Lock)
}

pub fn is_lock_surface(surface: &WlSurface) -> bool {
    surface.client().is_some_and(|client| is_lock(&client))
}

impl Larkspur {
    // --- Locking

    /// At once: from here on no input reaches the desktop, and within half a
    /// second nothing of it can be seen.
    pub fn lock(&mut self) {
        let Some(_) = &self.lock.command else { return tracing::warn!("there is no lock screen to ask for a password") };
        if self.lock.is_locked {
            return;
        }
        tracing::info!("locked");
        self.lock.is_locked = true;
        let time = self.start_time.elapsed().as_millis() as u32;
        self.cancel_drag(time);
        self.cancel_switching();
        self.close_menu();
        self.close_overview();
        self.release_chord(time);
        self.capturing_keys = None;
        if let Some((_, key)) = self.media_key.take() {
            self.shell.media_key(key, false, false);
        }
        let pointer = self.seat.get_pointer().unwrap();
        if pointer.is_grabbed() {
            pointer.unset_grab(self, SERIAL_COUNTER.next_serial(), time);
        }
        (self.pressed_thumbnail, self.held_button, self.title_click, self.right_click) = (None, None, None, false);
        self.grab_cursor = None;
        self.lock.cover.target = 1.0;
        if calm() || self.lock.is_dark {
            self.lock.cover = Spring::at(1.0);
        }
        if let Some(object) = &self.lock.object {
            // It was about to go.
            object.state(Kind::Lock);
        } else {
            self.lock.shown = Spring::at(0.0);
        }
        self.run_lock(Duration::from_millis(200));
        if let Some(logind) = &self.lock.logind {
            logind.locked(true);
        }
        self.watch_focus();
        self.needs_redraw = true;
    }

    /// Nothing of the desktop may be in the last picture before a pause.
    pub fn cover_at_once(&mut self) {
        if self.lock.is_locked {
            self.lock.cover = Spring::at(1.0);
            self.needs_redraw = true;
        }
    }

    fn unlock(&mut self) {
        if self.lock.is_login {
            tracing::info!("the session starts");
            return self.loop_signal.stop();
        }
        if !self.lock.is_locked {
            return;
        }
        tracing::info!("unlocked");
        self.lock.is_locked = false;
        self.lock.cover.target = 0.0;
        if calm() {
            self.lock.cover = Spring::at(0.0);
            self.lock_is_gone();
        }
        if let Some(logind) = &self.lock.logind {
            logind.locked(false);
        }
        let focus = self.key_window.as_ref().map(|w| KeyFocus(w.surface().wl_surface().clone()));
        self.seat.get_keyboard().unwrap().set_focus(self, focus, SERIAL_COUNTER.next_serial());
        self.pointer_stale = true;
        self.needs_redraw = true;
    }

    fn lock_is_gone(&mut self) {
        self.lock.shown = Spring::at(0.0);
        if let Some(object) = &self.lock.object {
            object.finished();
        }
    }

    /// Starts what asks for the password, and again if it ends too early.
    pub fn run_lock(&mut self, pause: Duration) {
        let Some(command) = self.lock.command.clone().filter(|_| self.lock.is_locked && !self.lock.is_running) else { return };
        self.lock.is_running = true;
        let started = Instant::now();
        let ended = move |state: &mut Larkspur, status: String| {
            state.lock.is_running = false;
            state.lock.object = None;
            state.lock.told_layout = None;
            if !state.lock.is_locked {
                return;
            }
            state.lock.shown = Spring::at(0.0);
            state.needs_redraw = true;
            let pause = if started.elapsed() > Duration::from_secs(5) { Duration::from_millis(200) } else { pause };
            tracing::warn!("the lock screen ended ({status}); starting it again in {pause:?}");
            let _ = state.loop_handle.insert_source(Timer::from_duration(pause), move |_, _, state| {
                state.run_lock((pause * 2).min(Duration::from_secs(5)));
                TimeoutAction::Drop
            });
        };
        if let Err(err) = self.run_helper(Role::Lock, &command, Vec::new(), ended) {
            tracing::error!("cannot start the lock screen: {err}");
            self.lock.is_running = false;
            let _ = self.loop_handle.insert_source(Timer::from_duration(Duration::from_secs(2)), |_, _, state| {
                state.run_lock(Duration::from_secs(2));
                TimeoutAction::Drop
            });
        }
    }

    /// While locked, the keyboard is with the lock screen or with nobody. This
    /// is looked at before every key, whatever else has gone on.
    pub fn watch_focus(&mut self) {
        if !self.lock.is_locked {
            return;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        let now = keyboard.current_focus();
        if now.as_ref().is_some_and(|now| now.alive() && is_lock_surface(&now.0)) {
            return;
        }
        // The first screen is the main one.
        let wanted = self.screens.iter().find_map(|screen| {
            let map = layer_map_for_output(&screen.output);
            let found = map.layers().find(|layer| is_lock_surface(layer.wl_surface()) && layer.can_receive_keyboard_focus());
            found.map(|layer| KeyFocus(layer.wl_surface().clone()))
        });
        if now != wanted {
            keyboard.set_focus(self, wanted, SERIAL_COUNTER.next_serial());
        }
    }

    /// Nobody else may get the keyboard now.
    pub fn keeps_keyboard_from(&self, surface: Option<&WlSurface>) -> bool {
        self.lock.is_locked && !surface.is_some_and(is_lock_surface)
    }

    /// The surfaces of the lock screen on a screen, and where they start.
    pub fn lock_layers(&self, screen: usize) -> Vec<(LayerSurface, Point<f64, Logical>)> {
        let Some(s) = self.screens.get(screen) else { return Vec::new() };
        let origin = self.area(screen).loc.to_f64();
        let map = layer_map_for_output(&s.output);
        let all = map.layers().rev().filter(|layer| is_lock_surface(layer.wl_surface()));
        all.filter_map(|layer| Some((layer.clone(), origin + map.layer_geometry(layer)?.loc.to_f64()))).collect()
    }

    pub fn lock_under(&self, at: Point<f64, Logical>) -> Option<(WlSurface, Point<f64, Logical>)> {
        self.lock_layers(self.screen_at(at)).into_iter().find_map(|(layer, loc)| {
            let (surface, offset) = layer.surface_under(at - loc, WindowSurfaceType::ALL)?;
            Some((surface, loc + offset.to_f64()))
        })
    }

    /// The lock screen has drawn something: it may fade in.
    pub fn lock_committed(&mut self) {
        if self.lock.shown.target == 0.0 {
            self.lock.shown.target = 1.0;
            if calm() {
                self.lock.shown = Spring::at(1.0);
            }
        }
        self.watch_focus();
        self.pointer_stale = true;
        self.needs_redraw = true;
    }

    /// Returns whether anything still moves.
    pub fn advance_lock(&mut self, dt: f64) -> bool {
        let mut moving = false;
        for (spring, time) in [(&mut self.lock.cover, FADE), (&mut self.lock.shown, FADE), (&mut self.lock.dim, DIM)] {
            if spring.settled(0.002) {
                *spring = Spring::at(spring.target);
            } else {
                spring.step(dt, time);
                moving = true;
            }
        }
        if !self.lock.is_locked && self.lock.cover.value == 0.0 && self.lock.shown.value > 0.0 {
            self.lock_is_gone();
        }
        moving
    }

    pub fn tell_lock(&mut self) {
        let several = self.has_several_layouts();
        let Some(object) = self.lock.object.clone() else { return };
        let name = if several { self.layout_name() } else { String::new() };
        if self.lock.told_layout.as_ref() != Some(&name) {
            object.layout(name.clone());
            self.lock.told_layout = Some(name);
        }
    }

    // --- Displays that rest

    pub fn reload_lock(&mut self) {
        self.lock.choice = read_settings("lock").unwrap_or_default();
    }

    /// Looks now and then whether anybody is still there.
    pub fn watch_for_rest(&mut self) {
        let _ = self.loop_handle.insert_source(Timer::from_duration(Duration::from_secs(1)), |_, _, state| {
            TimeoutAction::ToDuration(state.consider_rest())
        });
    }

    /// Returns when to look again.
    fn consider_rest(&mut self) -> Duration {
        const SOON: Duration = Duration::from_secs(1);
        const LATER: Duration = Duration::from_secs(15);
        self.lock.inhibitors.retain(|surface| surface.alive());
        if let Some(since) = self.lock.dark_since {
            // Without a lock screen there is nothing to ask with, and asking again each second would not change that.
            if !self.lock.is_locked && self.lock.command.is_some() && self.lock.choice.ask_after().is_some_and(|wait| since.elapsed() >= wait) {
                self.lock();
            }
            self.consider_sleep();
            return SOON;
        }
        let Some(patience) = self.lock.choice.patience(on_battery()) else { return LATER };
        let idle = self.lock.last_input.elapsed();
        if idle < patience {
            return (patience - idle).clamp(Duration::from_millis(200), LATER);
        }
        // Something plays, somebody looks on from elsewhere, or a program works.
        let is_watched = self.last_capture.is_some_and(|at| at.elapsed() < Duration::from_secs(5));
        if self.is_kept_awake() || is_watched || self.lock.logind.as_ref().is_some_and(|logind| logind.keeps_awake()) {
            return LATER;
        }
        self.rest();
        SOON
    }

    /// Long after displays went dark. What plays or works is asked each time.
    fn consider_sleep(&mut self) {
        // Without a disk to come back to, and perhaps in the middle of installing.
        if std::env::var_os("LARKSPUR_LIVE").is_some() || self.lock.tried_to_sleep.is_some_and(|at| at.elapsed() < Duration::from_secs(60)) {
            return;
        }
        let Some(patience) = self.lock.choice.sleep_after(on_battery()) else { return };
        let is_watched = self.last_capture.is_some_and(|at| at.elapsed() < Duration::from_secs(60));
        if self.lock.last_input.elapsed() < patience || is_watched {
            return;
        }
        self.lock.tried_to_sleep = Some(Instant::now());
        if let Some(logind) = &self.lock.logind {
            logind.sleep();
        }
    }

    /// Whether a window that can be seen asks for it. Behind the lock screen none can.
    pub fn is_kept_awake(&self) -> bool {
        !self.lock.is_locked && self.lock.inhibitors.iter().any(|surface| self.window_for(surface).is_some_and(|w| self.is_shown(&w)))
    }

    /// Turns displays off, softly.
    pub fn rest(&mut self) {
        if self.lock.dark_since.is_none() {
            self.lock.dark_since = Some(Instant::now());
            self.lock.dim.target = 1.0;
            // On time, however this came about; the regular look may be a while off.
            if let Some(wait) = self.lock.choice.ask_after() {
                let _ = self.loop_handle.insert_source(Timer::from_duration(wait + Duration::from_millis(20)), |_, _, state| {
                    state.consider_rest();
                    TimeoutAction::Drop
                });
            }
            if calm() {
                self.lock.dim = Spring::at(1.0);
            }
            self.needs_redraw = true;
        }
    }

    /// Turns them off for good once they are black. Until then a key brings
    /// everything back at once.
    pub fn darken(&mut self) {
        let is_black = self.lock.dark_since.is_some() && self.lock.dim.value > 0.995;
        if self.lock.is_dark || !is_black || self.screens.iter().any(|s| s.frame_pending || s.needs_redraw) || self.needs_redraw {
            return;
        }
        self.lock.is_dark = true;
        for screen in self.screens.iter_mut() {
            if let Target::Display { surface, .. } = &mut screen.target {
                if let Err(err) = surface.surface().clear() {
                    tracing::warn!("cannot turn {} off: {err}", screen.name);
                }
            }
        }
        if let Some(object) = &self.lock.object {
            object.awake(0);
        }
        tracing::debug!("displays are off");
    }

    /// Somebody is there. Returns whether displays were dark, in which case
    /// the key or click only turns them on.
    pub fn somebody_is_there(&mut self) -> bool {
        self.lock.last_input = Instant::now();
        self.lock.tried_to_sleep = None;
        let seat = self.seat.clone();
        self.lock.notifier.notify_activity(&seat);
        if self.lock.dark_since.take().is_none() {
            return false;
        }
        let was_dark = std::mem::take(&mut self.lock.is_dark);
        self.lock.dim.target = 0.0;
        if was_dark {
            // Displays take a moment by themselves.
            self.lock.dim = Spring::at(0.0);
            for screen in self.screens.iter_mut() {
                if let Target::Display { surface, .. } = &mut screen.target {
                    surface.reset_buffers();
                }
            }
            if let Some(object) = &self.lock.object {
                object.awake(1);
            }
        }
        self.needs_redraw = true;
        was_dark
    }

    /// From elsewhere. They see what is there, so it has to be drawn.
    pub fn somebody_is_looking(&mut self) {
        if self.lock.is_dark {
            self.somebody_is_there();
        }
    }

    /// For tests: as if nothing had happened for so many seconds.
    pub fn pretend_idle(&mut self, seconds: f64) {
        let past = Duration::from_secs_f64(seconds.clamp(0.0, 86_400.0));
        self.lock.last_input = Instant::now().checked_sub(past).unwrap_or(self.lock.last_input);
        self.consider_rest();
    }

    // --- The computer pauses

    pub fn heard_from_logind(&mut self, news: logind::News) {
        match news {
            logind::News::Lock => self.lock(),
            logind::News::Sleeps => {
                if self.lock.choice.ask_after().is_some() {
                    self.lock();
                }
                self.cover_at_once();
                // The computer waits until the desktop is gone from the screen.
                let _ = self.loop_handle.insert_source(Timer::from_duration(Duration::from_millis(150)), |_, _, state| {
                    if let Some(logind) = &state.lock.logind {
                        logind.may_sleep();
                    }
                    TimeoutAction::Drop
                });
            }
            logind::News::Wakes => {
                self.somebody_is_there();
            }
        }
    }
}

/// From the kernel itself, so that it also works before login.
fn on_battery() -> bool {
    let Ok(supplies) = std::fs::read_dir("/sys/class/power_supply") else { return false };
    let read = |path: std::path::PathBuf| std::fs::read_to_string(path).unwrap_or_default().trim().to_owned();
    let (mut battery, mut mains) = (false, false);
    for supply in supplies.flatten().map(|entry| entry.path()) {
        // Those of mice and phones do not count.
        if read(supply.join("scope")) == "Device" {
            continue;
        }
        match read(supply.join("type")).as_str() {
            "Battery" => battery |= read(supply.join("status")) == "Discharging",
            "Mains" | "USB" => mains |= read(supply.join("online")) == "1",
            _ => {}
        }
    }
    battery && !mains
}

// --- Protocols

impl GlobalDispatch<LarkspurLockV1, ()> for Larkspur {
    fn bind(state: &mut Self, _: &DisplayHandle, _: &Client, new: New<LarkspurLockV1>, _: &(), init: &mut DataInit<'_, Self>) {
        let object = init.init(new, ());
        object.state(if state.lock.is_login { Kind::Login } else { Kind::Lock });
        object.awake(!state.lock.is_dark as u32);
        state.lock.told_layout = None;
        state.lock.object = Some(object);
    }

    fn can_view(client: Client, _: &()) -> bool {
        is_lock(&client)
    }
}

impl Dispatch<LarkspurLockV1, ()> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &LarkspurLockV1, request: larkspur_lock_v1::Request, _: &(), _: &DisplayHandle,
        _: &mut DataInit<'_, Self>,
    ) {
        match request {
            larkspur_lock_v1::Request::Unlock => state.unlock(),
            larkspur_lock_v1::Request::NextLayout => state.next_layout(),
            _ => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurLockV1, _: &()) {
        state.lock.object.take_if(|now| now == object);
    }
}

impl IdleInhibitHandler for Larkspur {
    fn inhibit(&mut self, surface: WlSurface) {
        self.lock.inhibitors.push(surface);
        let kept = self.is_kept_awake();
        self.lock.notifier.set_is_inhibited(kept);
    }

    fn uninhibit(&mut self, surface: WlSurface) {
        self.lock.inhibitors.retain(|s| *s != surface);
        let kept = self.is_kept_awake();
        self.lock.notifier.set_is_inhibited(kept);
        // Time counts from here, not from before the film.
        self.lock.last_input = Instant::now();
    }
}

impl IdleNotifierHandler for Larkspur {
    fn idle_notifier_state(&mut self) -> &mut IdleNotifierState<Self> {
        &mut self.lock.notifier
    }
}

smithay::delegate_idle_inhibit!(Larkspur);
smithay::delegate_idle_notify!(Larkspur);

/// The pointer has no shape of an app's while locked.
pub fn plain_cursor() -> CursorImageStatus {
    CursorImageStatus::default_named()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn patience_depends_on_the_battery() {
        let read = |text: &str| serde_json::from_str::<Choice>(text).unwrap();
        let usual = read("{}");
        assert_eq!(usual, Choice::default());
        assert_eq!(usual.patience(false), Some(Duration::from_secs(600)));
        assert_eq!(usual.patience(true), Some(Duration::from_secs(240)));
        assert_eq!(read(r#"{"displayOff": 0}"#).patience(false), None);
        // Nobody can shut themselves out with a tiny number.
        assert_eq!(read(r#"{"displayOff": 0.001}"#).patience(false), Some(Duration::from_secs(5)));
    }

    #[test]
    fn the_password_can_be_left_out() {
        let read = |text: &str| serde_json::from_str::<Choice>(text).unwrap().ask_after();
        assert_eq!(read("{}"), Some(Duration::from_secs(5)));
        assert_eq!(read(r#"{"askAfter": 0}"#), Some(Duration::ZERO));
        assert_eq!(read(r#"{"askAfter": -1}"#), None);
    }
}
