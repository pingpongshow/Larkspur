//! Windows and menus on the move, as pictures of them.
//!
//! A picture is taken when the motion starts. So it stays smooth however busy the
//! app is, and what has closed can still fade away.

use std::{collections::HashMap, sync::LazyLock, time::{Duration, Instant}};

use smithay::{
    backend::renderer::{
        element::{Element, Id, RenderElement},
        gles::{GlesError, GlesFrame, GlesRenderer, GlesTexProgram, GlesTexture, Uniform},
        utils::{CommitCounter, OpaqueRegions},
        Texture,
    },
    desktop::{find_popup_root_surface, get_popup_toplevel_coords, PopupKind},
    reexports::wayland_server::{backend::ObjectId, protocol::wl_surface::WlSurface},
    utils::{Buffer, Logical, Physical, Point, Rectangle, Scale, Size, Transform},
    wayland::{
        compositor::{with_states, BufferAssignment, SurfaceAttributes},
        shell::xdg::XdgPopupSurfaceData,
    },
};

use crate::{
    elements::ShaderElement,
    material::{Key, Look},
    protocols::shell::larkspur_shell_v1::Edge,
    rules::is_sheet,
    screens::View,
    spring::{Frame, Spring, SpringRect},
    state::Larkspur,
    window::Window,
    windows::{state, Mode},
};

/// The user wants as little motion as possible: things fade instead. Until the
/// settings service exists, a variable says so.
pub static CALM: LazyLock<bool> = LazyLock::new(|| std::env::var("LARKSPUR_REDUCE_MOTION").is_ok_and(|v| v == "1"));

/// How long a window takes into the Dock, in seconds, and with Shift held down.
const GENIE: f64 = 0.46;
const SLOWLY: f64 = 8.0;
/// Springs take roughly this long.
const FADE_OUT: f64 = 0.2;
const FLY_BACK: f64 = 0.4;
/// How long an app may take to draw itself for the full screen, before what it
/// has so far is shown.
const PATIENCE: Duration = Duration::from_millis(500);

/// A picture of a window, menu or the like as it was at one moment.
#[derive(Clone)]
pub struct Still {
    pub texture: GlesTexture,
    pub pixels: Size<i32, Physical>,
    /// What it shows, seen from the top left of the window, in points. Some apps
    /// draw around their window.
    pub covers: Frame,
    /// The size of the window itself.
    pub size: Size<f64, Logical>,
    /// Blurred areas, which are not in the picture.
    pub sheets: Vec<StillSheet>,
    /// Corner radius and reach, if it casts one.
    pub shadow: Option<[f32; 2]>,
}

#[derive(Clone)]
pub struct StillSheet {
    pub key: Key,
    /// In pixels of the picture.
    pub shape: Rectangle<i32, Physical>,
    pub visible: Rectangle<i32, Physical>,
    pub corners: [f64; 4],
    pub look: Look,
    pub unit: f64,
}

impl Still {
    /// Where all of it goes if the window is drawn in `frame`.
    pub fn around(&self, frame: Frame) -> Frame {
        let (x, y) = (frame.size.w / self.size.w.max(1.0), frame.size.h / self.size.h.max(1.0));
        let Frame { loc, size } = self.covers;
        Frame::new(frame.loc + Point::from((loc.x * x, loc.y * y)), (size.w * x, size.h * y).into())
    }
}

/// By screen, and for menus also by surface, as for windows.
pub type Shadows = HashMap<(u32, Option<ObjectId>), ShaderElement>;

/// What is left of something that closed, for a moment.
pub struct Ghost {
    pub id: Id,
    pub commit: CommitCounter,
    pub still: Still,
    pub frame: SpringRect,
    pub opacity: Spring,
    pub level: Level,
    /// How strong the shadow is.
    pub emphasis: f32,
    pub shadows: Shadows,
    pace: f64,
    /// It only fades once it has arrived.
    travels: bool,
}

#[derive(Clone, PartialEq)]
pub enum Level {
    /// Below this window, or in front of all.
    Window(Option<Window>),
    Menu,
    Dragged,
}

impl Ghost {
    /// Returns whether there is still something to see.
    fn advance(&mut self, dt: f64) -> bool {
        self.frame.step(dt, self.pace);
        if !self.travels || self.frame.is_near(3.0) {
            self.travels = false;
            self.opacity.target = 0.0;
            self.opacity.step(dt, FADE_OUT);
            self.commit.increment();
        }
        self.opacity.value > 0.01
    }
}

