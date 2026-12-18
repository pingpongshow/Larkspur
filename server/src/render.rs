//! Draws the scene: cursor, windows with server-side shadows, wallpaper.

use std::{
    ops::Range,
    path::PathBuf,
    time::{Duration, Instant},
};

use calloop::timer::{TimeoutAction, Timer};
use smithay::{
    backend::{
        allocator::Fourcc,
        renderer::{
            damage::{Error as DamageError, OutputDamageTracker},
            element::{
                memory::MemoryRenderBufferRenderElement,
                solid::SolidColorRenderElement,
                surface::{render_elements_from_surface_tree, WaylandSurfaceRenderElement},
                Element, Id, Kind, RenderElement,
            },
            gles::{
                GlesError, GlesPixelProgram, GlesRenderer, GlesTarget, GlesTexProgram, GlesTexture, Uniform, UniformName,
                UniformType,
            },
            utils::{CommitCounter, RendererSurfaceStateUserData},
            Bind, ExportMem, Frame as _, Offscreen, Renderer,
        },
    },
    desktop::{
        layer_map_for_output,
        utils::{bbox_from_surface_tree, send_frames_surface_tree},
        PopupKind, PopupManager,
    },
    input::pointer::{CursorIcon, CursorImageStatus, CursorImageSurfaceData},
    reexports::{
        drm::control::crtc,
        wayland_server::{backend::ObjectId, protocol::wl_surface::WlSurface, Resource},
    },
    utils::{IsAlive, Logical, Physical, Point, Rectangle, Scale, Size, Transform},
    wayland::alpha_modifier::AlphaModifierSurfaceCachedState,
    wayland::compositor::{with_states, with_surface_tree_downward, SurfaceData, TraversalAction},
};

use crate::{
    capture::is_capture_surface,
    cursor::{self, Cursors},
    desks::Seen,
    elements::{Clip, ScaledSurface, ShaderElement},
    frame::{self, Picture},
    motion::{Ghost, Level, Shadows, Still, StillSheet, Warp},
    rules::is_sheet,
    material::{look, Key, MaterialElement, Materials, Sheet, SurfaceMaterials},
    overview::Places,
    protocols::material::larkspur_material_v1::{Appearance, Kind as Purpose},
    screens::{Screen, Target, View, UNSEEN},
    spring::Frame,
    state::Larkspur,
    window::Window,
    windows::{state, Mode},
};

/// Space around a window that its shadow may cover. Matches `shadow.frag`.
const SHADOW_MARGIN: f64 = 60.0;
const WINDOW_CORNER: f32 = 16.0;
/// Menus lie closer to what is below them, so their shadow is smaller.
const MENU_CORNER: f32 = 14.0;
const MENU_REACH: f32 = 0.45;

smithay::backend::renderer::element::render_elements! {
    pub SceneElement<=GlesRenderer>;
    Surface = WaylandSurfaceRenderElement<GlesRenderer>,
    Scaled = ScaledSurface,
    Shader = ShaderElement,
    Material = MaterialElement,
    Frame = Picture,
    Warp = Warp,
    Cursor = MemoryRenderBufferRenderElement<GlesRenderer>,
    Shade = SolidColorRenderElement,
}

pub struct Scene {
    shadow: GlesPixelProgram,
    minify: GlesTexProgram,
    rounded: GlesTexProgram,
    warp: GlesTexProgram,
    pub materials: Materials,
    cursors: Cursors,
    started: Instant,
}

impl Scene {
    pub fn new(renderer: &mut GlesRenderer) -> Result<Self, GlesError> {
        let params = [UniformName::new("params", UniformType::_4f)];
        let mut compile = |source: &str| renderer.compile_custom_pixel_shader(source, &params);
        let shadow = compile(include_str!("shadow.frag"))?;
        let mut scene = Self {
            shadow,
            minify: renderer.compile_custom_texture_shader(
                include_str!("minify.frag"),
                &[UniformName::new("pixel", UniformType::_2f), UniformName::new("taps", UniformType::_1f)],
            )?,
            rounded: renderer.compile_custom_texture_shader(
                include_str!("rounded.frag"),
                &[
                    UniformName::new("pixel", UniformType::_2f),
                    UniformName::new("taps", UniformType::_1f),
                    UniformName::new("to_window", UniformType::_4f),
                    UniformName::new("window", UniformType::_2f),
                    UniformName::new("shape", UniformType::_3f),
                    UniformName::new("edge", UniformType::_4f),
                ],
            )?,
            warp: renderer.compile_custom_texture_shader(
                include_str!("warp.frag"),
                &[
                    UniformName::new("area", UniformType::_3f),
                    UniformName::new("window", UniformType::_4f),
                    UniformName::new("slot", UniformType::_4f),
                    UniformName::new("stage", UniformType::_3f),
                    UniformName::new("crop", UniformType::_4f),
                    UniformName::new("pixels", UniformType::_2f),
                ],
            )?,
            materials: Materials::new(renderer)?,
            cursors: Cursors::default(),
            started: Instant::now(),
        };
        scene.warm_up(renderer)?;
        Ok(scene)
    }

    /// Draws a little with every shader. Drivers finish compiling one when it
    /// first draws to a kind of target, which can take longer than ten frames.
    /// Better now than in the middle of the first animation.
    fn warm_up(&mut self, renderer: &mut GlesRenderer) -> Result<(), GlesError> {
        let size = Size::<i32, Physical>::from((64, 64));
        let all = Rectangle::from_size(size);
        let material = self.materials.sample(renderer, size)?;
        let (picture_format, texture) = self.materials.format();
        let mut shadow = ShaderElement::new(self.shadow.clone(), false);
        let shadow = shadow.place(all, [0.5, 1.0, WINDOW_CORNER, 1.0]);
        let src = Rectangle::from_size((1.0, 1.0).into());
        let cut = [
            Uniform::new("pixel", [1.0f32 / 64.0; 2]),
            Uniform::new("taps", 1.0f32),
            Uniform::new("to_window", [64.0f32, 64.0, 0.0, 0.0]),
            Uniform::new("window", [64.0f32; 2]),
            Uniform::new("shape", [WINDOW_CORNER, 1.0, 0.0]),
            Uniform::new("edge", [0.0f32; 4]),
        ];
        let shrink = [Uniform::new("pixel", [1.0f32 / 64.0; 2]), Uniform::new("taps", 2.0f32)];

        let bend = [
            Uniform::new("area", [64.0f32, 64.0, 0.0]),
            Uniform::new("window", [0.0f32, 64.0, 0.0, 32.0]),
            Uniform::new("slot", [24.0f32, 40.0, 48.0, 64.0]),
            Uniform::new("stage", [0.5f32; 3]),
            Uniform::new("crop", [0.0f32, 0.0, 1.0, 1.0]),
            Uniform::new("pixels", [64.0f32; 2]),
        ];

        // Windows that nothing shines through have shaders of their own.
        let solid: GlesTexture = renderer.create_buffer(Fourcc::Xbgr8888, (1, 1).into())?;
        for format in [Fourcc::Argb8888, Fourcc::Abgr8888, Fourcc::Xbgr8888, picture_format] {
            let mut canvas: GlesTexture = renderer.create_buffer(format, (size.w, size.h).into())?;
            let mut target = renderer.bind(&mut canvas)?;
            let mut frame = renderer.render(&mut target, size, Transform::Normal)?;
            // With and without blending, which drivers treat as two shaders.
            for opaque in [&[][..], &[all][..]] {
                shadow.draw(&mut frame, shadow.src(), all, &[all], opaque)?;
                material.draw(&mut frame, material.src(), all, &[all], opaque)?;
                let programs = [(None, &[][..]), (Some(&self.minify), &shrink[..]), (Some(&self.rounded), &cut[..]), (Some(&self.warp), &bend[..])];
                for (program, uniforms) in programs {
                    for texture in [&texture, &solid] {
                        frame.render_texture_from_to(
                            texture, src, all, &[all], opaque, Transform::Normal, 1.0, program, uniforms,
                        )?;
                    }
                }
            }
            let _ = frame.finish()?;
        }
        renderer.with_context(|gl| unsafe { gl.Finish() })?;
        Ok(())
    }

