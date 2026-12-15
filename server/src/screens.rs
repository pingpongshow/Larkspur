//! The screens, and what happens to windows when one comes or goes.
//!
//! Each screen has its own scale and refresh rate and is drawn on its own. They
//! lie side by side in one space of points; the first is the main one, with its
//! top left corner at the origin. There always is at least one: while nothing is
//! plugged in, a virtual screen keeps apps and the remote desktop going.

use std::{
    collections::{HashMap, HashSet},
    time::{Duration, Instant},
};

use calloop::timer::{TimeoutAction, Timer};
use smithay::{
    backend::{
        drm::VrrSupport,
        renderer::{damage::OutputDamageTracker, gles::GlesTexture},
    },
    desktop::{layer_map_for_output, PopupManager},
    output::{Mode, Output, PhysicalProperties, Scale, Subpixel},
    reexports::{
        drm::control::{self, connector, crtc},
        wayland_server::{backend::GlobalId, protocol::wl_surface::WlSurface},
    },
    utils::{Logical, Physical, Point, Rectangle, Size, SERIAL_COUNTER},
    wayland::{
        compositor::{with_surface_tree_downward, TraversalAction},
        fractional_scale::with_fractional_scale,
    },
};

use crate::{
    backend::{by_preference, share_out, Surface},
    displays::{arrangement, fit_scale, Choice},
    desks::{Desks, Parked},
    remote::Mirror,
    spring::{Frame, Spring},
    state::Larkspur,
    window::Window,
    windows::{clamp_size, request_size, state, Away, Mode as WindowMode},
    wallpaper::Wallpaper,
};

/// How often a screen is drawn that nobody can see.
pub const UNSEEN: Duration = Duration::from_millis(100);

pub enum Target {
    Display {
        surface: Surface,
        crtc: crtc::Handle,
        /// It can wait for a picture instead of refreshing at a fixed rate.
        adaptive: bool,
    },
    /// Exists in memory only. The remote desktop can still show it.
    Virtual { texture: Option<GlesTexture>, stand_in: bool },
}

pub struct Screen {
    /// Never used twice.
    pub id: u32,
    pub name: String,
    /// The same monitor has the same identity, whichever socket it is in.
    pub identity: String,
    pub output: Output,
    pub is_internal: bool,
    /// What it can show, and what is best for it unless the user disagrees.
    pub modes: Vec<control::Mode>,
    pub natural: (Option<control::Mode>, f64),
    /// None while it shows the same as another: then apps do not see it.
    global: Option<GlobalId>,
    pub target: Target,
    /// Its colours can be made warmer, by the curves of the display.
    pub warms: bool,
    pub tracker: OutputDamageTracker,
    pub wallpaper: Wallpaper,
    pub mirrors: Vec<Mirror>,
    /// Something changed on it since the last frame was drawn.
    pub needs_redraw: bool,
    /// A frame is on its way to the display; wait for it before drawing again.
    pub frame_pending: bool,
    pub last_frame: Instant,
    /// How much of the menu bar shows: 0 beside a full-screen window.
    pub bar: Spring,
    /// The same for the Dock, where there is one.
    pub dock: Spring,
    /// Space that the Dock takes at the left, right and bottom.
    pub dock_room: [i32; 3],
    pub desks: Desks,
}

impl Screen {
    /// What it had on a GPU that was reset.
    pub fn forget_graphics(&mut self) {
        self.wallpaper = Wallpaper::default();
        self.mirrors.clear();
        self.tracker = OutputDamageTracker::from_output(&self.output);
        if let Target::Virtual { texture, .. } = &mut self.target {
            *texture = None;
        }
    }

    /// The mode that the user chose, or else its own.
    pub fn mode_for(&self, choice: &Choice) -> Option<control::Mode> {
        chosen_mode(&self.modes, choice).or(self.natural.0)
    }

    pub fn scale(&self) -> f64 {
        self.output.current_scale().fractional_scale()
    }

    /// As one looks at it, turned as the user wants.
    pub fn pixels(&self) -> Size<i32, Physical> {
        self.output.current_transform().transform_size(self.buffer_pixels())
    }

