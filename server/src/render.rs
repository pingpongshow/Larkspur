//! Draws the scene: cursor, windows with server-side shadows, wallpaper.

use std::{
    collections::HashMap,
    path::PathBuf,
    time::{Duration, Instant},
};

use calloop::timer::{TimeoutAction, Timer};
use smithay::{
    backend::{
        allocator::Fourcc,
        renderer::{
            damage::Error as DamageError,
            element::{
                memory::MemoryRenderBufferRenderElement,
                surface::{render_elements_from_surface_tree, WaylandSurfaceRenderElement},
                Element, Kind, RenderElement,
            },
            gles::{
                GlesError, GlesPixelProgram, GlesRenderer, GlesTarget, GlesTexProgram, GlesTexture, Uniform, UniformName,
                UniformType,
            },
            utils::RendererSurfaceStateUserData,
            Bind, ExportMem, Frame as _, Offscreen, Renderer,
        },
    },
    desktop::{
        layer_map_for_output,
        utils::{bbox_from_surface_tree, send_frames_surface_tree},
        PopupKind, PopupManager, Space,
    },
    input::pointer::{CursorIcon, CursorImageStatus, CursorImageSurfaceData},
    reexports::{
        drm::control::crtc,
        wayland_server::{backend::ObjectId, protocol::wl_surface::WlSurface, Resource},
    },
    utils::{IsAlive, Logical, Physical, Point, Rectangle, Scale, Size, Transform},
    wayland::compositor::{with_states, with_surface_tree_downward, SurfaceData, TraversalAction},
};

use crate::{
    cursor::{self, Cursors},
    elements::{Clip, ScaledSurface, ShaderElement},
    frame::{self, Picture},
    material::{look, Key, MaterialElement, Materials, Sheet, SurfaceMaterials},
    protocols::material::larkspur_material_v1::{Appearance, Kind as Purpose},
    screens::{Screen, Target, View, UNSEEN},
    spring::Frame,
    state::Larkspur,
    window::Window,
    windows::{state, Mode},
};

/// Space around a window that its shadow may cover. Matches `shadow.frag`.
const SHADOW_MARGIN: f64 = 60.0;
const WINDOW_CORNER: f32 = 12.0;
/// Menus lie closer to what is below them, so their shadow is smaller.
const MENU_CORNER: f32 = 10.0;
const MENU_REACH: f32 = 0.45;

smithay::backend::renderer::element::render_elements! {
    pub SceneElement<=GlesRenderer>;
    Surface = WaylandSurfaceRenderElement<GlesRenderer>,
    Scaled = ScaledSurface,
    Shader = ShaderElement,
    Material = MaterialElement,
    Frame = Picture,
    Cursor = MemoryRenderBufferRenderElement<GlesRenderer>,
}

pub struct Scene {
    shadow: GlesPixelProgram,
    minify: GlesTexProgram,
    rounded: GlesTexProgram,
    wallpaper: GlesPixelProgram,
    pub materials: Materials,
    cursors: Cursors,
    started: Instant,
}