    fn cursor(
        &mut self,
        renderer: &mut GlesRenderer,
        icon: CursorIcon,
        pos: Point<f64, Logical>,
        view: View,
    ) -> Result<SceneElement, GlesError> {
        let scale = view.scale;
        let phase = (self.started.elapsed().as_millis() / cursor::PHASE_TIME as u128) as usize;
        let (buffer, hot_spot) = self.cursors.get(icon, phase, scale);
        let at = view.point(pos - *hot_spot).to_i32_round::<i32>().to_f64();
        let size = Size::from((cursor::SIZE, cursor::SIZE));
        // All of the picture, which has more pixels than points on a sharp screen.
        let all = Rectangle::from_size(cursor::pixels(scale).to_f64());
        let element = MemoryRenderBufferRenderElement::from_buffer(
            renderer, at, buffer, None, Some(all), Some(size), Kind::Cursor,
        )?;
        Ok(element.into())
    }
}

/// How long the first picture may take.
pub const OPENING: Duration = Duration::from_secs(10);

impl Larkspur {
    /// Draws every screen that needs it and is done with its last frame.
    pub fn render_if_needed(&mut self) {
        if !self.backend.drm.is_active() || self.graphics_lost {
            return;
        }
        if self.is_opening() {
            return;
        }
        self.spread_redraw();
        if self.lock.is_dark {
            return;
        }
        for i in 0..self.screens.len() {
            if self.screens[i].needs_redraw && !self.screens[i].frame_pending {
                self.draw_screen(i);
            }
        }
    }

    fn is_opening(&mut self) -> bool {
        let Some(end) = self.opening else { return false };
        let is_ready = self.screens.iter().all(|screen| !screen.wallpaper.is_empty());
        if !is_ready && Instant::now() < end {
            return true;
        }
        self.opening = None;
        false
    }

    /// Any screen may show what has changed.
    fn spread_redraw(&mut self) {
        if std::mem::take(&mut self.needs_redraw) {
            self.screens.iter_mut().for_each(|s| s.needs_redraw = true);
        }
    }

    fn draw_screen(&mut self, i: usize) {
        let started = Instant::now();
        // After a pause, start the clock again so animations do not skip ahead.
        // Screens take turns to move things on, each up to its own moment.
        let period = self.screens[i].period();
        let dt = if self.animating { (started - self.last_tick).as_secs_f64().min(0.05) } else { period.as_secs_f64() };
        self.last_tick = started;
        self.animating = self.advance_windows(dt * self.tempo);
        self.needs_redraw |= self.animating;
        self.spread_redraw();
        self.screens[i].needs_redraw = self.animating;
        // Saving a picture for a test takes longer than drawing, and only tests do it.
        let is_photo = self.screenshot.as_ref().is_some_and(|(id, _)| *id == self.screens[i].id);
        let drawn = self.render(i);
        if matches!(drawn, Ok(true)) {
            // Those that show the same have something new too.
            for m in 0..self.screens.len() {
                if self.mirror_source(m) == Some(i) {
                    self.screens[m].needs_redraw = true;
                }
            }
        }
        let on_display = matches!(self.screens[i].target, Target::Display { .. });
        match drawn {
            Ok(true) if on_display => {
                self.screens[i].frame_pending = true;
                if !is_photo {
                    self.stats.drawn(started.elapsed());
                }
            }
            // Nothing visible changed, or there is no display, so no vblank will
            // arrive. Apps still expect to hear when to draw; pace it the same.
            Ok(changed) => {
                let unseen = self.screens[i].is_unseen(self.last_capture);
                let wait = if unseen { UNSEEN } else { period };
                self.finish_at(i, started + wait, changed);
            }
            Err(err) => {
                tracing::error!("frame failed on {}: {err}", self.screens[i].name);
                self.finish_at(i, started + Duration::from_millis(100), false);
                self.screens[i].needs_redraw = true;
            }
        }
        if self.backend.was_reset() {
            tracing::warn!("the GPU was reset");
            self.recover_graphics();
        }
    }

    /// Makes everything again that was on the GPU. Apps keep their pictures, or
    /// draw them again themselves if those were lost too.
    pub fn recover_graphics(&mut self) {
        let made = self.backend.start_over().and_then(|old| Ok((old, Scene::new(&mut self.backend.renderer)?)));
        let (old, scene) = match made {
            Ok(made) => made,
            Err(err) => {
                // It may still be starting up. Nothing is drawn until then.
                tracing::error!("cannot use the GPU yet: {err}");
                self.graphics_lost = true;
                let timer = Timer::from_duration(Duration::from_millis(500));
                let _ = self.loop_handle.insert_source(timer, |_, _, state| {
                    state.recover_graphics();
                    TimeoutAction::Drop
                });
                return;
            }
        };
        self.graphics_lost = false;
        self.scene = scene;
        self.shell.shadows.clear();
        self.forget_motion();
        self.overview.forget_graphics();
        for window in self.all_windows() {
            let mut st = state(window);
            st.shadows.clear();
            st.bars.clear();
        }
        for screen in self.screens.iter_mut() {
            screen.forget_graphics();
        }
        drop(old);
        self.reset_screens();
        tracing::info!("drawing again");
    }

    /// Returns whether there is a new picture. A display has then been sent it.
    fn render(&mut self, i: usize) -> Result<bool, Box<dyn std::error::Error>> {
        let source = self.mirror_source(i);
        let (elements, covered) = match source {
            // The same as another, in its own pixels.
            Some(s) => (self.build_scene_in(s, self.mirror_view(i, s))?.0, self.is_covered(s)),
            None => {
                let (elements, pointer, tools) = self.build_scene(i)?;
                self.fulfil_captures(i, &elements, pointer, tools);
                (elements, self.is_covered(i))
            }
        };
        let screen = &mut self.screens[i];
        let renderer = &mut self.backend.renderer;
        let photo = self.screenshot.take_if(|(id, _)| *id == screen.id).map(|(_, path)| path);
        let size = screen.buffer_pixels();
        let black = [0.0, 0.0, 0.0, 1.0];

        let (surface, adaptive) = match &mut screen.target {
            Target::Display { surface, adaptive, .. } => (surface, *adaptive),
            Target::Virtual { texture, .. } => {
                let age = if photo.is_some() || texture.is_none() { 0 } else { 1 };
                if texture.is_none() {
                    *texture = Some(renderer.create_buffer(Fourcc::Abgr8888, (size.w, size.h).into())?);
                }
                let mut target = renderer.bind(texture.as_mut().unwrap())?;
                let changed = screen.tracker.render_output(renderer, &mut target, age, &elements, black)?.damage.is_some();
                if let Some(path) = photo {
                    save_picture(renderer, &target, size, path)?;
                }
                return Ok(changed);
            }
        };
        // Games and videos look best when the screen waits for them. On the
        // desktop, some screens would flicker.
        if adaptive && surface.vrr_enabled() != covered {
            if let Err(err) = surface.use_vrr(covered) {
                tracing::warn!("cannot change how the screen refreshes: {err}");
            }
        }
        let (mut buffer, age) = surface.next_buffer()?;
        let mut target = renderer.bind(&mut buffer)?;
        let age = if photo.is_some() { 0 } else { age as usize };
        let result = screen.tracker.render_output(renderer, &mut target, age, &elements, black)?;
        let (sync, damage) = (result.sync.clone(), result.damage.cloned());
        if let Some(path) = photo {
            save_picture(renderer, &target, size, path)?;
        }
        drop(target);

        if damage.is_none() {
            return Ok(false);
        }
        surface.queue_buffer(Some(sync), damage, ())?;
        Ok(true)
    }

    /// Elements in front-to-back order, how many of them are the pointer, and
    /// which ones belong to what takes pictures.
    #[allow(clippy::type_complexity)]
    fn build_scene(&mut self, i: usize) -> Result<(Vec<SceneElement>, usize, Range<usize>), Box<dyn std::error::Error>> {
        let screen = &self.screens[i];
        let view = View {
            screen: screen.id,
            area: self.area(i).to_f64(),
            scale: screen.scale(),
            pixels: screen.pixels(),
        };
        self.build_scene_in(i, view)
    }

    /// Screen `i` shows what `source` does, as large as it fits and in the middle.
    fn mirror_view(&self, i: usize, source: usize) -> View {
        let (area, pixels) = (self.area(source).to_f64(), self.screens[i].pixels());
        let scale = (f64::from(pixels.w) / area.size.w.max(1.0)).min(f64::from(pixels.h) / area.size.h.max(1.0));
        let pad = Point::<f64, Physical>::from(((f64::from(pixels.w) - area.size.w * scale) / 2.0, (f64::from(pixels.h) - area.size.h * scale) / 2.0));
        let pad = Point::<f64, Physical>::from((pad.x.floor(), pad.y.floor())).to_logical(scale);
        View { screen: self.screens[i].id, area: Rectangle::new(area.loc - pad, area.size), scale, pixels }
    }