    /// As the display has them, whichever way it is turned.
    pub fn buffer_pixels(&self) -> Size<i32, Physical> {
        self.output.current_mode().map(|m| m.size).unwrap_or_default()
    }

    /// Everything is drawn anew, as after turning it.
    pub fn reset_buffers(&mut self) {
        match &mut self.target {
            Target::Display { surface, .. } => surface.reset_buffers(),
            Target::Virtual { texture, .. } => *texture = None,
        }
        self.tracker = OutputDamageTracker::from_output(&self.output);
        self.wallpaper = Wallpaper::default();
        self.needs_redraw = true;
    }

    /// Time between two refreshes.
    pub fn period(&self) -> Duration {
        let refresh = self.output.current_mode().map_or(60_000, |m| m.refresh.max(1));
        Duration::from_secs_f64(1000.0 / refresh as f64)
    }

    pub fn is_unseen(&self, last_capture: Option<Instant>) -> bool {
        matches!(self.target, Target::Virtual { stand_in: true, .. })
            && last_capture.is_none_or(|at| at.elapsed() > Duration::from_secs(2))
    }
}

/// The refresh rate may be off by a little, as drivers round it differently.
fn chosen_mode(modes: &[control::Mode], choice: &Choice) -> Option<control::Mode> {
    let [width, height, refresh] = choice.mode?;
    let same = modes.iter().filter(|m| (u32::from(m.size().0), u32::from(m.size().1)) == (width, height));
    let off = |m: &&control::Mode| (Mode::from(**m).refresh - refresh as i32).abs();
    same.min_by_key(off).filter(|m| off(m) < 1000).copied()
}

/// A screen that should exist.
struct Wanted {
    name: String,
    identity: String,
    is_internal: bool,
    source: Source,
}

#[derive(Clone)]
enum Source {
    Connector(Box<connector::Info>),
    Virtual { size: (i32, i32), scale: f64, stand_in: bool },
}

#[derive(Default)]
pub struct Screens {
    all: Vec<Screen>,
    last_id: u32,
    /// Identities in the order in which they were first seen, which is the order
    /// on the desk: a screen that returns gets its old place back.
    known: Vec<String>,
    /// For tests: screens in memory, and real ones to act as if unplugged.
    pub extra: Vec<(String, (i32, i32), f64)>,
    pub unplugged: HashSet<String>,
    /// By identity, what those had that may return.
    pub parked: HashMap<String, Parked>,
}

impl std::ops::Deref for Screens {
    type Target = Vec<Screen>;
    fn deref(&self) -> &Vec<Screen> {
        &self.all
    }
}

impl std::ops::DerefMut for Screens {
    fn deref_mut(&mut self) -> &mut Vec<Screen> {
        &mut self.all
    }
}

impl Larkspur {
    // --- Which screen

    pub fn area(&self, screen: usize) -> Rectangle<i32, Logical> {
        self.screens.get(screen).and_then(|s| self.space.output_geometry(&s.output)).unwrap_or_default()
    }

    /// The main screen, which has the Dock.
    pub fn screen(&self) -> Rectangle<i32, Logical> {
        self.area(0)
    }

    /// The screen at a point, or the nearest one.
    pub fn screen_at(&self, at: Point<f64, Logical>) -> usize {
        let distance = |i: &usize| {
            let area = self.area(*i).to_f64();
            // One that shows another is not a place.
            if area.is_empty() {
                return f64::MAX;
            }
            if area.contains(at) {
                return -1.0;
            }
            let off = at - at.constrain(area);
            off.x.hypot(off.y)
        };
        (0..self.screens.len()).min_by(|a, b| distance(a).total_cmp(&distance(b))).unwrap_or(0)
    }

    /// The screen that shows most of a window, where it is or is going to be.
    pub fn screen_of(&self, window: &Window) -> usize {
        if self.is_minimized(window) {
            return 0;
        }
        let hidden = || {
            let (_, at) = self.hidden.iter().find(|(w, _)| w == window)?;
            Some(Rectangle::new(*at, window.geometry().size))
        };
        let goal = state(window).goal;
        let Some(frame) = goal.or_else(|| self.space.element_geometry(window)).or_else(hidden) else { return 0 };
        self.screen_for(frame)
    }