/// A window between its place and the Dock.
pub struct Genie {
    pub id: Id,
    pub commit: CommitCounter,
    pub still: Still,
    /// 0 at home, 1 in the Dock.
    progress: f64,
    to_dock: bool,
    duration: f64,
    pub home: Frame,
    slot: SpringRect,
    edge: Edge,
    pub shadows: Shadows,
}

fn ease(x: f64) -> f64 {
    let x = x.clamp(0.0, 1.0);
    x * x * (3.0 - 2.0 * x)
}

/// How far the sides are bent, the near end has come, and the far end.
fn stages(progress: f64) -> [f64; 3] {
    [ease(progress / 0.42), ease(progress / 0.55), ease((progress - 0.26) / 0.74)]
}

impl Genie {
    /// Roughly where it is, for the mouse and for an animation that takes over.
    pub fn frame(&self) -> Frame {
        let [bend, near, far] = stages(self.progress);
        let (from, to) = (self.home, self.slot.rect());
        let mix = |a: f64, b: f64, t: f64| a + (b - a) * t;
        let middle = (near + far) / 2.0;
        let (across, along) = (bend * middle, middle);
        let (x, y) = if matches!(self.edge, Edge::Left | Edge::Right) { (along, across) } else { (across, along) };
        Frame::new(
            (mix(from.loc.x, to.loc.x, x), mix(from.loc.y, to.loc.y, y)).into(),
            (mix(from.size.w, to.size.w, x), mix(from.size.h, to.size.h, y)).into(),
        )
    }

    /// Returns whether it is still on its way.
    fn advance(&mut self, dt: f64, slot: Option<Frame>) -> bool {
        let step = dt / self.duration;
        self.progress = (self.progress + if self.to_dock { step } else { -step }).clamp(0.0, 1.0);
        if let Some(slot) = slot {
            self.slot.aim(slot);
        }
        // The Dock makes room for it meanwhile.
        self.slot.step(dt, 0.16);
        self.commit.increment();
        if self.to_dock { self.progress < 1.0 } else { self.progress > 0.0 }
    }

    /// The shadow goes as soon as the window loses its shape.
    pub fn shadow(&self) -> f32 {
        (1.0 - self.progress * 14.0).max(0.0) as f32
    }

    pub fn element(&self, view: View, program: &GlesTexProgram) -> Warp {
        let (window, slot) = (view.rect(self.home), view.rect(self.slot.rect()));
        let mut area = window.merge(slot);
        // Room for soft edges.
        area.loc -= Point::from((1, 1));
        area.size += Size::from((2, 2));
        let side = match self.edge {
            Edge::Right => 1,
            Edge::Left => 2,
            _ => 0,
        };
        let turned = |r: Rectangle<i32, Physical>| {
            let (x, y) = ((r.loc.x - area.loc.x) as f32, (r.loc.y - area.loc.y) as f32);
            let (w, h) = (r.size.w as f32, r.size.h as f32);
            match side {
                0 => [x, x + w, y, y + h],
                1 => [y, y + h, x, x + w],
                _ => [y, y + h, area.size.w as f32 - x - w, area.size.w as f32 - x],
            }
        };
        let covers = self.still.covers;
        let (w, h) = (covers.size.w.max(1.0), covers.size.h.max(1.0));
        let crop = [-covers.loc.x / w, -covers.loc.y / h, self.still.size.w / w, self.still.size.h / h].map(|v| v as f32);
        let pixels = [crop[2] * self.still.pixels.w as f32, crop[3] * self.still.pixels.h as f32];
        Warp {
            id: self.id.clone(),
            commit: self.commit,
            texture: self.still.texture.clone(),
            program: program.clone(),
            area,
            window: turned(window),
            slot: turned(slot),
            stage: stages(self.progress).map(|v| v as f32),
            crop,
            pixels: if side == 0 { pixels } else { [pixels[1], pixels[0]] },
            side,
        }
    }
}

/// A window goes from what it showed before to what its app draws for the new
/// size, while it grows or shrinks.
pub struct Dissolve {
    pub id: Id,
    pub commit: CommitCounter,
    pub still: Still,
    pub opacity: Spring,
    /// Where it stays, if it does not go along.
    pub place: Option<Frame>,
    since: Instant,
    /// The app has drawn itself.
    pub is_ready: bool,
}