    fn build_scene_in(&mut self, i: usize, view: View) -> Result<(Vec<SceneElement>, usize, Range<usize>), Box<dyn std::error::Error>> {
        if self.lock.hides_all() {
            return self.build_lock(i, view);
        }
        let miniatures = self.miniatures(i, view);
        let mut seen = self.seen_on(i);
        self.gather(&mut seen, i);
        let seen: Vec<_> = seen.into_iter().map(|seen| (self.look_at(&seen), view.moved(seen.offset), seen.window)).collect();
        let mut stack = Stack { elements: self.cursor_elements(view)?, sheets: Vec::new() };
        stack.elements.extend(self.shade(view));
        let pointer = stack.elements.len();
        if self.lock.cover() > 0.0 {
            self.stack_lock(i, view, &mut stack);
        }
        let (carried, seen): (Vec<_>, Vec<_>) = seen.into_iter().partition(|(_, _, window)| {
            self.overview.dragged().is_some_and(|dragged| self.line_of(window).contains(dragged))
        });
        for (look, _, window) in &carried {
            window_elements(look, window, &mut self.backend.renderer, &self.scene, view, &mut stack);
        }
        for ghost in self.ghosts.iter_mut().rev().filter(|g| matches!(g.level, Level::Dragged | Level::Menu)) {
            ghost_elements(ghost, &self.scene, view, &mut stack);
        }
        let is_missing = self.shell.dock.is_missing();
        let shelf_visible = is_missing && !self.shelf_is_hidden();
        let mut dock_is_drawn = false;
        // What takes pictures lies above all else of the desktop.
        let (tools, layers): (Vec<_>, Vec<_>) = self.layers_on(i).into_iter().partition(|(layer, _)| is_capture_surface(layer.wl_surface()));
        let first_tool = stack.elements.len();
        for (layer, at) in tools {
            let (renderer, origin, surface) = (&mut self.backend.renderer, view.point(at).to_i32_round(), layer.wl_surface());
            let shadows = self.shell.shadows.entry(surface.id()).or_default();
            popup_elements(renderer, &self.scene, surface, Point::default(), origin, view, (view.scale, 1.0), None, shadows, &mut stack);
            surface_elements(renderer, &self.scene, surface, origin, view.scale, view.scale, 1.0, None, None, &mut stack);
        }
        let tools = first_tool..stack.elements.len();
        // A sheet is in the picture of its window while that comes out of the Dock.
        let go_along: Vec<_> = self.space.elements()
            .filter(|w| is_sheet(w) && state(w).lamp.is_none() && state(&self.base_of(w)).lamp.is_some())
            .cloned()
            .collect();

        let desktop = self.desktop_on(i);
        if let Some((layer, at)) = &desktop {
            let (renderer, origin, surface) = (&mut self.backend.renderer, view.point(*at).to_i32_round(), layer.wl_surface());
            let shadows = self.shell.shadows.entry(surface.id()).or_default();
            popup_elements(renderer, &self.scene, surface, Point::default(), origin, view, (view.scale, 1.0), None, shadows, &mut stack);
        }
        let renderer = &mut self.backend.renderer;
        for (layer, at) in layers {
            let origin = view.point(at).to_i32_round();
            let surface = layer.wl_surface();
            let shadows = self.shell.shadows.entry(surface.id()).or_default();
            popup_elements(renderer, &self.scene, surface, Point::default(), origin, view, (view.scale, 1.0), None, shadows, &mut stack);
            let (first_sheet, first_element) = (stack.sheets.len(), stack.elements.len() + 1);
            let is_overview = self.overview.part(surface).is_some();
            let opacity = if is_overview { self.overview.progress() as f32 } else { 1.0 };
            surface_elements(renderer, &self.scene, surface, origin, view.scale, view.scale, opacity, None, None, &mut stack);
            if is_overview {
                // Pictures of desktops lie between the row and what is written on it.
                let added: Vec<_> = miniatures.iter().filter(|(part, _)| part == surface).map(|(_, picture)| picture.clone()).collect();
                for pending in &mut stack.sheets[first_sheet..] {
                    pending.index += added.len();
                    pending.behind += added.len();
                }
                stack.elements.extend(added.into_iter().map(SceneElement::from));
            }
            if self.shell.dock.is_dock(surface) && stack.elements.len() >= first_element {
                // Minimized windows lie between the Dock and what is on it.
                let mut sheets = stack.sheets.split_off(first_sheet);
                let before = stack.elements.len();
                for window in &self.shelf {
                    window_elements(&Look::default(), window, renderer, &self.scene, view, &mut stack);
                }
                // Those that come out of it are still in front of its glass.
                for (look, view, window) in seen.iter().filter(|(.., w)| state(w).lamp.is_some()) {
                    window_elements(look, window, renderer, &self.scene, *view, &mut stack);
                }
                let added = stack.elements.len() - before;
                for pending in &mut sheets {
                    pending.index += added;
                    pending.behind += added;
                }
                stack.sheets.append(&mut sheets);
                dock_is_drawn = true;
            }
        }

        // Without a Dock, minimized windows and the panel behind them. Those on
        // their way to it can be seen in any case.
        for window in self.shelf.iter().filter(|_| !dock_is_drawn) {
            let moving = { let st = state(window); st.lamp.is_some() || st.visual.is_some_and(|v| !v.settled()) };
            let waits = !is_missing && self.shell.dock.dock.is_none();
            if shelf_visible || waits || moving {
                window_elements(&Look::default(), window, renderer, &self.scene, view, &mut stack);
            }
        }
        if i == 0 && shelf_visible && self.panel_opacity.value > 0.005 {
            let area = view.rect(self.panel.rect());
            stack.sheets.push(Pending {
                index: stack.elements.len(),
                behind: stack.elements.len(),
                sheet: Sheet {
                    key: Key::Shelf,
                    shape: area,
                    visible: area,
                    corners: corners([16.0 * view.scale; 4], area.size),
                    look: look(Purpose::Panel, Appearance::Automatic),
                    edge: [1.0, 1.0, 1.0, 0.22],
                    unit: view.scale,
                    opacity: if self.panel_opacity.value > 0.995 { 1.0 } else { self.panel_opacity.value as f32 },
                },
            });
        }
        // Windows whose neighbour in front is gone too are drawn in front.
        let is_gone = |above: &Option<Window>| above.as_ref().is_none_or(|w| !self.space.elements().any(|e| e == w));
        for ghost in self.ghosts.iter_mut().rev().filter(|g| matches!(&g.level, Level::Window(above) if is_gone(above))) {
            ghost_elements(ghost, &self.scene, view, &mut stack);
        }
        for (look, its_view, window) in &seen {
            let in_lamp = state(window).lamp.is_some();
            if !(in_lamp && dock_is_drawn || go_along.contains(window)) {
                window_elements(look, window, renderer, &self.scene, *its_view, &mut stack);
            }
            for ghost in self.ghosts.iter_mut().rev().filter(|g| matches!(&g.level, Level::Window(Some(above)) if above == window)) {
                ghost_elements(ghost, &self.scene, view, &mut stack);
            }
        }
        if let Some((layer, at)) = &desktop {
            for offset in self.plain_offsets(i) {
                let origin = view.moved(offset).point(*at).to_i32_round();
                surface_elements(&mut self.backend.renderer, &self.scene, layer.wl_surface(), origin, view.scale, view.scale, 1.0, None, None, &mut stack);
            }
        }
        for (names, offset) in self.backdrops(i) {
            let x = (offset * view.scale).round() as i32;
            let area = Rectangle::new((x, 0).into(), view.pixels);
            stack.elements.extend(self.screens[i].wallpaper.pictures(area, names, None).map(SceneElement::from));
        }
        let (elements, tools) = stack.finish_with(tools, &mut self.backend.renderer, &mut self.scene.materials, view)?;
        Ok((elements, pointer, tools))
    }