    fn screen_for(&self, frame: Rectangle<i32, Logical>) -> usize {
        let shared = |i: &usize| {
            let part = self.area(*i).intersection(frame).map_or((0, 0).into(), |r| r.size);
            i64::from(part.w) * i64::from(part.h)
        };
        // The first of equals.
        let best = (0..self.screens.len()).rev().max_by_key(shared).filter(|i| shared(i) > 0);
        best.unwrap_or_else(|| self.screen_at((frame.loc + frame.size.downscale(2).to_point()).to_f64()))
    }

    /// Where new windows open: beside the one in use, or else at the pointer.
    pub fn active_screen(&self) -> usize {
        match self.active_window().filter(|w| !self.is_minimized(w)) {
            Some(window) => self.screen_of(&window),
            None => self.screen_at(self.seat.get_pointer().unwrap().current_location()),
        }
    }

    /// Keeps the pointer on the screens, and lets it slide along their edges.
    pub fn keep_on_screen(&self, at: Point<f64, Logical>) -> Point<f64, Logical> {
        let mut area = self.area(self.screen_at(at)).to_f64();
        if area.contains(at) {
            return at;
        }
        // The far edges belong to the next screen, if there is one.
        area.size -= (0.02, 0.02).into();
        at.constrain(area)
    }

    /// Tells apps how sharp to draw when a window got to another screen.
    pub fn update_scales(&mut self) {
        self.update_layer_scales();
        for window in self.all_windows() {
            let scale = self.screens[self.screen_of(window)].scale();
            if state(window).scale.replace(scale) == Some(scale) {
                continue;
            }
            let surface = window.surface().wl_surface();
            set_scale(surface, scale);
            for (popup, _) in PopupManager::popups_for_surface(surface) {
                set_scale(popup.wl_surface(), scale);
            }
        }
    }

    /// The same for the menu bars.
    pub fn update_layer_scales(&self) {
        for screen in self.screens.iter() {
            for layer in layer_map_for_output(&screen.output).layers() {
                set_scale(layer.wl_surface(), screen.scale());
                for (popup, _) in PopupManager::popups_for_surface(layer.wl_surface()) {
                    set_scale(popup.wl_surface(), screen.scale());
                }
            }
        }
    }

    // --- Coming and going

    /// Compares the screens with what is plugged in.
    pub fn update_screens(&mut self) {
        if !self.backend.drm.is_active() {
            return;
        }
        let wanted = self.wanted_screens();
        let is_wanted = |s: &Screen| wanted.iter().any(|w| w.name == s.name && w.identity == s.identity);
        let is_there = |w: &Wanted| self.screens.iter().any(|s| w.name == s.name && w.identity == s.identity);
        if self.screens.iter().all(is_wanted) && wanted.iter().all(is_there) {
            return;
        }
        let places = self.remember_places();

        // Free the pipelines of old screens before new ones look for one.
        let (mut gone, mut lost) = (Vec::new(), Vec::new());
        for i in (0..self.screens.len()).rev() {
            if !is_wanted(&self.screens[i]) {
                let Screen { id, name, output, global, identity, desks, .. } = self.screens.remove(i);
                tracing::info!("screen {name} is gone");
                self.scene.materials.forget_screen(id);
                for window in self.all_windows() {
                    state(window).shadows.retain(|(screen, _), _| *screen != id);
                }
                gone.push((output, global));
                lost.push((identity, desks));
            }
        }
        let missing: Vec<_> = wanted.into_iter().filter(|w| !self.screens.iter().any(|s| w.name == s.name)).collect();
        let choices: Vec<_> = missing
            .iter()
            .map(|w| if let Source::Connector(c) = &w.source { self.backend.pipelines(c) } else { Vec::new() })
            .collect();
        let taken: Vec<_> = self
            .screens
            .iter()
            .filter_map(|s| if let Target::Display { crtc, .. } = &s.target { Some(*crtc) } else { None })
            .collect();
        for (wanted, crtc) in missing.into_iter().zip(share_out(&choices, &taken)) {
            let name = wanted.name.clone();
            if let Err(err) = self.add_screen(wanted, crtc) {
                tracing::error!("cannot use screen {name}: {err}");
            }
        }
        if self.screens.is_empty() {
            let stand_in = self.stand_in();
            if let Err(err) = self.add_screen(stand_in, None) {
                tracing::error!("cannot make a virtual screen: {err}");
            }
        }

        self.arrange();
        for (output, global) in gone {
            self.space.unmap_output(&output);
            if let Some(global) = global {
                self.retire(global);
            }
        }
        // First the desktops, as windows go back to them.
        (0..self.screens.len()).for_each(|i| self.return_desks(i));
        self.restore_places(places);
        self.keep_desks(lost);
        self.needs_redraw = true;
    }