impl Scene {
    pub fn new(renderer: &mut GlesRenderer) -> Result<Self, GlesError> {
        let params = [UniformName::new("params", UniformType::_4f)];
        let mut compile = |source: &str| renderer.compile_custom_pixel_shader(source, &params);
        let shadow = compile(include_str!("shadow.frag"))?;
        let wallpaper = compile(include_str!("wallpaper.frag"))?;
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
                    UniformName::new("shape", UniformType::_2f),
                    UniformName::new("edge", UniformType::_4f),
                ],
            )?,
            wallpaper,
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
        let shaders = [shadow.place(all, [0.5, 1.0, WINDOW_CORNER, 1.0]), self.wallpaper().place(all, [0.0; 4])];
        let src = Rectangle::from_size((1.0, 1.0).into());
        let cut = [
            Uniform::new("pixel", [1.0f32 / 64.0; 2]),
            Uniform::new("taps", 1.0f32),
            Uniform::new("to_window", [64.0f32, 64.0, 0.0, 0.0]),
            Uniform::new("window", [64.0f32; 2]),
            Uniform::new("shape", [WINDOW_CORNER, 1.0]),
            Uniform::new("edge", [0.0f32; 4]),
        ];
        let shrink = [Uniform::new("pixel", [1.0f32 / 64.0; 2]), Uniform::new("taps", 2.0f32)];

        for format in [Fourcc::Argb8888, picture_format] {
            let mut canvas: GlesTexture = renderer.create_buffer(format, (size.w, size.h).into())?;
            let mut target = renderer.bind(&mut canvas)?;
            let mut frame = renderer.render(&mut target, size, Transform::Normal)?;
            // With and without blending, which drivers treat as two shaders.
            for opaque in [&[][..], &[all][..]] {
                for element in &shaders {
                    element.draw(&mut frame, element.src(), all, &[all], opaque)?;
                }
                material.draw(&mut frame, material.src(), all, &[all], opaque)?;
                for (program, uniforms) in [(None, &[][..]), (Some(&self.minify), &shrink[..]), (Some(&self.rounded), &cut[..])] {
                    frame.render_texture_from_to(
                        &texture, src, all, &[all], opaque, Transform::Normal, 1.0, program, uniforms,
                    )?;
                }
            }
            let _ = frame.finish()?;
        }
        renderer.with_context(|gl| unsafe { gl.Finish() })?;
        Ok(())
    }

    /// Each screen has one, as they differ in size.
    pub fn wallpaper(&self) -> ShaderElement {
        ShaderElement::new(self.wallpaper.clone(), true)
    }

    fn cursor(
        &mut self,
        renderer: &mut GlesRenderer,
        icon: CursorIcon,
        pos: Point<f64, Logical>,
        view: View,
    ) -> Result<SceneElement, GlesError> {
        let scale = view.scale;
        let phase = (self.started.elapsed().as_millis() / 40) as usize;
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

impl Larkspur {
    /// Draws every screen that needs it and is done with its last frame.
    pub fn render_if_needed(&mut self) {
        if !self.backend.drm.is_active() || self.graphics_lost {
            return;
        }
        self.spread_redraw();
        for i in 0..self.screens.len() {
            if self.screens[i].needs_redraw && !self.screens[i].frame_pending {
                self.draw_screen(i);
            }
        }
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
        self.animating = self.advance_windows(dt);
        self.needs_redraw |= self.animating;
        self.spread_redraw();
        self.screens[i].needs_redraw = self.animating;
        let drawn = self.render(i);
        let on_display = matches!(self.screens[i].target, Target::Display { .. });
        match drawn {
            Ok(true) if on_display => {
                self.screens[i].frame_pending = true;
                self.stats.drawn(started.elapsed());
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
        for window in self.all_windows() {
            let mut st = state(window);
            st.shadows.clear();
            st.bars.clear();
        }
        for screen in self.screens.iter_mut() {
            screen.forget_graphics(self.scene.wallpaper());
        }
        drop(old);
        self.reset_screens();
        tracing::info!("drawing again");
    }

    /// Returns whether there is a new picture. A display has then been sent it.
    fn render(&mut self, i: usize) -> Result<bool, Box<dyn std::error::Error>> {
        let (elements, pointer) = self.build_scene(i)?;
        self.fulfil_captures(i, &elements, pointer);
        let covered = self.is_covered(i);
        let screen = &mut self.screens[i];
        let renderer = &mut self.backend.renderer;
        let photo = self.screenshot.take_if(|(id, _)| *id == screen.id).map(|(_, path)| path);
        let size = screen.pixels();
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

    /// Elements in front-to-back order, and how many of them are the pointer.
    fn build_scene(&mut self, i: usize) -> Result<(Vec<SceneElement>, usize), Box<dyn std::error::Error>> {
        let screen = &self.screens[i];
        let view = View {
            screen: screen.id,
            area: self.area(i).to_f64(),
            scale: screen.scale(),
            pixels: screen.pixels(),
        };
        let mut stack = Stack { elements: self.cursor_elements(view)?, sheets: Vec::new() };
        let pointer = stack.elements.len();
        let is_missing = self.shell.dock.is_missing();
        let shelf_visible = is_missing && !self.shelf_is_hidden();
        let mut dock_is_drawn = false;
        let layers = self.layers_on(i);
        let renderer = &mut self.backend.renderer;

        for (layer, at) in layers {
            let origin = view.point(at).to_i32_round();
            let surface = layer.wl_surface();
            let shadows = self.shell.shadows.entry(surface.id()).or_default();
            popup_elements(renderer, &self.scene, surface, Point::default(), origin, view, (view.scale, 1.0), None, shadows, &mut stack);
            let (first_sheet, first_element) = (stack.sheets.len(), stack.elements.len() + 1);
            surface_elements(renderer, &self.scene, surface, origin, view.scale, view.scale, 1.0, None, None, &mut stack);
            if self.shell.dock.is_dock(surface) && stack.elements.len() >= first_element {
                // Minimized windows lie between the Dock and what is on it.
                let mut sheets = stack.sheets.split_off(first_sheet);
                let before = stack.elements.len();
                for window in &self.shelf {
                    window_elements(&self.space, window, renderer, &self.scene, view, &mut stack);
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
            let moving = state(window).visual.is_some_and(|v| !v.settled());
            let waits = !is_missing && self.shell.dock.dock.is_none();
            if shelf_visible || waits || moving {
                window_elements(&self.space, window, renderer, &self.scene, view, &mut stack);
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
        for window in self.space.elements().rev() {
            window_elements(&self.space, window, renderer, &self.scene, view, &mut stack);
        }
        let wallpaper = self.screens[i].wallpaper.place(Rectangle::from_size(view.pixels), [0.0; 4]);
        stack.elements.push(wallpaper.into());
        Ok((stack.finish(renderer, &mut self.scene.materials, view)?, pointer))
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
        done.extend(elements.into_iter().rev());
        done.reverse();
        materials.end_frame(view.screen);
        Ok(done)
    }
}
/// Where the content of a surface goes on screen. Normally that is simply its
/// position; a window in motion is also scaled around `origin`.
#[derive(Clone, Copy)]
struct Placement {
    origin: Point<i32, Physical>,
    factor: Scale<f64>,
}

/// Adds a window and its shadow to the scene, front to back.
fn window_elements(
    space: &Space<Window>,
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
    let (content, bar) = (window.content(), window.bar());
    let scale = view.scale;
    let mut st = state(window);
    // Everything it draws, with its menus and shadow.
    let Some(location) = st.shown.or_else(|| Some(space.element_location(window)?.to_f64())).or(st.visual.map(|v| v.rect().loc)) else { return };
    let mut reach = window.bbox_with_popups().to_f64();
    reach.loc += location - geometry.loc.to_f64();
    let reach = st.visual.map_or(reach, |v| reach.merge(v.rect()));
    let margin = Point::from((SHADOW_MARGIN, SHADOW_MARGIN));
    if !Frame::new(reach.loc - margin, reach.size + (2.0 * SHADOW_MARGIN, 2.0 * SHADOW_MARGIN).into()).overlaps(view.area) {
        return;
    }
    let (area, unit, origin, placement) = if let (Some(visual), None) = (st.visual, st.shown) {
        let area = view.rect(visual.rect());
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

    let opacity = st.opacity.value.clamp(0.0, 1.0) as f32;
    let surface = window.surface().wl_surface();
    popup_elements(renderer, scene, surface, content.loc, origin, view, (unit, opacity), placement, &mut st.shadows, stack);
    let first_own_sheet = stack.sheets.len();
    let mut clip = None;
    if bar > 0 {
        drop(st);
        // Up to where the content starts, however both were rounded.
        let factor = placement.map_or(Scale::from(1.0), |p| p.factor);
        let height = (origin.y - area.loc.y).max(1);
        let still = if placement.is_some() { view.rect(Rectangle::from_size(geometry.size.to_f64())).size.w } else { area.size.w };
        let on_screen = Rectangle::new(area.loc, (area.size.w, (height as f64 * factor.y).round() as i32).into());
        match frame::place(renderer, window, view.screen, (still, height).into(), on_screen, scale, opacity) {
            Ok(picture) => stack.elements.push(picture.into()),
            Err(err) => tracing::warn!("cannot draw a title bar: {err}"),
        }
        st = state(window);
        clip = Some(Clip {
            window: area,
            radius: WINDOW_CORNER as f64 * unit,
            edge_width: unit / scale.max(1.0),
            edge: frame::colors().edge,
            program: scene.rounded.clone(),
        });
    }
    surface_elements(renderer, scene, surface, origin, scale, unit, opacity, placement, clip, stack);

    // An app that draws outside its own frame brings its own shadow, and one
    // that covers the screen has nothing to cast it on.
    if window.bbox() != geometry || (st.mode == Mode::Fullscreen && st.visual.is_none()) {
        return;
    }
    let strength = (0.6 + 0.4 * st.emphasis.value as f32) * opacity;
    cast_shadow(&mut st.shadows, (view.screen, None), scene, area, unit, [strength, WINDOW_CORNER, 1.0], first_own_sheet, stack);
}

/// By screen; those of menus also by their surface.
type Shadows = HashMap<(u32, Option<ObjectId>), ShaderElement>;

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

/// Keeps rounded corners from running into each other.
fn corners(radii: [f64; 4], size: Size<i32, Physical>) -> [f64; 4] {
    let most = size.w.min(size.h) as f64 / 2.0;
    radii.map(|r| r.min(most))
}