    /// The pixels of a window alone, as it looks now, with its sheets: their
    /// size, and each as blue, green, red and how much it covers.
    pub fn picture_of(&mut self, window: &Window, with_shadow: bool) -> Result<(Size<i32, Physical>, f64, Vec<u8>), Box<dyn std::error::Error>> {
        let frame = self.drawn_frame(window).ok_or("it cannot be seen")?;
        let scale = self.screens[self.screen_of(window)].scale();
        let margin = if with_shadow && state(window).mode != Mode::Fullscreen { SHADOW_MARGIN } else { 0.0 };
        let area = Frame::new(frame.loc - Point::from((margin, margin)), frame.size + (2.0 * margin, 2.0 * margin).into());
        let pixels = area.size.to_physical(scale).to_i32_round::<i32>();
        let view = View { screen: u32::MAX, area, scale, pixels };
        let parts: Vec<_> = self.space.elements().rev().filter(|w| *w == window || is_sheet(w) && self.line_of(w).contains(window)).cloned().collect();
        let mut stack = Stack { elements: Vec::new(), sheets: Vec::new() };
        let renderer = &mut self.backend.renderer;
        for part in &parts {
            let look = Look { at: self.space.element_location(part), ..Look::default() };
            window_elements(&look, part, renderer, &self.scene, view, &mut stack);
        }
        let elements = stack.finish(renderer, &mut self.scene.materials, view)?;
        let mut texture: GlesTexture = renderer.create_buffer(Fourcc::Abgr8888, (pixels.w, pixels.h).into())?;
        let mut target = renderer.bind(&mut texture)?;
        OutputDamageTracker::new(pixels, scale, Transform::Normal).render_output(renderer, &mut target, 0, &elements, [0.0; 4])?;
        let mapping = renderer.copy_framebuffer(&target, Rectangle::from_size((pixels.w, pixels.h).into()), Fourcc::Argb8888)?;
        Ok((pixels, scale, renderer.map_texture(&mapping)?.to_vec()))
    }

    /// While locked this is all there is. Nothing of the desktop is even looked at.
    #[allow(clippy::type_complexity)]
    fn build_lock(&mut self, i: usize, view: View) -> Result<(Vec<SceneElement>, usize, Range<usize>), Box<dyn std::error::Error>> {
        let mut stack = Stack { elements: self.cursor_elements(view)?, sheets: Vec::new() };
        stack.elements.extend(self.shade(view));
        let pointer = stack.elements.len();
        self.stack_lock(i, view, &mut stack);
        Ok((stack.finish(&mut self.backend.renderer, &mut self.scene.materials, view)?, pointer, 0..0))
    }

    fn stack_lock(&mut self, i: usize, view: View, stack: &mut Stack) {
        let opacity = self.lock.opacity();
        for (layer, at) in self.lock_layers(i) {
            let (renderer, origin, surface) = (&mut self.backend.renderer, view.point(at).to_i32_round(), layer.wl_surface());
            let shadows = self.shell.shadows.entry(surface.id()).or_default();
            popup_elements(renderer, &self.scene, surface, Point::default(), origin, view, (view.scale, 1.0), None, shadows, stack);
            surface_elements(renderer, &self.scene, surface, origin, view.scale, view.scale, opacity, None, None, stack);
        }
        let (area, cover) = (Rectangle::from_size(view.pixels), self.lock.cover());
        let pictures = self.screens[i].wallpaper.pictures(area, &self.lock.names, None);
        stack.elements.extend(pictures.map(|picture| SceneElement::from(Picture { alpha: picture.alpha * cover, ..picture })));
    }

    /// Displays go dark softly.
    fn shade(&self, view: View) -> Option<SceneElement> {
        let dim = self.lock.dim.value.clamp(0.0, 1.0) as f32;
        (dim > 0.0).then(|| {
            let (area, commit) = (Rectangle::from_size(view.pixels), CommitCounter::from((dim * 10_000.0) as usize));
            SolidColorRenderElement::new(self.lock.shade.clone(), area, commit, [0.0, 0.0, 0.0, dim], Kind::Unspecified).into()
        })
    }

    /// How a window is drawn now.
    fn look_at(&self, seen: &Seen) -> Look {
        let there = self.overview_look(&seen.window);
        let (frame, opacity) = there.map_or((None, 1.0), |(frame, opacity)| (Some(frame), opacity));
        Look { at: seen.at, frame, opacity: opacity * seen.opacity, round: self.overview.progress(), is_small: false }
    }

    /// Pictures of desktops, for the places that the shell has for them.
    fn miniatures(&mut self, i: usize, view: View) -> Vec<(WlSurface, Picture)> {
        let mut made = Vec::new();
        if !self.overview.is_active() {
            return made;
        }
        let parts: Vec<_> = self.layers_on(i).into_iter().filter(|(layer, _)| self.overview.part(layer.wl_surface()).is_some()).collect();
        let alpha = self.overview.progress() as f32;
        for (layer, at) in parts {
            let surface = layer.wl_surface().clone();
            let places = with_states(&surface, |states| states.cached_state.get::<Places>().current().clone());
            for (desk, frame, radius) in places.desks {
                let area = view.rect(Frame::new(at + frame.loc, frame.size));
                if area.is_empty() || self.find_desk(desk).is_none_or(|(there, _)| there != i) {
                    continue;
                }
                match self.draw_miniature(desk, i, view, area.size, alpha) {
                    Ok(Some((id, commit, texture))) => made.push((surface.clone(), Picture {
                        id,
                        commit,
                        texture,
                        size: (area.size.w, area.size.h).into(),
                        area,
                        alpha,
                        clip: Some(Clip {
                            window: area,
                            radius: radius * view.scale,
                            top_radius: radius * view.scale,
                            edge_width: 0.0,
                            edge: [0.0; 4],
                            program: self.scene.rounded.clone(),
                        }),
                        opaque: false,
                    })),
                    Ok(None) => {}
                    Err(err) => tracing::warn!("no picture of a desktop: {err}"),
                }
            }
        }
        made
    }

    /// Draws what has changed on a desktop into its small picture.
    #[allow(clippy::type_complexity)]
    fn draw_miniature(
        &mut self, desk: u32, i: usize, view: View, pixels: Size<i32, Physical>, alpha: f32,
    ) -> Result<Option<(Id, CommitCounter, GlesTexture)>, Box<dyn std::error::Error>> {
        let scale = pixels.w as f64 / view.area.size.w.max(1.0);
        let screen = self.overview.miniature(desk, pixels, scale).screen();
        let small = View { screen, scale, pixels, ..view };
        let (active, dragged) = (self.front_app.as_ref(), self.overview.dragged());
        let shown = self.space.elements().rev().chain(self.hidden.iter().rev().map(|(w, _)| w));
        let windows: Vec<(Look, Window)> = shown
            .filter(|w| state(w).desk == Some(desk) && !self.is_kept_away(w, active))
            .filter(|w| dragged.is_none_or(|dragged| !self.line_of(w).contains(dragged)))
            .filter_map(|w| {
                let look = Look { frame: Some(self.drawn_frame(w)?), is_small: true, ..Look::default() };
                Some((look, w.clone()))
            })
            .collect();
        let Some((_, index)) = self.find_desk(desk) else { return Ok(None) };
        let names = self.screens[i].desks.row[index].backdrop.clone();
        let mut stack = Stack { elements: Vec::new(), sheets: Vec::new() };
        let renderer = &mut self.backend.renderer;
        for (look, window) in &windows {
            window_elements(look, window, renderer, &self.scene, small, &mut stack);
        }
        // Through this program, it is averaged on its way to its size.
        let area = Rectangle::from_size(pixels);
        let clip = Clip { window: area, radius: 0.0, top_radius: 0.0, edge_width: 0.0, edge: [0.0; 4], program: self.scene.rounded.clone() };
        stack.elements.extend(self.screens[i].wallpaper.pictures(area, &names, Some(clip)).map(SceneElement::from));
        let elements = stack.finish(renderer, &mut self.scene.materials, small)?;
        let miniature = self.overview.miniature(desk, pixels, scale);
        let age = if miniature.texture.is_some() { 1 } else { 0 };
        if miniature.texture.is_none() {
            miniature.texture = Some(renderer.create_buffer(Fourcc::Abgr8888, (pixels.w, pixels.h).into())?);
        }
        let texture = miniature.texture.as_mut().unwrap();
        let mut target = renderer.bind(texture)?;
        let damage = miniature.tracker.render_output(renderer, &mut target, age, &elements, [0.0, 0.0, 0.0, 1.0])?.damage.is_some();
        drop(target);
        if damage || miniature.alpha != alpha {
            miniature.commit.increment();
            miniature.alpha = alpha;
        }
        Ok(Some((miniature.id.clone(), miniature.commit, texture.clone())))
    }

    /// The pointer shape to show, unless an app draws its own.
    pub fn cursor_icon(&self) -> Option<CursorIcon> {
        self.grab_cursor.or(self.edge_cursor).or(match &self.cursor_status {
            CursorImageStatus::Named(icon) => Some(*icon),
            CursorImageStatus::Surface(surface) if !surface.alive() => Some(CursorIcon::Default),
            _ => None,
        })
    }