    fn stand_in(&self) -> Wanted {
        Wanted {
            name: "Virtual".into(),
            identity: String::new(),
            is_internal: false,
            source: Source::Virtual { size: (1920, 1080), scale: 1.0, stand_in: true },
        }
    }

    fn wanted_screens(&self) -> Vec<Wanted> {
        let mut wanted = Vec::new();
        for connector in self.backend.connected() {
            let name = format!("{}-{}", connector.interface().as_str(), connector.interface_id());
            if self.screens.unplugged.contains(&name) {
                continue;
            }
            let monitor = self.backend.monitor(connector.handle());
            let identity = monitor.map_or_else(|| name.clone(), |m| format!("{} {} {}", m.make, m.model, m.serial));
            // Two of a kind may even share their serial number.
            let is_double = wanted.iter().any(|w: &Wanted| w.identity == identity);
            use connector::Interface as I;
            wanted.push(Wanted {
                identity: if is_double { format!("{identity} {name}") } else { identity },
                name,
                is_internal: matches!(connector.interface(), I::EmbeddedDisplayPort | I::LVDS | I::DSI),
                source: Source::Connector(Box::new(connector)),
            });
        }
        wanted.extend(self.screens.extra.iter().map(|(name, size, scale)| Wanted {
            name: name.clone(),
            identity: name.clone(),
            is_internal: false,
            source: Source::Virtual { size: *size, scale: *scale, stand_in: false },
        }));
        if wanted.is_empty() {
            wanted.push(self.stand_in());
        }
        wanted
    }