impl Dissolve {
    pub fn new(still: Still, place: Option<Frame>) -> Self {
        Self {
            id: Id::new(),
            commit: CommitCounter::default(),
            still,
            opacity: Spring::at(1.0),
            place,
            since: Instant::now(),
            is_ready: false,
        }
    }
    pub fn advance(&mut self, dt: f64, fits: bool) -> bool {
        if !self.is_ready && (fits || self.since.elapsed() > PATIENCE) {
            self.is_ready = true;
            self.opacity.target = 0.0;
        }
        if self.is_ready {
            self.opacity.step(dt, 0.3);
            self.commit.increment();
        }
        self.opacity.value > 0.01
    }
}

/// A picture bent on its way to the Dock.
pub struct Warp {
    id: Id,
    commit: CommitCounter,
    texture: GlesTexture,
    program: GlesTexProgram,
    area: Rectangle<i32, Physical>,
    window: [f32; 4],
    slot: [f32; 4],
    stage: [f32; 3],
    crop: [f32; 4],
    pixels: [f32; 2],
    side: u8,
}

impl Warp {
    pub fn uniforms(&self) -> Vec<Uniform<'static>> {
        vec![
            Uniform::new("area", [self.area.size.w as f32, self.area.size.h as f32, self.side as f32]),
            Uniform::new("window", self.window),
            Uniform::new("slot", self.slot),
            Uniform::new("stage", self.stage),
            Uniform::new("crop", self.crop),
            Uniform::new("pixels", self.pixels),
        ]
    }
}

impl Element for Warp {
    fn id(&self) -> &Id {
        &self.id
    }
    fn current_commit(&self) -> CommitCounter {
        self.commit
    }
    fn src(&self) -> Rectangle<f64, Buffer> {
        Rectangle::from_size(self.texture.size().to_f64())
    }
    fn geometry(&self, _: Scale<f64>) -> Rectangle<i32, Physical> {
        self.area
    }
    fn opaque_regions(&self, _: Scale<f64>) -> OpaqueRegions<i32, Physical> {
        OpaqueRegions::default()
    }
}

impl RenderElement<GlesRenderer> for Warp {
    fn draw(
        &self,
        frame: &mut GlesFrame<'_, '_>,
        src: Rectangle<f64, Buffer>,
        dst: Rectangle<i32, Physical>,
        damage: &[Rectangle<i32, Physical>],
        _: &[Rectangle<i32, Physical>],
    ) -> Result<(), GlesError> {
        frame.render_texture_from_to(
            &self.texture, src, dst, damage, &[], Transform::Normal, 1.0, Some(&self.program), &self.uniforms(),
        )
    }
}

/// A frame made smaller around its middle.
fn shrunk(frame: Frame, factor: f64) -> Frame {
    let by = (1.0 - factor) / 2.0;
    Frame::new(
        frame.loc + Point::from((frame.size.w * by, frame.size.h * by)),
        (frame.size.w * factor, frame.size.h * factor).into(),
    )
}

/// Sheets come out of the title bar of their window.
fn sheet_start(frame: Frame) -> Frame {
    let (dx, dy) = (frame.size.w * 0.06, frame.size.h * 0.06);
    Frame::new(frame.loc + Point::from((dx, 0.0)), (frame.size.w - 2.0 * dx, frame.size.h - 2.0 * dy).into())
}

impl Larkspur {
    /// Returns whether anything is still to be seen.
    pub fn advance_ghosts(&mut self, dt: f64) -> bool {
        self.ghosts.retain_mut(|ghost| ghost.advance(dt));
        !self.ghosts.is_empty()
    }

    pub fn forget_motion(&mut self) {
        self.ghosts.clear();
        let windows: Vec<_> = self.all_windows().cloned().collect();
        for window in windows {
            let docked = self.is_minimized(&window);
            let mut st = state(&window);
            st.dissolve = None;
            if st.genie.take().is_some() {
                st.visual = st.slot.filter(|_| docked).map(SpringRect::at);
            }
        }
    }

    // --- Opening and closing