    fn cursor_elements(&mut self, view: View) -> Result<Vec<SceneElement>, GlesError> {
        let mut elements = self.pointer_elements(view)?;
        if let Some((icon, offset)) = self.dragging.as_ref().and_then(|dragging| dragging.icon()) {
            let at = view.point(self.seat.get_pointer().unwrap().current_location() + offset).to_i32_round();
            let renderer = &mut self.backend.renderer;
            elements.extend(render_elements_from_surface_tree::<_, SceneElement>(renderer, icon, at, view.scale, 1.0, Kind::Cursor));
        }
        Ok(elements)
    }

    fn pointer_elements(&mut self, view: View) -> Result<Vec<SceneElement>, GlesError> {
        if self.touch.hides_cursor {
            return Ok(vec![]);
        }
        let pos = self.seat.get_pointer().unwrap().current_location();
        let renderer = &mut self.backend.renderer;
        if let Some(icon) = self.grab_cursor.or(self.edge_cursor) {
            return Ok(vec![self.scene.cursor(renderer, icon, pos, view)?]);
        }
        match &self.cursor_status {
            CursorImageStatus::Hidden => Ok(vec![]),
            CursorImageStatus::Surface(surface) if surface.alive() => {
                let hot_spot = with_states(surface, |states| {
                    let data = states.data_map.get::<CursorImageSurfaceData>();
                    data.map(|d| d.lock().unwrap().hotspot).unwrap_or_default()
                });
                let at = view.point(pos - hot_spot.to_f64()).to_i32_round();
                Ok(render_elements_from_surface_tree(renderer, surface, at, view.scale, 1.0, Kind::Cursor))
            }
            CursorImageStatus::Named(icon) => Ok(vec![self.scene.cursor(renderer, *icon, pos, view)?]),
            CursorImageStatus::Surface(_) => Ok(vec![self.scene.cursor(renderer, CursorIcon::Default, pos, view)?]),
        }
    }

    /// The display finished showing the last frame.
    ///
    /// Real screens report this once per refresh. Virtual ones report it at
    /// once, so hold the next frame back until a refresh would have happened.
    pub fn frame_shown(&mut self, pipeline: crtc::Handle) {
        let uses = |s: &Screen| matches!(&s.target, Target::Display { crtc, .. } if *crtc == pipeline);
        let Some(i) = self.screens.iter().position(uses) else { return };
        if !std::mem::replace(&mut self.has_shown, true) {
            // The picture from starting up can go now.
            if let Some(folder) = std::env::var_os("XDG_RUNTIME_DIR") {
                let _ = std::fs::write(std::path::Path::new(&folder).join("larkspur-shown"), "");
            }
        }
        let screen = &mut self.screens[i];
        if let Target::Display { surface, .. } = &mut screen.target {
            if let Err(err) = surface.frame_submitted() {
                tracing::error!("display rejected a frame: {err}");
            }
        }
        let (id, next) = (screen.id, screen.last_frame + screen.period());
        // Allow for normal jitter so that real hardware is never delayed.
        if next.saturating_duration_since(Instant::now()) > screen.period() / 4 {
            self.finish_at(i, next, true);
        } else {
            self.frame_finished(id, true);
        }
    }

    fn finish_at(&mut self, i: usize, when: Instant, shown: bool) {
        self.screens[i].frame_pending = true;
        let id = self.screens[i].id;
        let _ = self.loop_handle.insert_source(Timer::from_deadline(when), move |_, _, state| {
            state.frame_finished(id, shown);
            TimeoutAction::Drop
        });
    }

    fn frame_finished(&mut self, id: u32, shown: bool) {
        let Some(i) = self.screens.iter().position(|s| s.id == id) else { return };
        self.screens[i].frame_pending = false;
        if shown {
            self.screens[i].last_frame = Instant::now();
            if i == 0 {
                self.stats.shown();
            }
        }
        // Apps draw at the pace of the screen that shows most of them.
        for window in self.space.elements() {
            if self.screen_of(window) == i {
                self.send_frame(window, i);
            }
        }
        // Those of the desktop that comes or goes, while it can be seen.
        for seen in self.seen_on(i).iter().filter(|seen| !self.is_shown(&seen.window)) {
            self.send_frame(&seen.window, i);
        }
        let (output, time) = (self.screens[i].output.clone(), self.start_time.elapsed());
        for layer in layer_map_for_output(&output).layers() {
            layer.send_frame(&output, time, Some(Duration::ZERO), |_, _| Some(output.clone()));
        }
        for window in self.shelf.iter().filter(|_| i == 0) {
            // On its way to the shelf a window still animates at full speed.
            if state(window).visual.is_some_and(|v| !v.settled()) {
                self.send_frame(window, i);
            }
        }
        let cursor = match &self.cursor_status {
            CursorImageStatus::Surface(surface) => Some(surface),
            _ => None,
        };
        let icon = self.dragging.as_ref().and_then(|dragging| dragging.icon()).map(|(icon, _)| icon);
        for surface in cursor.into_iter().chain(icon) {
            if self.screen_at(self.seat.get_pointer().unwrap().current_location()) == i {
                let (output, time) = (&self.screens[i].output, self.start_time.elapsed());
                send_frames_surface_tree(surface, output, time, Some(Duration::ZERO), |_, _| Some(output.clone()));
            }
        }
    }

    fn send_frame(&self, window: &Window, i: usize) {
        let output = &self.screens[i].output;
        window.send_frame(output, self.start_time.elapsed(), Some(Duration::ZERO), |_, _| Some(output.clone()));
    }

    /// Minimised windows stay live, but ten updates a second are plenty.
    pub fn schedule_shelf_frames(&mut self) {
        if std::mem::replace(&mut self.shelf_frames_scheduled, true) {
            return;
        }
        let timer = Timer::from_duration(Duration::from_millis(100));
        let _ = self.loop_handle.insert_source(timer, |_, _, state| {
            state.shelf_frames_scheduled = false;
            state.shelf.iter().for_each(|window| state.send_frame(window, 0));
            if state.overview.is_active() {
                state.hidden.iter().for_each(|(window, _)| state.send_frame(window, state.screen_of(window)));
            }
            TimeoutAction::Drop
        });
    }
}

fn save_picture(
    renderer: &mut GlesRenderer,
    target: &GlesTarget<'_>,
    size: Size<i32, Physical>,
    path: PathBuf,
) -> Result<(), Box<dyn std::error::Error>> {
    let region = Rectangle::from_size((size.w, size.h).into());
    let mapping = renderer.copy_framebuffer(target, region, Fourcc::Abgr8888)?;
    let pixels = renderer.map_texture(&mapping)?;
    let mut ppm = format!("P6\n{} {}\n255\n", size.w, size.h).into_bytes();
    ppm.extend(pixels.chunks_exact(4).flat_map(|p| [p[0], p[1], p[2]]));
    // Write then rename, so a reader never sees half a file.
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, ppm)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// A scene under construction, front to back.
struct Stack {
    elements: Vec<SceneElement>,
    sheets: Vec<Pending>,
}

/// A material can only be drawn once everything behind it is known.
struct Pending {
    /// Its place in `elements`.
    index: usize,
    /// The first element that shows through it.
    behind: usize,
    sheet: Sheet,
}

impl Stack {
    /// Inserts the materials, from back to front because one can show through
    /// another.
    fn finish(
        self,
        renderer: &mut GlesRenderer,
        materials: &mut Materials,
        view: View,
    ) -> Result<Vec<SceneElement>, DamageError<GlesError>> {
        Ok(self.finish_with(0..0, renderer, materials, view)?.0)
    }