    fn add_screen(&mut self, wanted: Wanted, crtc: Option<crtc::Handle>) -> Result<(), Box<dyn std::error::Error>> {
        let Wanted { name, identity, is_internal, source } = wanted;
        let choice = self.displays.choice(&identity);
        let (mut modes, mut best) = (Vec::new(), None);
        let (target, mode, scale, millimetres, monitor) = match source {
            Source::Connector(connector) => {
                let crtc = crtc.ok_or("the GPU cannot drive this many")?;
                let (surface, mode) = self.backend.open(&connector, crtc, chosen_mode(connector.modes(), &choice))?;
                modes = by_preference(connector.modes());
                best = modes.first().copied();
                let adaptive = matches!(surface.vrr_supported(connector.handle()), Ok(VrrSupport::Supported));
                let size = connector.size().unwrap_or((0, 0));
                let scale = natural_scale(best.map_or(mode.size().0, |m| m.size().0), size.0);
                let monitor = self.backend.monitor(connector.handle()).unwrap_or_default();
                (Target::Display { surface, crtc, adaptive }, Mode::from(mode), scale, size, monitor)
            }
            Source::Virtual { size, scale, stand_in } => {
                let mode = Mode { size: size.into(), refresh: 60_000 };
                (Target::Virtual { texture: None, stand_in }, mode, scale, (0, 0), Default::default())
            }
        };
        let is_virtual = matches!(target, Target::Virtual { .. });
        let chosen = std::env::var("LARKSPUR_SCALE").ok().and_then(|s| s.parse().ok());
        let scale = chosen.filter(|s| (1.0..=4.0).contains(s) && !is_virtual).unwrap_or(scale);
        let natural = (best, fit_scale(scale));
        let scale = choice.scale.map_or(natural.1, fit_scale);
        let adaptive = matches!(target, Target::Display { adaptive: true, .. });
        tracing::info!(
            "screen {name} ({identity}): {}x{} at {:.2} Hz{}, drawn at {scale}x",
            mode.size.w, mode.size.h, mode.refresh as f64 / 1000.0, if adaptive { " or less" } else { "" },
        );

        let known = |text: String| if text.is_empty() { "Unknown".into() } else { text };
        let output = Output::new(
            name.clone(),
            PhysicalProperties {
                size: (millimetres.0 as i32, millimetres.1 as i32).into(),
                subpixel: Subpixel::Unknown,
                make: known(monitor.make),
                model: known(monitor.model),
            },
        );
        output.set_preferred(mode);
        output.change_current_state(Some(mode), Some(choice.transform()), Some(Scale::Fractional(scale)), Some((0, 0).into()));
        let global = Some(output.create_global::<Larkspur>(&self.display_handle));
        let warms = match &target {
            Target::Display { surface, crtc, .. } => {
                use smithay::reexports::drm::control::Device as _;
                surface.surface().get_crtc(*crtc).is_ok_and(|info| info.gamma_length() > 1)
            }
            Target::Virtual { .. } => false,
        };
        if !self.screens.known.contains(&identity) {
            // The one built into a laptop is the main one.
            let at = if is_internal { 0 } else { self.screens.known.len() };
            self.screens.known.insert(at, identity.clone());
        }
        self.screens.last_id += 1;
        let desks = Self::desks_for(&identity);
        let screen = Screen {
            id: self.screens.last_id,
            name,
            identity,
            tracker: OutputDamageTracker::from_output(&output),
            output,
            is_internal,
            modes,
            natural,
            global,
            target,
            warms,
            wallpaper: Wallpaper::default(),
            mirrors: Vec::new(),
            needs_redraw: true,
            frame_pending: false,
            last_frame: Instant::now(),
            bar: Spring::at(1.0),
            dock: Spring::at(0.0),
            dock_room: [0; 3],
            desks,
        };
        self.screens.push(screen);
        Ok(())
    }

    /// Puts the screens beside each other, as the user wants them.
    pub fn arrange(&mut self) {
        let known = self.screens.known.clone();
        let choices: HashMap<_, _> = self.screens.iter().map(|s| (s.id, self.displays.choice(&s.identity))).collect();
        let mirrors: HashSet<u32> = (0..self.screens.len()).filter(|i| self.mirror_source(*i).is_some()).map(|i| self.screens[i].id).collect();
        // Those that show another come last, and are no place of their own.
        self.screens.sort_by_key(|s| (mirrors.contains(&s.id), !choices[&s.id].main, known.iter().position(|k| *k == s.identity)));
        let shown = self.screens.len() - mirrors.len();
        let wanted: Vec<_> = self.screens[..shown].iter().map(|s| {
            let size = s.pixels().to_f64().to_logical(s.scale()).to_i32_ceil();
            (size, choices[&s.id].position.map(|[x, y]| (x, y).into()))
        }).collect();
        for (screen, at) in self.screens.iter().zip(arrangement(&wanted)) {
            screen.output.change_current_state(None, None, None, Some(at));
            self.space.map_output(&screen.output, at);
        }
        let mut retired = Vec::new();
        for (i, screen) in self.screens.iter_mut().enumerate() {
            if i >= shown {
                self.space.unmap_output(&screen.output);
                retired.extend(screen.global.take());
            } else if screen.global.is_none() {
                screen.global = Some(screen.output.create_global::<Larkspur>(&self.display_handle));
            }
        }
        retired.into_iter().for_each(|global| self.retire(global));
        self.apply_night_light();
    }

    /// The screen that this one shows the same as: one that is a place of its own.
    pub fn mirror_source(&self, i: usize) -> Option<usize> {
        let wants = |i: usize| self.displays.choice(&self.screens[i].identity).mirror;
        let source = wants(i)?;
        let s = self.screens.iter().position(|s| s.identity == source)?;
        (s != i && wants(s).is_none()).then_some(s)
    }

