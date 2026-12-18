//! Test hooks, enabled only when LARKSPUR_DEBUG is set. A private socket in
//! XDG_RUNTIME_DIR accepts one command per connection:
//! `stats`, `reset`, `windows`, `animating`, `cursor`, `pointer`, `popups`, `apps`, `screen`,
//! `screenshot PATH [SCREEN]`, `screens` (name x y width height scale Hz kind),
//! `screen-add WIDTH HEIGHT SCALE` and `screen-remove NAME` (screens in memory),
//! `screen-unplug NAME` and `screen-plug NAME` (real ones, without touching the cable),
//! `tempo FACTOR` (how fast animations run),
//! `blur` (materials, with a picture, updates so far, and their cost if timed),
//! `blur-timing on|off` (slow; waits for the GPU), `blur-forget` (redo every material).
//! `lock` says what is locked, `lock now` does it, `idle SECONDS` pretends that nothing has happened for so long.
//! `focus` prints the titles of the window with the keyboard, the main one, blocked ones, and all from back to front.
//! `layers` prints `x y width height name` of every part of the shell on a screen.
//! `popup-frames` prints `x y width height` of every open menu, `shell` the app in use, hidden ones and the height of each menu bar, `spaces` the desktops and `overview` where windows are drawn in it.
//! `windows` prints `x y width height state app-id` from back to front.

use std::{
    io::{Read, Write},
    os::unix::net::UnixListener,
    path::PathBuf,
    time::{Duration, Instant},
};

use calloop::{generic::Generic, Interest, LoopHandle, Mode, PostAction};

use smithay::{
    desktop::PopupManager,
    utils::{Point, Rectangle},
};

use crate::{
    material::BlurStats,
    overview::Kind,
    rules::{app, AppKey},
    screens::Target,
    state::Larkspur,
    window::Window,
    windows::{self, state},
};

#[derive(Default)]
pub struct Stats {
    last_shown: Option<Instant>,
    /// Time between consecutive displayed frames, in ms. Idle gaps are skipped.
    intervals: Vec<f32>,
    /// CPU time spent building and submitting each frame, in ms.
    draw_times: Vec<f32>,
}

impl Stats {
    pub fn drawn(&mut self, time: Duration) {
        self.draw_times.push(time.as_secs_f32() * 1000.0);
        if self.draw_times.len() > 20_000 {
            self.draw_times.drain(..10_000);
        }
    }

    pub fn shown(&mut self) {
        let now = Instant::now();
        if let Some(gap) = self.last_shown.replace(now).map(|last| now - last) {
            if gap < Duration::from_millis(200) {
                self.intervals.push(gap.as_secs_f32() * 1000.0);
            }
        }
        if self.intervals.len() > 20_000 {
            self.intervals.drain(..10_000);
        }
    }

    fn report(&self) -> String {
        summary("frame interval", &self.intervals) + &summary("draw time", &self.draw_times)
    }
}

fn summary(name: &str, values: &[f32]) -> String {
    let mut v = values.to_vec();
    v.sort_by(f32::total_cmp);
    let at = |p: f32| v.get((v.len() as f32 * p) as usize).copied().unwrap_or(0.0);
    format!(
        "{name}: n={} median={:.2} p95={:.2} p99={:.2} max={:.2} ms\n",
        v.len(), at(0.5), at(0.95), at(0.99), v.last().copied().unwrap_or(0.0)
    )
}

pub fn init(handle: &LoopHandle<'static, Larkspur>) -> Result<(), Box<dyn std::error::Error>> {
    let path = PathBuf::from(std::env::var("XDG_RUNTIME_DIR")?).join("larkspur-debug.sock");
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path)?;
    listener.set_nonblocking(true)?;
    tracing::warn!("test hooks enabled at {}", path.display());
    handle.insert_source(
        Generic::new(listener, Interest::READ, Mode::Level),
        |_, listener, state| {
            while let Ok((mut stream, _)) = listener.accept() {
                let _ = stream.set_read_timeout(Some(Duration::from_millis(100)));
                let mut buf = [0u8; 512];
                let n = stream.read(&mut buf).unwrap_or(0);
                let command = String::from_utf8_lossy(&buf[..n]).trim().to_string();
                let _ = stream.write_all(state.debug_command(&command).as_bytes());
            }
            Ok(PostAction::Continue)
        },
    )?;
    Ok(())
}