    /// Says too where some of the elements, and the materials behind them, are
    /// afterwards.
    #[allow(clippy::type_complexity)]
    fn finish_with(
        self,
        part: Range<usize>,
        renderer: &mut GlesRenderer,
        materials: &mut Materials,
        view: View,
    ) -> Result<(Vec<SceneElement>, Range<usize>), DamageError<GlesError>> {
        let scale = view.scale;
        // Built in reverse, so that adding an element never moves the others.
        let Stack { mut elements, sheets } = self;
        let mut done: Vec<SceneElement> = Vec::with_capacity(elements.len() + sheets.len());
        // `done[..starts[i]]` holds everything from `elements[i]` on.
        let mut starts = vec![0; elements.len() + 1];
        let on_screen = Rectangle::from_size(view.pixels);
        for pending in sheets.iter().rev() {
            while elements.len() > pending.index {
                let element = elements.pop().unwrap();
                done.push(element);
                starts[elements.len()] = done.len();
            }
            let visible = pending.sheet.visible.intersection(on_screen).filter(|r| !r.is_empty());
            let Some(visible) = visible else { continue };
            let covers = elements.iter().flat_map(|element| {
                let at = element.geometry(scale.into()).loc;
                element.opaque_regions(scale.into()).into_iter().map(move |mut r| {
                    r.loc += at;
                    r
                })
            });
            let is_seen = !visible.subtract_rects(covers).is_empty();
            let behind = &done[..starts[pending.behind]];
            let element = materials.place(renderer, &pending.sheet, behind, is_seen, view.screen, view.pixels, scale)?;
            done.push(element.into());
        }
        let untouched = elements.len();
        done.extend(elements.into_iter().rev());
        done.reverse();
        materials.end_frame(view.screen);
        let place = |index: usize| if index < untouched { index } else { done.len() - starts[index] };
        let part = if part.is_empty() { 0..0 } else { place(part.start)..place(part.end) };
        Ok((done, part))
    }
}
/// Where the content of a surface goes on screen. Normally that is simply its
/// position; a window in motion is also scaled around `origin`.
#[derive(Clone, Copy)]
struct Placement {
    origin: Point<i32, Physical>,
    factor: Scale<f64>,
}

/// How a window is drawn, apart from what it knows itself.
struct Look {
    /// Where it belongs.
    at: Option<Point<i32, Logical>>,
    /// Where it is drawn instead, at that size.
    frame: Option<Frame>,
    opacity: f32,
    /// How round the corners of one are that fills the screen, from 0 to 1.
    round: f64,
    /// It is part of a small picture, so only the window itself counts.
    is_small: bool,
}

impl Default for Look {
    fn default() -> Self {
        Self { at: None, frame: None, opacity: 1.0, round: 0.0, is_small: false }
    }
}

/// Adds a window and its shadow to the scene, front to back.
fn window_elements(
    look: &Look,
    window: &Window,
    renderer: &mut GlesRenderer,
    scene: &Scene,
    view: View,
    stack: &mut Stack,
) {
    let geometry = window.geometry();
    if geometry.is_empty() {
        return;
    }
    let content = window.content();
    let scale = view.scale;
    let mut st = state(window);
    if let Some(lamp) = st.lamp.as_mut().filter(|_| !look.is_small) {
        stack.elements.push(lamp.element(view, &scene.warp).into());
        if let Some([corner, reach]) = lamp.still.shadow.filter(|_| lamp.shadow() > 0.0) {
            let (strength, area) = (lamp.shadow(), view.rect(lamp.home));
            let sheets = stack.sheets.len();
            cast_shadow(&mut lamp.shadows, (view.screen, None), scene, area, scale, [strength, corner, reach], sheets, stack);
        }
        return;
    }
    // Everything it draws, with its menus and shadow.
    let place = look.frame.map(|frame| frame.loc);
    let Some(location) = place.or(st.shown).or(look.at.map(|at| at.to_f64())).or(st.visual.map(|v| v.rect().loc)) else { return };
    // While it is drawn at another size than its app has drawn it.
    let stretched = look.frame.or(st.visual.filter(|_| st.shown.is_none()).map(|v| v.rect()));
    let mut reach = window.bbox_with_popups().to_f64();
    reach.loc += location - geometry.loc.to_f64();
    let reach = match look.frame {
        Some(frame) => frame,
        None => st.visual.map_or(reach, |v| reach.merge(v.rect())),
    };
    let margin = Point::from((SHADOW_MARGIN, SHADOW_MARGIN));
    if !Frame::new(reach.loc - margin, reach.size + (2.0 * SHADOW_MARGIN, 2.0 * SHADOW_MARGIN).into()).overlaps(view.area) {
        return;
    }
    let (area, unit, origin, placement) = if let Some(frame) = stretched {
        let area = view.rect(frame);
        let inset = geometry.loc.to_physical_precise_round::<_, i32>(scale);
        let factor = Scale::from((
            area.size.w as f64 / (geometry.size.w as f64 * scale),
            area.size.h as f64 / (geometry.size.h as f64 * scale),
        ));
        let unit = scale * factor.x.min(factor.y).min(1.0);
        (area, unit, area.loc - inset, Some(Placement { origin: area.loc, factor }))
    } else {
        let origin = view.point(location - geometry.loc.to_f64()).to_i32_round();
        (view.rect(Rectangle::new(location, geometry.size.to_f64())), scale, origin, None)
    };

    let opacity = st.opacity.value.clamp(0.0, 1.0) as f32 * look.opacity;
    if opacity <= 0.004 {
        return;
    }
    let surface = window.surface().wl_surface();
    if look.frame.is_none() {
        popup_elements(renderer, scene, surface, content.loc, origin, view, (unit, opacity), placement, &mut st.shadows, stack);
    }
    let first_own_sheet = stack.sheets.len();
    // On its way to fill the screen or back, it loses or gets its round corners.
    let is_changing = st.cover.value > 0.0 && st.cover.value < 1.0 && window.bbox() == geometry;
    let is_lifted = look.frame.is_some() && look.round > 0.0 && st.mode == Mode::Fullscreen && window.bbox() == geometry;
    let cut = if is_lifted {
        let radius = WINDOW_CORNER as f64 * unit * look.round;
        Some(Clip { window: area, radius, top_radius: radius, edge_width: 0.0, edge: [0.0; 4], program: scene.rounded.clone() })
    } else { is_changing.then(|| {
        let radius = WINDOW_CORNER as f64 * match placement {
            // What the app draws is round already, and stretched.
            Some(Placement { factor, .. }) if st.mode != Mode::Fullscreen => scale * factor.x.max(factor.y),
            _ => unit * (1.0 - st.cover.value),
        };
        Clip { window: area, radius, top_radius: radius, edge_width: 0.0, edge: [0.0; 4], program: scene.rounded.clone() }
    }) };
    let mut shows_content = true;
    if let Some(dissolve) = st.dissolve.as_ref().filter(|_| !look.is_small) {
        let frame = look.frame.or(st.visual.map(|v| v.rect())).unwrap_or(Frame::new(location, geometry.size.to_f64()));
        let at = dissolve.still.around(dissolve.place.unwrap_or(frame));
        stack.elements.push(Picture {
            id: dissolve.id.clone(),
            commit: dissolve.commit,
            texture: dissolve.still.texture.clone(),
            size: (dissolve.still.pixels.w, dissolve.still.pixels.h).into(),
            area: view.rect(at),
            alpha: dissolve.opacity.value as f32 * if dissolve.place.is_some() { 1.0 } else { opacity },
            clip: cut.clone(),
            opaque: false,
        }.into());
        shows_content = dissolve.is_ready;
    }
    drop(st);
    if shows_content {
        content_elements(window, renderer, scene, view.screen, scale, (area, origin, unit, opacity), placement, cut.clone(), stack);
    }
    let corner = cut.as_ref().map_or(WINDOW_CORNER, |cut| (cut.radius / unit) as f32);
    if let Some(cut) = cut {
        for pending in &mut stack.sheets[first_own_sheet..] {
            round_with(&mut pending.sheet, &cut);
        }
    }
    let mut st = state(window);

    // An app that draws outside its own frame brings its own shadow, and one
    // that covers the screen has nothing to cast it on.
    if window.bbox() != geometry || (st.mode == Mode::Fullscreen && st.visual.is_none() && !is_lifted) {
        return;
    }
    let strength = (0.6 + 0.4 * st.emphasis.value as f32) * opacity * (1.0 - (st.cover.value * (1.0 - look.round)) as f32);
    cast_shadow(&mut st.shadows, (view.screen, None), scene, area, unit, [strength, corner, 1.0], first_own_sheet, stack);
}