    /// Lets a new window grow into place.
    pub fn appear(&mut self, window: &Window) {
        let Some(frame) = self.space.element_geometry(window).filter(|f| !f.is_empty()) else { return };
        let frame = frame.to_f64();
        let from = match is_sheet(window) {
            _ if *CALM => None,
            true => Some(sheet_start(frame)),
            false if crate::rules::is_panel(window) => None,
            false => Some(shrunk(frame, 0.94)),
        };
        let mut st = state(window);
        if st.mode == Mode::Normal && st.goal.is_none() {
            st.visual = from.map(SpringRect::at);
            st.pace = 0.3;
        }
        st.opacity = Spring::at(0.0);
        st.opacity.target = 1.0;
        self.needs_redraw = true;
    }

    /// The window is closing; what it showed last fades away.
    pub fn disappear(&mut self, window: &Window) {
        if self.is_minimized(window) || !self.is_shown(window) || state(window).genie.is_some() {
            return;
        }
        let frame = self.overview_look(window).map(|(frame, _)| frame).or_else(|| self.drawn_frame(window));
        let Some(frame) = frame else { return };
        let Some(still) = self.picture(window, false) else { return };
        let above = self.space.elements().skip_while(|w| *w != window).nth(1).cloned();
        // Those that were below it stay below the same.
        for ghost in self.ghosts.iter_mut().filter(|g| g.level == Level::Window(Some(window.clone()))) {
            ghost.level = Level::Window(above.clone());
        }
        let (opacity, emphasis) = { let st = state(window); (st.opacity.value, st.emphasis.value as f32) };
        let to = match is_sheet(window) {
            _ if *CALM => frame,
            true => sheet_start(frame),
            false => shrunk(frame, 0.96),
        };
        self.leave_ghost(still, (frame, to), opacity, emphasis, Level::Window(above), FADE_OUT, false);
    }

    #[allow(clippy::too_many_arguments)]
    fn leave_ghost(
        &mut self, still: Still, (from, to): (Frame, Frame), opacity: f64, emphasis: f32, level: Level, pace: f64, travels: bool,
    ) {
        let mut frame = SpringRect::at(from);
        frame.aim(to);
        self.ghosts.push(Ghost {
            id: Id::new(),
            commit: CommitCounter::default(),
            still,
            frame,
            opacity: Spring::at(opacity),
            level,
            emphasis,
            shadows: HashMap::new(),
            pace,
            travels,
        });
        self.needs_redraw = true;
    }

    /// Before a commit takes effect: the app may take away the picture of a
    /// window or menu, and only then close it.
    pub fn before_commit(&mut self, surface: &WlSurface) {
        let is_removed = with_states(surface, |states| {
            matches!(states.cached_state.get::<SurfaceAttributes>().current().buffer, Some(BufferAssignment::Removed))
        });
        if !is_removed {
            return;
        }
        if let Some(window) = self.window_for(surface) {
            self.disappear(&window);
        } else if let Some(popup @ PopupKind::Xdg(_)) = self.popups.find_popup(surface) {
            self.menu_disappears(&popup);
        }
    }

    pub fn menu_disappears(&mut self, popup: &PopupKind) {
        let PopupKind::Xdg(surface) = popup else { return };
        let Ok(root) = find_popup_root_surface(popup) else { return };
        let window = self.window_for(&root);
        let place = match &window {
            Some(window) => self.space.element_geometry(window).map(|frame| frame.loc + Point::from((0, window.bar()))),
            None => self.layer_place(&root),
        };
        let Some(place) = place else { return };
        let own = with_states(surface.wl_surface(), |states| {
            states.data_map.get::<XdgPopupSurfaceData>().map(|data| data.lock().unwrap().current.geometry.loc)
        });
        let at = (place + get_popup_toplevel_coords(popup) + own.unwrap_or_default()).to_f64();
        let screen = self.screen_at(at);
        let Some(still) = self.picture_of_menu(popup, screen) else { return };
        let frame = Frame::new(at, still.size);
        self.leave_ghost(still, (frame, frame), 1.0, 1.0, Level::Menu, FADE_OUT, false);
    }

    /// One menu follows another at once, as along the menu bar.
    pub fn menu_appears(&mut self) {
        self.ghosts.retain(|ghost| ghost.level != Level::Menu);
    }