impl Larkspur {
    fn debug_command(&mut self, command: &str) -> String {
        match command.split_once(' ').unwrap_or((command, "")) {
            ("stats", _) => self.stats.report(),
            ("busy", _) => format!("{}\n", self.space.elements().any(|w| self.is_busy(w))),
            ("gpu-reset", _) => {
                self.recover_graphics();
                "ok\n".into()
            }
            ("lock", "now") => {
                self.lock();
                "ok\n".into()
            }
            ("lock", _) => self.lock.describe(),
            ("idle", seconds) => {
                self.pretend_idle(seconds.parse().unwrap_or(0.0));
                "ok\n".into()
            }
            ("devices", _) => self.devices.describe(),
            ("bar", _) => format!("{}\n", self.space.elements().last().map_or(0, |w| w.bar())),
            ("films", _) => self.wallpapers.describe_films(),
            ("power", _) => {
                self.wallpapers.check_power();
                "ok\n".into()
            }
            ("tempo", factor) => {
                self.tempo = factor.parse().unwrap_or(1.0);
                "ok\n".into()
            }
            ("reset", _) => {
                self.stats = Stats::default();
                "ok\n".into()
            }
            ("windows", _) => self
                .all_windows()
                .filter_map(|w| {
                    let hidden = self.hidden.iter().find(|(h, _)| h == w);
                    let g = match hidden {
                        Some((_, at)) => Rectangle::new(*at, w.geometry().size),
                        None => self.drawn_frame(w)?.to_i32_round::<i32>(),
                    };
                    let mode = match state(w).mode {
                        _ if self.is_minimized(w) => "minimized",
                        _ if !self.is_shown(w) => "hidden",
                        windows::Mode::Normal => "normal",
                        windows::Mode::Zoomed => "zoomed",
                        windows::Mode::Fullscreen => "fullscreen",
                    };
                    let app = w.app_id().replace(char::is_whitespace, "_");
                    Some(format!("{} {} {} {} {mode} {app}\n", g.loc.x, g.loc.y, g.size.w, g.size.h))
                })
                .collect(),
            ("focus", _) => {
                let title = |w: Option<&Window>| w.map_or("none".into(), |w| w.title());
                let blocked: Vec<_> = self.all_windows().filter(|w| self.blocker(w).is_some()).map(|w| w.title()).collect();
                let order: Vec<_> = self.space.elements().map(|w| w.title()).collect();
                let key = self.active_window();
                format!("key={}\nmain={}\nblocked={}\norder={}\n", title(key.as_ref()), title(self.main_window.as_ref()), blocked.join("|"), order.join("|"))
            }
            ("screen", _) => {
                let size = self.screen().size;
                format!("{} {} {}\n", size.w, size.h, self.screens[0].scale())
            }
            ("screens", _) => (0..self.screens.len())
                .map(|i| {
                    let (area, screen) = (self.area(i), &self.screens[i]);
                    let kind = match &screen.target {
                        Target::Display { surface, .. } if surface.vrr_enabled() => "adaptive",
                        Target::Display { .. } => "display",
                        Target::Virtual { stand_in: true, .. } => "stand-in",
                        Target::Virtual { .. } => "virtual",
                    };
                    let hz = 1.0 / screen.period().as_secs_f64();
                    let (at, size) = (area.loc, area.size);
                    let turned = crate::displays::degrees(screen.output.current_transform());
                    let shows = self.mirror_source(i).map_or("-".to_owned(), |s| self.screens[s].name.clone());
                    format!("{} {} {} {} {} {} {hz:.0} {kind} {turned} {shows}\n", screen.name, at.x, at.y, size.w, size.h, screen.scale())
                })
                .collect(),
            ("screen-add", what) => {
                let mut parts = what.split_whitespace();
                let mut next = || parts.next().and_then(|p| p.parse::<f64>().ok());
                let (Some(w), Some(h), Some(scale)) = (next(), next(), next()) else { return "usage\n".into() };
                let name = format!("Test-{}", self.screens.extra.len() + 1);
                self.screens.extra.push((name.clone(), (w as i32, h as i32), scale));
                self.update_screens();
                format!("{name}\n")
            }
            ("screen-remove", name) => {
                self.screens.extra.retain(|(n, ..)| n != name);
                self.update_screens();
                "ok\n".into()
            }
            ("screen-unplug", name) => {
                self.screens.unplugged.insert(name.into());
                self.update_screens();
                "ok\n".into()
            }
            ("screen-plug", name) => {
                self.screens.unplugged.remove(name);
                self.update_screens();
                "ok\n".into()
            }
            ("pointer", _) => {
                let pointer = self.seat.get_pointer().unwrap();
                let at = pointer.current_location();
                let (over, held) = (pointer.current_focus().is_some(), pointer.is_grabbed());
                format!("{:.1} {:.1} over-app={over} held={held} cursor={:?} edge={:?}\n", at.x, at.y, self.cursor_status, self.edge_cursor)
            }
            ("popups", _) => {
                let windows = self.space.elements().map(|w| w.surface().wl_surface().clone());
                let layers = (0..self.screens.len()).flat_map(|i| self.layers_on(i).into_iter().chain(self.desktop_on(i))).map(|(l, _)| l.wl_surface().clone());
                format!("{}\n", windows.chain(layers).map(|s| PopupManager::popups_for_surface(&s).count()).sum::<usize>())
            }
            ("layers", _) => (0..self.screens.len())
                .flat_map(|i| self.layers_on(i).into_iter().chain(self.desktop_on(i)))
                .map(|(l, at)| {
                    let (at, size) = (at.to_i32_round::<i32>(), l.bbox().size);
                    format!("{} {} {} {} {}\n", at.x, at.y, size.w, size.h, l.namespace())
                })
                .collect(),
            ("popup-frames", _) => {
                let mut out = String::new();
                let windows = self.space.elements().filter_map(|w| Some((w.surface().wl_surface().clone(), self.space.element_geometry(w)?.loc + Point::from((0, w.bar())))));
                let layers = (0..self.screens.len()).flat_map(|i| self.layers_on(i).into_iter().chain(self.desktop_on(i))).map(|(l, at)| (l.wl_surface().clone(), at.to_i32_round()));
                for (root, at) in windows.chain(layers) {
                    for (popup, offset) in PopupManager::popups_for_surface(&root) {
                        let size = popup.geometry().size;
                        out += &format!("{} {} {} {}\n", at.x + offset.x, at.y + offset.y, size.w, size.h);
                    }
                }
                out
            }
            ("shell", _) => {
                let name = |key: &AppKey| match (self.app_object(key), self.all_windows().find(|w| app(w).as_ref() == Some(key))) {
                    (Some(app), _) => app.name.clone(),
                    (None, window) => window.map_or("?".into(), |w| w.app_id()),
                };
                let hidden: Vec<_> = self.hidden_apps.iter().map(name).collect();
                let bars: Vec<_> = self.screens.iter().map(|s| format!("{:.0}", s.bar.value * self.shell.bar as f64)).collect();
                format!("front={}\nhidden={}\nbars={}\n", self.front_app.as_ref().map_or("none".into(), name), hidden.join("|"), bars.join(" "))
            }
            ("spaces", _) => {
                // For each screen: where the row is, then each desktop and the windows on it.
                let mut out = String::new();
                for screen in self.screens.iter() {
                    let desks = &screen.desks;
                    out += &format!("{} current={} place={:.3}", screen.name, desks.current, desks.place.value);
                    for desk in &desks.row {
                        let titles: Vec<_> = self.all_windows().filter(|w| state(w).desk == Some(desk.id) && !self.is_minimized(w)).map(|w| w.title()).collect();
                        out += &format!(" | {}:{}", if desk.is_plain() { "desktop" } else { "full" }, titles.join(","));
                    }
                    out += "\n";
                }
                out
            }
            ("overview", _) => {
                let kind = match &self.overview.kind {
                    None => "none",
                    Some(Kind::Windows) => "windows",
                    Some(Kind::App(_)) => "app",
                    Some(Kind::Desktop) => "desktop",
                };
                let mut out = format!("{kind} open={} progress={:.3} parts={}\n", self.overview.is_open, self.overview.progress(), self.overview.has_parts());
                for window in self.all_windows() {
                    if let Some((frame, seen)) = self.overview_look(window) {
                        let (at, size) = (frame.loc, frame.size);
                        out += &format!("{:.0} {:.0} {:.0} {:.0} {seen:.2} {}\n", at.x, at.y, size.w, size.h, window.title());
                    }
                }
                out
            }
            ("switcher", _) => match self.switcher.shown() {
                Some((apps, chosen)) => {
                    let name = |key: &AppKey| match self.app_object(key) {
                        Some(app) => app.name.clone(),
                        None => self.all_windows().find(|w| app(w).as_ref() == Some(key)).map_or("?".into(), |w| w.app_id()),
                    };
                    format!("{}\n{}\n", apps.iter().map(name).collect::<Vec<_>>().join("|"), name(chosen))
                }
                None => "closed\n".into(),
            },
            ("dock", _) => {
                let screen = self.dock_screen();
                let frame = screen.and_then(|i| {
                    let dock = self.shell.dock.dock.as_ref()?;
                    let (_, at) = self.layers_on(i).into_iter().find(|(layer, _)| *layer.wl_surface() == dock.surface)?;
                    Some(format!("{:.0} {:.0}", at.x, at.y))
                });
                let shown = screen.map_or(0.0, |i| self.screens[i].dock.value);
                let rooms: Vec<_> = self.screens.iter().map(|s| format!("{},{},{}", s.dock_room[0], s.dock_room[1], s.dock_room[2])).collect();
                format!(
                    "screen={}\nshown={shown:.2}\nat={}\nrooms={}\n",
                    screen.map_or("none".into(), |i| self.screens[i].name.clone()), frame.unwrap_or_default(), rooms.join(" ")
                )
            }
            ("apps", _) => self.apps.iter().map(|app| format!("{} {}\n", app.id, app.name)).collect(),
            ("blur", _) => {
                let materials = &self.scene.materials;
                let (all, pictures) = materials.count();
                let cost = summary("blur time", &materials.stats.times);
                format!("{all} {pictures} {}\n{cost}", materials.stats.updates)
            }
            ("blur-timing", on) => {
                self.scene.materials.stats = BlurStats { timing: on == "on", ..Default::default() };
                "ok\n".into()
            }
            ("blur-forget", _) => {
                self.scene.materials.forget();
                self.needs_redraw = true;
                "ok\n".into()
            }
            ("animating", _) => format!("{}\n", self.animating || self.needs_redraw || self.screens.iter().any(|s| s.needs_redraw)),
            ("cursor", _) => format!("{:?}\n", self.cursor_icon()),
            // Whether the pointer gave way to a finger, and the keyboard was folded away.
            ("touch", _) => format!("{} {} {}\n", self.touch.hides_cursor, self.touch.is_tablet, self.touch.typing_count()),
            ("screenshot", path) if !path.is_empty() => {
                // `PATH SCREEN`, or the main screen.
                let (path, name) = path.split_once(' ').unwrap_or((path, &self.screens[0].name));
                let Some(screen) = self.screens.iter().find(|s| s.name == name) else { return "no such screen\n".into() };
                self.screenshot = Some((screen.id, path.into()));
                self.needs_redraw = true;
                "ok\n".into()
            }
            _ => "unknown command\n".into(),
        }
    }
}