/// What the window itself shows: its title bar, if we draw it, and its surfaces.
#[allow(clippy::too_many_arguments)]
fn content_elements(
    window: &Window,
    renderer: &mut GlesRenderer,
    scene: &Scene,
    screen: u32,
    scale: f64,
    (area, origin, unit, opacity): (Rectangle<i32, Physical>, Point<i32, Physical>, f64, f32),
    placement: Option<Placement>,
    mut clip: Option<Clip>,
    stack: &mut Stack,
) {
    let (geometry, bar) = (window.geometry(), window.bar());
    let surface = window.surface().wl_surface();
    if bar > 0 {
        // Up to where the content starts, however both were rounded.
        let factor = placement.map_or(Scale::from(1.0), |p| p.factor);
        let height = (origin.y - area.loc.y).max(1);
        let still = if placement.is_some() { (geometry.size.w as f64 * scale).round() as i32 } else { area.size.w };
        let on_screen = Rectangle::new(area.loc, (area.size.w, (height as f64 * factor.y).round() as i32).into());
        match frame::place(renderer, window, screen, (still, height).into(), on_screen, scale, opacity) {
            Ok(picture) => stack.elements.push(picture.into()),
            Err(err) => tracing::warn!("cannot draw a title bar: {err}"),
        }
        clip = Some(Clip {
            window: area,
            radius: WINDOW_CORNER as f64 * unit,
            top_radius: 0.0,
            edge_width: unit / scale.max(1.0),
            edge: frame::colors().edge,
            program: scene.rounded.clone(),
        });
    }
    surface_elements(renderer, scene, surface, origin, scale, unit, opacity, placement, clip, stack);
}

/// Stands for a screen while pictures of windows are taken.
const PICTURES: u32 = u32::MAX;

/// Adds what is left of something that closed.
fn ghost_elements(ghost: &mut Ghost, scene: &Scene, view: View, stack: &mut Stack) {
    let (still, frame) = (&ghost.still, ghost.frame.rect());
    let around = still.around(frame);
    let margin = Point::from((SHADOW_MARGIN, SHADOW_MARGIN));
    if !Frame::new(around.loc - margin, around.size + (2.0 * SHADOW_MARGIN, 2.0 * SHADOW_MARGIN).into()).overlaps(view.area) {
        return;
    }
    let (area, opacity) = (view.rect(around), ghost.opacity.value.clamp(0.0, 1.0) as f32);
    let first_own_sheet = stack.sheets.len();
    stack.elements.push(Picture {
        id: ghost.id.clone(),
        commit: ghost.commit,
        texture: still.texture.clone(),
        size: (still.pixels.w, still.pixels.h).into(),
        area,
        alpha: opacity,
        clip: None,
        opaque: false,
    }.into());
    let factor = Scale::from((area.size.w as f64 / still.pixels.w as f64, area.size.h as f64 / still.pixels.h as f64));
    let place = |r: Rectangle<i32, Physical>| {
        let mut r = r.to_f64().upscale(factor).to_i32_round::<i32>();
        r.loc += area.loc;
        r
    };
    for sheet in &still.sheets {
        let shape = place(sheet.shape);
        stack.sheets.push(Pending {
            index: stack.elements.len(),
            behind: stack.elements.len(),
            sheet: Sheet {
                key: sheet.key.clone(),
                shape,
                visible: place(sheet.visible),
                corners: corners(sheet.corners.map(|r| r * factor.x), shape.size),
                look: sheet.look,
                edge: [0.0; 4],
                unit: sheet.unit * factor.x,
                opacity,
            },
        });
    }
    if let Some([corner, reach]) = still.shadow {
        let strength = (0.6 + 0.4 * ghost.emphasis) * opacity;
        let unit = view.scale * (frame.size.w / still.size.w.max(1.0)).min(1.0);
        cast_shadow(&mut ghost.shadows, (view.screen, None), scene, view.rect(frame), unit, [strength, corner, reach], first_own_sheet, stack);
    }
}

impl Larkspur {
    /// Takes a picture of a window, if asked together with its sheets.
    pub fn picture(&mut self, window: &Window, with_sheets: bool) -> Option<Still> {
        let geometry = window.geometry();
        if geometry.is_empty() {
            return None;
        }
        let screen = &self.screens[self.screen_of(window)];
        let (id, scale) = (screen.id, screen.scale());
        let all = window.bbox();
        let origin = Point::<f64, Logical>::from((-all.loc.x as f64, -all.loc.y as f64)).to_physical(scale).to_i32_round::<i32>();
        let at = |r: Rectangle<i32, Logical>| {
            let (from, to) = (r.loc.to_f64().to_physical(scale), (r.loc + r.size).to_f64().to_physical(scale));
            let (from, to) = (from.to_i32_round::<i32>(), to.to_i32_round::<i32>());
            Rectangle::new(origin + from, ((to.x - from.x).max(1), (to.y - from.y).max(1)).into())
        };
        let mut stack = Stack { elements: Vec::new(), sheets: Vec::new() };
        let sheets: Vec<_> = self.space.elements().rev()
            .filter(|w| with_sheets && *w != window && is_sheet(w) && self.base_of(w) == *window)
            .cloned()
            .collect();
        let renderer = &mut self.backend.renderer;
        if let Some(home) = self.space.element_location(window) {
            for sheet in &sheets {
                let Some(there) = self.space.element_location(sheet) else { continue };
                // Both seen from the surface of the window.
                let frame = Rectangle::new(there - home + geometry.loc, sheet.geometry().size);
                let area = at(frame);
                let inset = sheet.geometry().loc.to_f64().to_physical(scale).to_i32_round::<i32>();
                content_elements(sheet, renderer, &self.scene, id, scale, (area, area.loc - inset, scale, 1.0), None, None, &mut stack);
            }
        }
        content_elements(window, renderer, &self.scene, id, scale, (at(geometry), origin, scale, 1.0), None, None, &mut stack);
        let pixels = all.size.to_f64().to_physical(scale).to_i32_ceil();
        let covers = Rectangle::new(all.loc - geometry.loc, all.size);
        let shadow = (all == geometry).then_some([WINDOW_CORNER, 1.0]);
        self.develop(stack, pixels, scale, covers, geometry.size, shadow)
    }

    pub fn picture_of_menu(&mut self, popup: &PopupKind, screen: usize) -> Option<Still> {
        let own = popup.geometry();
        let still = self.picture_around(popup.wl_surface(), own, screen)?;
        let is_plain = bbox_from_surface_tree(popup.wl_surface(), (0, 0)) == own;
        Some(Still { shadow: is_plain.then_some([MENU_CORNER, MENU_REACH]), ..still })
    }

    pub fn picture_of_surface(&mut self, surface: &WlSurface, screen: usize) -> Option<Still> {
        let all = bbox_from_surface_tree(surface, (0, 0));
        self.picture_around(surface, Rectangle::from_size(all.size), screen)
    }

    /// `own` is the part of the surface that counts as the thing itself.
    fn picture_around(&mut self, surface: &WlSurface, own: Rectangle<i32, Logical>, screen: usize) -> Option<Still> {
        let scale = self.screens[screen].scale();
        let all = bbox_from_surface_tree(surface, (0, 0));
        if all.is_empty() || own.is_empty() {
            return None;
        }
        let mut stack = Stack { elements: Vec::new(), sheets: Vec::new() };
        let origin = Point::<f64, Logical>::from((-all.loc.x as f64, -all.loc.y as f64)).to_physical(scale).to_i32_round();
        surface_elements(&mut self.backend.renderer, &self.scene, surface, origin, scale, scale, 1.0, None, None, &mut stack);
        let pixels = all.size.to_f64().to_physical(scale).to_i32_ceil();
        self.develop(stack, pixels, scale, Rectangle::new(all.loc - own.loc, all.size), own.size, None)
    }

    fn develop(
        &mut self,
        stack: Stack,
        pixels: Size<i32, Physical>,
        scale: f64,
        covers: Rectangle<i32, Logical>,
        size: Size<i32, Logical>,
        shadow: Option<[f32; 2]>,
    ) -> Option<Still> {
        if stack.elements.is_empty() || self.graphics_lost {
            return None;
        }
        let Stack { mut elements, sheets } = stack;
        // Solid backgrounds belong in the picture. Others show what is behind, so
        // they are drawn anew in every frame.
        let (solid, clear): (Vec<_>, Vec<_>) = sheets.into_iter().partition(|p| p.sheet.look.colour[3] >= 1.0);
        let renderer = &mut self.backend.renderer;
        for Pending { index, sheet, .. } in solid.into_iter().rev() {
            match self.scene.materials.place(renderer, &sheet, &[], false, PICTURES, pixels, scale) {
                Ok(element) => elements.insert(index, element.into()),
                Err(err) => tracing::warn!("a background is missing in a picture: {err}"),
            }
        }
        self.scene.materials.forget_screen(PICTURES);
        let draw = |renderer: &mut GlesRenderer| -> Result<GlesTexture, Box<dyn std::error::Error>> {
            let mut texture: GlesTexture = renderer.create_buffer(Fourcc::Abgr8888, (pixels.w, pixels.h).into())?;
            let mut target = renderer.bind(&mut texture)?;
            OutputDamageTracker::new(pixels, scale, Transform::Normal)
                .render_output(renderer, &mut target, 0, &elements, [0.0; 4])?;
            drop(target);
            Ok(texture)
        };
        let texture = draw(renderer).inspect_err(|err| tracing::warn!("cannot take a picture of a window: {err}")).ok()?;
        let sheets = clear.into_iter().map(|Pending { sheet, .. }| StillSheet {
            key: sheet.key,
            shape: sheet.shape,
            visible: sheet.visible,
            corners: sheet.corners,
            look: sheet.look,
            unit: sheet.unit,
        });
        Some(Still {
            texture,
            pixels,
            // It was rounded up to whole pixels.
            covers: Frame::new(covers.loc.to_f64(), (pixels.w as f64 / scale, pixels.h as f64 / scale).into()),
            size: size.to_f64(),
            sheets: sheets.collect(),
            shadow,
        })
    }
}