    /// Apps may still be about to use a screen that is gone, so it stays a while.
    fn retire(&mut self, global: GlobalId) {
        self.display_handle.disable_global::<Self>(global.clone());
        let timer = Timer::from_duration(Duration::from_secs(5));
        let _ = self.loop_handle.insert_source(timer, move |_, _, state| {
            state.display_handle.remove_global::<Self>(global.clone());
            TimeoutAction::Drop
        });
    }

    /// After another program had the display.
    pub fn reset_screens(&mut self) {
        for screen in self.screens.iter_mut() {
            if let Target::Display { surface, .. } = &mut screen.target {
                surface.reset_buffers();
            }
            screen.frame_pending = false;
        }
        self.forget_night_light();
        self.needs_redraw = true;
    }

    // --- What happens to the windows

    pub fn remember_places(&mut self) -> Places {
        // What the mouse is doing cannot go on.
        self.close_menu();
        let pointer = self.seat.get_pointer().unwrap();
        if pointer.is_grabbed() {
            let time = self.start_time.elapsed().as_millis() as u32;
            pointer.unset_grab(self, SERIAL_COUNTER.next_serial(), time);
        }
        let at = pointer.current_location();
        let place = |i: usize| (self.screens[i].identity.clone(), self.area(i).loc);
        let is_empty = self.screens.is_empty();
        let pointer = (!is_empty).then(|| (place(self.screen_at(at)), at));
        let windows: Vec<Window> = self.all_windows().cloned().collect();
        let windows = windows.into_iter().filter(|_| !is_empty).map(|window| {
            // The window, not its picture in the Dock.
            let home = state(&window).home;
            let screen = match home {
                Some(home) => self.screen_for(Rectangle::new(home, window.geometry().size)),
                None => self.screen_of(&window),
            };
            (window, place(screen))
        });
        Places { pointer, windows: windows.collect() }
    }

    pub fn restore_places(&mut self, places: Places) {
        let find = |data: &Self, identity: &str| data.screens.iter().position(|s| s.identity == identity);
        for (window, (identity, origin)) in places.windows {
            let away = state(&window).away.clone();
            let returns = away.as_ref().and_then(|away| find(self, &away.identity));
            if let (Some(screen), Some(away)) = (returns, away) {
                {
                    let mut st = state(&window);
                    st.away = None;
                    st.desk = away.desk.or(st.desk);
                }
                self.settle(&window, screen, |_| away.frame, false);
            } else if let Some(screen) = find(self, &identity) {
                if self.area(screen).loc != origin {
                    self.settle(&window, screen, |r| Rectangle::new(r.loc - origin, r.size), false);
                }
            } else {
                let frame = self.frame_at_rest(&window);
                // A virtual screen never returns.
                if !identity.is_empty() && state(&window).away.is_none() {
                    let frame = Rectangle::new(frame.loc - origin, frame.size);
                    state(&window).away = Some(Away { identity, frame, desk: None });
                }
                self.settle(&window, 0, |r| Rectangle::new(r.loc - origin, r.size), true);
            }
        }
        if let Some(((identity, origin), at)) = places.pointer {
            let screen = find(self, &identity).unwrap_or(0);
            let to = at - origin.to_f64() + self.area(screen).loc.to_f64();
            self.pointer_moved(to, self.start_time.elapsed().as_millis() as u32);
        } else if !self.screens.is_empty() {
            let area = self.area(0).to_f64();
            let middle = area.loc + Point::from((area.size.w / 2.0, area.size.h / 2.0));
            self.pointer_moved(middle, self.start_time.elapsed().as_millis() as u32);
        }
        self.refit_zoomed();
        self.pointer_stale = true;
    }

    /// Where a window is or belongs, with its size when neither zoomed nor
    /// full-screen.
    fn frame_at_rest(&self, window: &Window) -> Rectangle<i32, Logical> {
        let st = state(window);
        let now = || self.place_of(window);
        let home = st.home.map(|home| Rectangle::new(home, window.geometry().size));
        st.normal.or(home).or(st.goal).or_else(now).unwrap_or_default()
    }