    /// Nothing took what was dragged: its picture returns to where it came from.
    pub fn fly_back(&mut self, icon: &WlSurface, offset: Point<f64, Logical>, start: Point<f64, Logical>) {
        let at = self.seat.get_pointer().unwrap().current_location();
        let Some(still) = self.picture_of_surface(icon, self.screen_at(at)) else { return };
        let (from, to) = (Frame::new(at + offset, still.size), Frame::new(start + offset, still.size));
        let to = if *CALM { from } else { to };
        self.leave_ghost(still, (from, to), 1.0, 0.0, Level::Dragged, FLY_BACK, true);
    }

    // --- The Dock

    /// Whether windows go into the Dock like a genie. They shrink if the user
    /// prefers that, or onto our own shelf.
    pub fn has_genie(&self) -> bool {
        !self.shell.dock.is_missing() && !self.shell.dock.scales
    }

    /// Sends a window that was minimized or restored on its way. `still` is how it
    /// looked, and `home` where it was or will be.
    pub fn send_genie(&mut self, window: &Window, still: Option<Still>, home: Frame, to_dock: bool) {
        let index = self.shelf.iter().position(|w| w == window);
        let slot = index.map(|i| self.slots()[i]).or(state(window).slot);
        let is_slow = self.seat.get_keyboard().unwrap().modifier_state().shift;
        let edge = self.shell.dock.edge();
        let mut st = state(window);
        (st.shown, st.next_shown) = (None, None);
        st.docked = false;
        if let Some(genie) = st.genie.as_mut().filter(|_| !*CALM) {
            // It turns around.
            genie.to_dock = to_dock;
            if !to_dock {
                genie.home = home;
            }
            return;
        }
        let Some((still, slot)) = still.zip(slot) else { return st.arrive(to_dock, slot) };
        if *CALM {
            st.arrive(to_dock, Some(slot));
            if to_dock {
                drop(st);
                return self.leave_ghost(still, (home, home), 1.0, 1.0, Level::Window(None), FADE_OUT, false);
            }
            st.opacity = Spring::at(0.0);
            st.opacity.target = 1.0;
            return;
        }
        st.visual = None;
        st.genie = Some(Genie {
            id: Id::new(),
            commit: CommitCounter::default(),
            still,
            progress: if to_dock { 0.0 } else { 1.0 },
            to_dock,
            duration: if is_slow { GENIE * SLOWLY } else { GENIE },
            home,
            slot: SpringRect::at(slot),
            edge,
            shadows: HashMap::new(),
        });
        self.needs_redraw = true;
    }
}

impl crate::windows::WindowState {
    /// Moves a genie on. Returns whether there is one that is still on its way.
    pub fn advance_genie(&mut self, dt: f64, slot: Option<Frame>) -> bool {
        let Some(genie) = &mut self.genie else { return false };
        if genie.advance(dt, slot) {
            self.slot = slot.or(self.slot);
            return true;
        }
        let to_dock = genie.to_dock;
        let home = genie.home;
        self.genie = None;
        self.arrive(to_dock, slot);
        if !to_dock && self.goal.is_some() {
            self.visual = Some(SpringRect::at(home));
            self.shown = Some(home.loc);
        }
        false
    }

    fn arrive(&mut self, to_dock: bool, slot: Option<Frame>) {
        self.visual = slot.filter(|_| to_dock).map(SpringRect::at);
        self.docked = to_dock;
        self.slot = slot.filter(|_| to_dock);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_genie_starts_and_ends_exactly() {
        assert_eq!(stages(0.0), [0.0; 3]);
        assert_eq!(stages(1.0), [1.0; 3]);
        let mut last = [0.0; 3];
        for i in 0..=200 {
            let now = stages(i as f64 / 200.0);
            // Nothing goes back, and the near end stays ahead of the far one.
            assert!(now.iter().zip(last).all(|(now, last)| *now >= last) && now[1] >= now[2], "{i}: {now:?}");
            // Nor does anything jump.
            assert!(now.iter().zip(last).all(|(now, last)| now - last < 0.03), "{i}");
            last = now;
        }
    }

    #[test]
    fn smaller_around_the_middle() {
        let frame = Frame::new((100.0, 50.0).into(), (200.0, 100.0).into());
        assert_eq!(shrunk(frame, 0.5), Frame::new((150.0, 75.0).into(), (100.0, 50.0).into()));
        let sheet = sheet_start(frame);
        assert_eq!((sheet.loc.y, sheet.loc.x + sheet.size.w / 2.0), (50.0, 200.0));
    }
}