/// Adds the menus that belong to a surface, whose content starts at `content`
/// and which is drawn at `origin`.
#[allow(clippy::too_many_arguments)]
fn popup_elements(
    renderer: &mut GlesRenderer,
    scene: &Scene,
    surface: &WlSurface,
    content: Point<i32, Logical>,
    origin: Point<i32, Physical>,
    view: View,
    (unit, opacity): (f64, f32),
    placement: Option<Placement>,
    shadows: &mut Shadows,
    stack: &mut Stack,
) {
    let scale = view.scale;
    for (popup, offset) in PopupManager::popups_for_surface(surface) {
        let offset: Point<i32, Physical> = (content + offset - popup.geometry().loc).to_physical_precise_round(scale);
        let (first_element, first_sheet) = (stack.elements.len(), stack.sheets.len());
        surface_elements(renderer, scene, popup.wl_surface(), origin + offset, scale, unit, opacity, placement, None, stack);
        // Those that bring a shadow of their own reach past their frame.
        let own = popup.geometry();
        let plain = bbox_from_surface_tree(popup.wl_surface(), (0, 0)) == own;
        if plain && placement.is_none() && matches!(popup, PopupKind::Xdg(_)) && stack.elements.len() > first_element {
            let at = origin + offset + own.loc.to_physical_precise_round(scale);
            let area = Rectangle::new(at, own.size.to_f64().to_physical(scale).to_i32_round());
            let key = (view.screen, Some(popup.wl_surface().id()));
            cast_shadow(shadows, key, scene, area, unit, [opacity, MENU_CORNER, MENU_REACH], first_sheet, stack);
        }
    }
    let is_open = |id: &ObjectId| PopupManager::popups_for_surface(surface).any(|(p, _)| p.wl_surface().id() == *id);
    shadows.retain(|(screen, menu), _| *screen != view.screen || menu.as_ref().is_none_or(is_open));
}

/// Adds the shadow of what was just added. `look` is its strength, corner
/// radius and reach.
#[allow(clippy::too_many_arguments)]
fn cast_shadow(
    shadows: &mut Shadows,
    key: (u32, Option<ObjectId>),
    scene: &Scene,
    area: Rectangle<i32, Physical>,
    unit: f64,
    look: [f32; 3],
    first_own_sheet: usize,
    stack: &mut Stack,
) {
    // It does not darken materials of its own.
    let content_end = stack.elements.len();
    for pending in &mut stack.sheets[first_own_sheet..] {
        if pending.behind == content_end {
            pending.behind = content_end + 1;
        }
    }
    // The shader divides by `unit` again, so the margin need not be whole.
    let margin = (SHADOW_MARGIN * unit).round().max(1.0);
    let unit = margin / SHADOW_MARGIN;
    let margin = margin as i32;
    let shadow = shadows.entry(key).or_insert_with(|| ShaderElement::new(scene.shadow.clone(), false));
    let area = Rectangle::new(
        area.loc - Point::from((margin, margin)),
        area.size + Size::from((2 * margin, 2 * margin)),
    );
    let [strength, corner, reach] = look;
    stack.elements.push(shadow.place(area, [unit as f32, strength, corner, reach]).into());
}

/// Adds a surface, its children and their materials to the scene, front to back.
#[allow(clippy::too_many_arguments)]
fn surface_elements(
    renderer: &mut GlesRenderer,
    scene: &Scene,
    surface: &WlSurface,
    origin: Point<i32, Physical>,
    scale: f64,
    unit: f64,
    opacity: f32,
    placement: Option<Placement>,
    clip: Option<Clip>,
    stack: &mut Stack,
) {
    let view = |states: &SurfaceData| {
        let data = states.data_map.get::<RendererSurfaceStateUserData>()?;
        data.lock().unwrap().view()
    };
    with_surface_tree_downward(
        surface,
        origin.to_f64(),
        |_, states, at| match view(states) {
            Some(view) => TraversalAction::DoChildren(*at + view.offset.to_f64().to_physical(scale)),
            None => TraversalAction::SkipChildren,
        },
        |surface, states, at| {
            let Some(view) = view(states) else { return };
            // Its own app may fade it too.
            let opacity = opacity * states.cached_state.get::<AlphaModifierSurfaceCachedState>().current().multiplier_f32().unwrap_or(1.0);
            let at = *at + view.offset.to_f64().to_physical(scale);
            match WaylandSurfaceRenderElement::from_surface(renderer, surface, states, at, opacity, Kind::Unspecified) {
                Ok(Some(surface)) => stack.elements.push(match (placement, clip.clone()) {
                    (None, None) => surface.into(),
                    (placement, clip) => {
                        let Placement { origin, factor } = placement.unwrap_or(Placement { origin, factor: 1.0.into() });
                        ScaledSurface { surface, origin, factor, program: scene.minify.clone(), clip }.into()
                    }
                }),
                Ok(None) => return,
                Err(err) => return tracing::warn!("cannot show a surface: {err}"),
            }
            // Edges are rounded like those of the content.
            let on_screen = |r: Rectangle<f64, Logical>| {
                let (from, to) = (r.loc.to_physical(scale) + at, (r.loc + r.size).to_physical(scale) + at);
                let place = |p: Point<f64, Physical>| match placement {
                    Some(Placement { origin, factor }) => {
                        ((p - origin.to_f64()).upscale(factor) + origin.to_f64()).to_i32_round::<i32>()
                    }
                    None => p.to_i32_round(),
                };
                let (from, to) = (place(from), place(to));
                Rectangle::new(from, ((to.x - from.x).max(0), (to.y - from.y).max(0)).into())
            };
            let place_in_stack = stack.elements.len();
            let mut cached = states.cached_state.get::<SurfaceMaterials>();
            for material in cached.current().0.iter().rev() {
                let shape = on_screen(material.area);
                let whole = on_screen(Rectangle::from_size(view.dst.to_f64()));
                let Some(visible) = shape.intersection(whole).filter(|r| !r.is_empty()) else { continue };
                stack.sheets.push(Pending {
                    index: place_in_stack,
                    behind: place_in_stack,
                    sheet: Sheet {
                        key: Key::App(material.id.clone()),
                        shape,
                        visible,
                        corners: corners(material.corners.map(|r| r * unit), shape.size),
                        look: look(material.purpose, material.appearance),
                        edge: [0.0; 4],
                        unit,
                        opacity,
                    },
                });
            }
        },
        |_, _, _| true,
    );
}

/// A background in a corner of its window is at least as round as that.
fn round_with(sheet: &mut Sheet, clip: &Clip) {
    let (shape, window) = (sheet.shape, clip.window);
    let near = |a: i32, b: i32| (a - b).abs() <= 1;
    let (left, top) = (near(shape.loc.x, window.loc.x), near(shape.loc.y, window.loc.y));
    let right = near(shape.loc.x + shape.size.w, window.loc.x + window.size.w);
    let bottom = near(shape.loc.y + shape.size.h, window.loc.y + window.size.h);
    let at = [(top, left), (top, right), (bottom, right), (bottom, left)];
    for (corner, (one, other)) in sheet.corners.iter_mut().zip(at) {
        if one && other {
            *corner = corner.max(clip.radius);
        }
    }
    sheet.corners = corners(sheet.corners, shape.size);
}

/// Keeps rounded corners from running into each other.
fn corners(radii: [f64; 4], size: Size<i32, Physical>) -> [f64; 4] {
    let most = size.w.min(size.h) as f64 / 2.0;
    radii.map(|r| r.min(most))
}