    /// Puts a window on a screen. `place` turns where it was into a place on
    /// that screen. If it must `fit`, it moves and shrinks as much as needed.
    pub fn settle(
        &mut self,
        window: &Window,
        screen: usize,
        place: impl FnOnce(Rectangle<i32, Logical>) -> Rectangle<i32, Logical>,
        fit: bool,
    ) {
        let usable = self.usable_area(screen);
        let mut new = place(self.frame_at_rest(window));
        if fit {
            let size = Size::from((new.size.w.min(usable.size.w), new.size.h.min(usable.size.h)));
            if size != new.size {
                new.size = clamp_size(window, size);
            }
            let room = usable.size - new.size;
            new.loc = (new.loc.x.clamp(0, room.w.max(0)), new.loc.y.clamp(0, room.h.max(0))).into();
        }
        new.loc += usable.loc;
        let mode = {
            let mut st = state(window);
            // Animations would cross screens that are not there any more. In the
            // Dock, though, its picture is all there is of a window.
            if st.home.is_none() {
                st.visual = None;
            }
            (st.shown, st.next_shown, st.goal, st.anchor) = (None, None, None, None);
            st.dissolve = None;
            if st.home.is_none() {
                st.genie = None;
            }
            if st.normal.is_some() {
                st.normal = Some(new);
            }
            if st.home.is_some() {
                st.home = Some(new.loc);
            }
            st.mode
        };
        if let Some((_, at)) = self.hidden.iter_mut().find(|(w, _)| w == window) {
            *at = new.loc;
        }
        let to = match mode {
            WindowMode::Fullscreen => self.area(screen),
            WindowMode::Zoomed if state(window).fits_screen => usable,
            _ => new,
        };
        if self.is_shown(window) {
            self.relocate(window, to.loc);
        }
        if !window.geometry().is_empty() && to.size != window.geometry().size {
            request_size(window, to.size);
        }
    }
}

/// Where things were before the screens changed: on which, and where that lay.
pub struct Places {
    pointer: Option<((String, Point<i32, Logical>), Point<f64, Logical>)>,
    windows: Vec<(Window, (String, Point<i32, Logical>))>,
}

/// One screen while it is being drawn.
#[derive(Clone, Copy)]
pub struct View {
    pub screen: u32,
    pub area: Frame,
    pub scale: f64,
    pub pixels: Size<i32, Physical>,
}

impl View {
    /// The same screen when everything on it is moved to the right, by whole
    /// pixels so that nothing changes its size on the way.
    pub fn moved(&self, offset: f64) -> Self {
        let mut view = *self;
        view.area.loc.x -= (offset * self.scale).round() / self.scale;
        view
    }

    pub fn point(&self, at: Point<f64, Logical>) -> Point<f64, Physical> {
        (at - self.area.loc).to_physical(self.scale)
    }

    /// Rounds the edges to whole pixels, so moving windows do not wobble.
    pub fn rect(&self, r: Frame) -> Rectangle<i32, Physical> {
        let (from, to) = (self.point(r.loc).to_i32_round::<i32>(), self.point(r.loc + r.size).to_i32_round::<i32>());
        Rectangle::new(from, ((to.x - from.x).max(1), (to.y - from.y).max(1)).into())
    }
}

pub fn set_scale(surface: &WlSurface, scale: f64) {
    with_surface_tree_downward(
        surface,
        (),
        |_, _, _| TraversalAction::DoChildren(()),
        |_, states, _| with_fractional_scale(states, |s| s.set_preferred_scale(scale)),
        |_, _, _| true,
    );
}

/// Pixels per point that make text a readable size on this screen.
fn natural_scale(pixels: u16, millimetres: u32) -> f64 {
    // Virtual machines and projectors often report nonsense.
    if !(150..=1500).contains(&millimetres) {
        return 1.0;
    }
    match pixels as f64 / (millimetres as f64 / 25.4) {
        dpi if dpi >= 180.0 => 2.0,
        dpi if dpi >= 135.0 => 1.5,
        _ => 1.0,
    }
}
