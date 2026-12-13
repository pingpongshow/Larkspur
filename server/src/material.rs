//! Translucent materials: a blurred, tinted picture of what is behind a surface.
//!
//! Each visible material keeps a small picture of the scene behind it. The
//! picture has its own damage tracking, so it is drawn and blurred again only
//! when something behind the material changed, never because of the content on
//! top. It reaches past the material's edges, so that light from outside
//! spills in. Its pixels are aligned to the screen rather than to the window,
//! which keeps the blur calm while a window is dragged.

use std::{collections::HashMap, time::Instant};

use smithay::{
    backend::{
        allocator::Fourcc,
        renderer::{
            damage::{Error as DamageError, OutputDamageTracker},
            element::{Element, Id, Kind, RenderElement},
            gles::{GlesError, GlesFrame, GlesRenderer, GlesTexProgram, GlesTexture, Uniform, UniformName, UniformType},
            utils::{CommitCounter, DamageSet, OpaqueRegions},
            Bind, Frame as _, Offscreen, Renderer, Texture,
        },
    },
    reexports::wayland_server::{
        backend::ObjectId,
        protocol::wl_surface::WlSurface,
        Client, DataInit, Dispatch, DisplayHandle, GlobalDispatch, New, Resource, WEnum, Weak,
    },
    utils::{Buffer, Logical, Physical, Point, Rectangle, Scale, Size, Transform},
    wayland::compositor::{with_states, Cacheable},
};

use crate::{
    settings::dark,
    protocols::material::{
        larkspur_material_manager_v1::{self, LarkspurMaterialManagerV1},
        larkspur_material_v1::{self, Appearance, Kind as Purpose, LarkspurMaterialV1},
    },
    render::SceneElement,
    state::Larkspur,
};

/// How far the blur spreads, in points (the standard deviation of a Gaussian).
const SPREAD: f64 = 30.0;

// MARK: Protocol

/// A material as an app described it.
#[derive(Clone, Debug)]
pub struct Material {
    pub id: ObjectId,
    pub area: Rectangle<f64, Logical>,
    pub corners: [f64; 4],
    pub purpose: Purpose,
    pub appearance: Appearance,
}

/// The materials of a surface, the newest last. Changes wait for a commit.
#[derive(Clone, Default, Debug)]
pub struct SurfaceMaterials(pub Vec<Material>);

impl Cacheable for SurfaceMaterials {
    fn commit(&mut self, _: &DisplayHandle) -> Self {
        self.clone()
    }
    fn merge_into(self, into: &mut Self, _: &DisplayHandle) {
        *into = self;
    }
}

impl GlobalDispatch<LarkspurMaterialManagerV1, ()> for Larkspur {
    fn bind(
        _: &mut Self, _: &DisplayHandle, _: &Client, manager: New<LarkspurMaterialManagerV1>, _: &(),
        init: &mut DataInit<'_, Self>,
    ) {
        init.init(manager, ());
    }
}

impl Dispatch<LarkspurMaterialManagerV1, ()> for Larkspur {
    fn request(
        _: &mut Self, _: &Client, _: &LarkspurMaterialManagerV1, request: larkspur_material_manager_v1::Request,
        _: &(), _: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        if let larkspur_material_manager_v1::Request::CreateMaterial { id, surface } = request {
            let object = init.init(id, surface.downgrade());
            with_states(&surface, |states| {
                states.cached_state.get::<SurfaceMaterials>().pending().0.push(Material {
                    id: object.id(),
                    area: Rectangle::default(),
                    corners: [0.0; 4],
                    purpose: Purpose::Window,
                    appearance: Appearance::Automatic,
                });
            });
        }
    }
}

impl Dispatch<LarkspurMaterialV1, Weak<WlSurface>> for Larkspur {
    fn request(
        _: &mut Self, _: &Client, object: &LarkspurMaterialV1, request: larkspur_material_v1::Request,
        surface: &Weak<WlSurface>, _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_material_v1::{Error, Request};
        let negative = match &request {
            Request::SetArea { width, height, .. } => *width < 0.0 || *height < 0.0,
            Request::SetCorners { top_left, top_right, bottom_right, bottom_left } => {
                [top_left, top_right, bottom_right, bottom_left].iter().any(|r| **r < 0.0)
            }
            _ => false,
        };
        if negative {
            return object.post_error(Error::InvalidArea, "sizes and radii cannot be negative");
        }
        let Ok(surface) = surface.upgrade() else { return };
        with_states(&surface, |states| {
            let mut cached = states.cached_state.get::<SurfaceMaterials>();
            let list = &mut cached.pending().0;
            let Some(index) = list.iter().position(|m| m.id == object.id()) else { return };
            let material = &mut list[index];
            match request {
                Request::SetArea { x, y, width, height } => {
                    material.area = Rectangle::new((x, y).into(), (width, height).into());
                }
                Request::SetCorners { top_left, top_right, bottom_right, bottom_left } => {
                    material.corners = [top_left, top_right, bottom_right, bottom_left];
                }
                // A newer app may name purposes that do not exist yet here.
                Request::SetKind { kind } => {
                    material.purpose = match kind { WEnum::Value(v) => v, WEnum::Unknown(_) => Purpose::Window };
                }
                Request::SetAppearance { appearance } => {
                    material.appearance =
                        match appearance { WEnum::Value(v) => v, WEnum::Unknown(_) => Appearance::Automatic };
                }
                Request::Destroy => {
                    list.remove(index);
                }
            }
        });
    }
}

// MARK: Look

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Look {
    /// Laid over the blurred picture; alpha 1 hides it completely.
    pub colour: [f32; 4],
    /// Makes up for the colour that the tint washes out.
    pub saturation: f32,
    pub spread: f64,
    /// For glass: how wide its rounded rim is, how far that moves the picture,
    /// and how much light it catches.
    pub rim: [f64; 3],
    /// Darkens what is brighter than a shade, or if negative lightens what is
    /// darker, for the sake of text on clear glass.
    pub tame: [f32; 2],
    /// How far in from its border it fades away.
    pub feather: f64,
}

/// Windows are solid, as on a Mac. Only what floats above them is translucent.
pub fn look(purpose: Purpose, appearance: Appearance) -> Look {
    let dark = match appearance {
        Appearance::Light => false,
        Appearance::Dark => true,
        _ => dark(),
    };
    // The translucent tints are strong enough to keep text readable over any background.
    let (light, dark_tint) = match purpose {
        Purpose::Sidebar => ([0.929, 0.929, 0.945, 1.0], [0.161, 0.169, 0.192, 1.0]),
        Purpose::TitleBar => ([0.918, 0.918, 0.933, 1.0], [0.184, 0.192, 0.216, 1.0]),
        // Deep in colour: it takes on that of what is behind.
        Purpose::Menu => ([0.975, 0.975, 0.985, 0.66], [0.030, 0.040, 0.058, 0.62]),
        Purpose::Panel => ([0.960, 0.960, 0.975, 0.46], [0.110, 0.115, 0.135, 0.46]),
        Purpose::Glass => ([1.0, 1.0, 1.0, 0.11], [0.040, 0.045, 0.060, 0.26]),
        Purpose::Tile => ([0.990, 0.990, 1.0, 0.30], [0.040, 0.050, 0.070, 0.20]),
        Purpose::Veil => ([1.0, 1.0, 1.0, 0.0], [0.0, 0.0, 0.0, 0.06]),
        Purpose::MenuBar => ([0.975, 0.975, 0.985, 0.56], [0.090, 0.095, 0.110, 0.56]),
        _ => ([0.965, 0.965, 0.973, 1.0], [0.141, 0.149, 0.169, 1.0]),
    };
    let solid = Look { colour: if dark { dark_tint } else { light }, saturation: 1.7, spread: SPREAD, rim: [0.0; 3], tame: [0.0, 1.0], feather: 0.0 };
    match purpose {
        Purpose::Menu => Look { saturation: 1.6, spread: 20.0, rim: [7.0, 5.0, 0.8], ..solid },
        // Clear glass only softens what is behind it. Nothing could be told
        // apart from white glass on white.
        Purpose::Glass => Look { saturation: 1.25, spread: 5.0, rim: [15.0, 13.0, 1.0], tame: [0.13, 0.55], ..solid },
        Purpose::Tile => {
            Look { saturation: 1.5, spread: 6.0, rim: [10.0, 9.0, 0.95], tame: if dark { [0.52, 0.38] } else { [-0.55, 0.75] }, ..solid }
        }
        Purpose::Veil => Look { saturation: 1.1, spread: 7.0, feather: 30.0, ..solid },
        _ => solid,
    }
}

// MARK: Drawing

/// Identifies a material from one frame to the next.
#[derive(Clone, PartialEq, Eq, Hash, Debug)]
pub enum Key {
    App(ObjectId),
    /// The panel behind minimised windows.
    Shelf,
}

/// A material to draw, in screen pixels.
pub struct Sheet {
    pub key: Key,
    pub shape: Rectangle<i32, Physical>,
    /// The part of `shape` to draw.
    pub visible: Rectangle<i32, Physical>,
    pub corners: [f64; 4],
    pub look: Look,
    /// A hairline just inside the border. Apps draw their own.
    pub edge: [f32; 4],
    /// Screen pixels per point, less for a window that is drawn smaller.
    pub unit: f64,
    pub opacity: f32,
}

/// A texture of which only the top left part is in use, so that small changes
/// in size need no new memory.
#[derive(Debug)]
struct Canvas {
    texture: GlesTexture,
    used: Size<i32, Physical>,
}

impl Canvas {
    fn new(renderer: &mut GlesRenderer, format: Fourcc, used: Size<i32, Physical>) -> Result<Self, GlesError> {
        let round = |v: i32| (v + 31) / 32 * 32;
        let texture = renderer.create_buffer(format, (round(used.w), round(used.h)).into())?;
        Ok(Self { texture, used })
    }

    fn fits(&self, used: Size<i32, Physical>) -> bool {
        let have = self.texture.size();
        let fits = |have: i32, want: i32| want <= have && have <= want * 2 + 64;
        fits(have.w, used.w) && fits(have.h, used.h)
    }

    /// For the shaders' `extent`.
    fn extent(&self) -> Uniform<'static> {
        let size = self.texture.size();
        Uniform::new("extent", [size.w as f32, size.h as f32, self.used.w as f32, self.used.h as f32])
    }
}

/// A blurred picture of one part of the screen.
struct Picture {
    region: Rectangle<i32, Physical>,
    /// The scene itself, at half size or, for a very small blur, at full size.
    scene: Canvas,
    /// Each has half the size of the one before.
    halves: Vec<Canvas>,
    spare: Canvas,
    result: Canvas,
    tracker: OutputDamageTracker,
    /// Screen pixels per texel of the result.
    coarseness: i32,
    sigma: f64,
}

struct Backdrop {
    id: Id,
    commit: CommitCounter,
    last: Option<(Rectangle<i32, Physical>, Size<i32, Physical>, [f64; 4], Look, f32)>,
    picture: Option<Picture>,
    in_use: bool,
}

#[derive(Default)]
pub struct BlurStats {
    pub updates: usize,
    /// When on, waits for the GPU around every update. Only for measuring.
    pub timing: bool,
    pub times: Vec<f32>,
}

pub struct Materials {
    /// By screen.
    backdrops: HashMap<(u32, Key), Backdrop>,
    halve: GlesTexProgram,
    line: GlesTexProgram,
    finish: GlesTexProgram,
    /// Stands in where no picture is needed.
    blank: GlesTexture,
    format: Fourcc,
    pub stats: BlurStats,
}

impl Materials {
    pub fn new(renderer: &mut GlesRenderer) -> Result<Self, GlesError> {
        let mut compile = |source: &str, names: &[(&'static str, UniformType)]| {
            let source = format!("{}{source}", include_str!("texture.glsl"));
            let mut uniforms = vec![UniformName::new("extent", UniformType::_4f)];
            uniforms.extend(names.iter().map(|(name, kind)| UniformName::new(*name, *kind)));
            renderer.compile_custom_texture_shader(source, &uniforms)
        };
        let halve = compile(include_str!("blur_halve.frag"), &[])?;
        let line = compile(
            include_str!("blur_line.frag"),
            &[("direction", UniformType::_2f), ("sigma", UniformType::_1f)],
        )?;
        let finish = compile(
            include_str!("material.frag"),
            &[
                ("to_sheet", UniformType::_4f), ("sheet", UniformType::_2f), ("corners", UniformType::_4f),
                ("colour", UniformType::_4f), ("edge", UniformType::_4f), ("saturation", UniformType::_1f),
                ("rim", UniformType::_4f), ("tame", UniformType::_2f), ("feather", UniformType::_1f),
            ],
        )?;
        // Ten bits for each colour keep wide gradients free of bands.
        let (blank, format) = match Self::blank(renderer, Fourcc::Abgr2101010) {
            Ok(blank) => (blank, Fourcc::Abgr2101010),
            Err(err) => {
                tracing::info!("blurring with 8 bits per colour: {err}");
                (Self::blank(renderer, Fourcc::Abgr8888)?, Fourcc::Abgr8888)
            }
        };
        Ok(Self { backdrops: HashMap::new(), halve, line, finish, blank, format, stats: BlurStats::default() })
    }

    /// Blurs an empty scene. Used to prepare the GPU for the real thing.
    pub fn sample(&mut self, renderer: &mut GlesRenderer, size: Size<i32, Physical>) -> Result<MaterialElement, GlesError> {
        let all = Rectangle::from_size(size);
        let sheet = Sheet {
            key: Key::Shelf,
            shape: all,
            visible: all,
            corners: [8.0; 4],
            look: look(Purpose::Panel, Appearance::Automatic),
            edge: [0.0; 4],
            unit: 1.0,
            opacity: 1.0,
        };
        let element = self.place(renderer, &sheet, &[], true, 0, size, 1.0).map_err(|err| match err {
            DamageError::Rendering(err) => err,
            DamageError::OutputNoMode(_) => unreachable!("the size is given"),
        });
        self.forget();
        self.stats = BlurStats::default();
        element
    }

    /// The format that blurred pictures are drawn in, and a small texture.
    pub fn format(&self) -> (Fourcc, GlesTexture) {
        (self.format, self.blank.clone())
    }

    fn blank(renderer: &mut GlesRenderer, format: Fourcc) -> Result<GlesTexture, GlesError> {
        let mut texture: GlesTexture = renderer.create_buffer(format, (1, 1).into())?;
        let mut target = renderer.bind(&mut texture)?;
        let mut frame = renderer.render(&mut target, (1, 1).into(), Transform::Normal)?;
        frame.clear([1.0; 4].into(), &[Rectangle::from_size((1, 1).into())])?;
        let _ = frame.finish()?;
        drop(target);
        Ok(texture)
    }

    /// Starts over, as if every material were new.
    pub fn forget(&mut self) {
        self.backdrops.clear();
    }

    pub fn count(&self) -> (usize, usize) {
        (self.backdrops.len(), self.backdrops.values().filter(|b| b.picture.is_some()).count())
    }

    /// Frees what materials that are gone or hidden used.
    pub fn end_frame(&mut self, screen: u32) {
        self.backdrops.retain(|(on, _), backdrop| *on != screen || std::mem::take(&mut backdrop.in_use));
    }

    pub fn forget_screen(&mut self, screen: u32) {
        self.backdrops.retain(|(on, _), _| *on != screen);
    }

    /// Brings a material up to date with the scene behind it, given from back to front.
    /// `is_seen` is false while something opaque covers all of it.
    #[allow(clippy::too_many_arguments)]
    pub fn place(
        &mut self,
        renderer: &mut GlesRenderer,
        sheet: &Sheet,
        behind: &[SceneElement],
        is_seen: bool,
        on: u32,
        screen: Size<i32, Physical>,
        scale: f64,
    ) -> Result<MaterialElement, DamageError<GlesError>> {
        let backdrop = self.backdrops.entry((on, sheet.key.clone())).or_insert_with(|| Backdrop {
            id: Id::new(),
            commit: CommitCounter::default(),
            last: None,
            picture: None,
            in_use: true,
        });
        backdrop.in_use = true;
        let offset = Rectangle::new(sheet.visible.loc - sheet.shape.loc, sheet.visible.size);
        let now = (offset, sheet.shape.size, sheet.corners, sheet.look, sheet.opacity);
        let mut changed = backdrop.last.replace(now) != Some(now);

        if sheet.look.colour[3] >= 1.0 || !is_seen {
            backdrop.picture = None;
        } else {
            let started = self.stats.timing.then(|| {
                let _ = renderer.with_context(|gl| unsafe { gl.Finish() });
                Instant::now()
            });
            let programs = (&self.halve, &self.line);
            let updated = update(
                renderer, programs, self.format, &mut backdrop.picture,
                sheet.visible, sheet.unit * sheet.look.spread, behind, screen, scale,
            )?;
            if updated {
                changed = true;
                self.stats.updates += 1;
                if let Some(started) = started {
                    let _ = renderer.with_context(|gl| unsafe { gl.Finish() });
                    self.stats.times.push(started.elapsed().as_secs_f32() * 1000.0);
                }
            }
        }
        if changed {
            backdrop.commit.increment();
        }

        let (texture, extent, src) = match &backdrop.picture {
            Some(picture) => {
                let canvas = &picture.result;
                let per_texel = picture.coarseness as f64;
                let at = (sheet.visible.loc - picture.region.loc).to_f64();
                let src = Rectangle::new(
                    (at.x / per_texel, at.y / per_texel).into(),
                    (sheet.visible.size.w as f64 / per_texel, sheet.visible.size.h as f64 / per_texel).into(),
                );
                (canvas.texture.clone(), canvas.extent(), src)
            }
            None => (
                self.blank.clone(),
                Uniform::new("extent", [1.0f32; 4]),
                Rectangle::from_size((1.0, 1.0).into()),
            ),
        };
        let (w, h) = (sheet.visible.size.w as f64 / src.size.w, sheet.visible.size.h as f64 / src.size.h);
        Ok(MaterialElement {
            id: backdrop.id.clone(),
            commit: backdrop.commit,
            area: sheet.visible,
            offset: offset.loc,
            shape: sheet.shape.size,
            corners: sheet.corners,
            opacity: sheet.opacity,
            is_solid: sheet.look.feather == 0.0,
            texture,
            src,
            program: self.finish.clone(),
            uniforms: vec![
                extent,
                Uniform::new(
                    "to_sheet",
                    [
                        w as f32, h as f32,
                        (offset.loc.x as f64 - src.loc.x * w) as f32, (offset.loc.y as f64 - src.loc.y * h) as f32,
                    ],
                ),
                Uniform::new("sheet", [sheet.shape.size.w as f32, sheet.shape.size.h as f32]),
                Uniform::new("corners", sheet.corners.map(|r| r as f32)),
                Uniform::new("colour", sheet.look.colour),
                Uniform::new("edge", sheet.edge),
                Uniform::new("saturation", sheet.look.saturation),
                Uniform::new("rim", {
                    let [width, bend, light] = sheet.look.rim;
                    [(width * sheet.unit) as f32, (bend * sheet.unit) as f32, sheet.unit as f32, light as f32]
                }),
                Uniform::new("tame", sheet.look.tame),
                Uniform::new("feather", (sheet.look.feather * sheet.unit) as f32),
            ],
        })
    }
}

/// How many times to halve the picture for a blur this wide, so that what is
/// left to blur spans only a few texels.
fn halvings(sigma: f64) -> u32 {
    ((sigma / 2.5).log2().floor().max(0.0) as u32).min(6)
}

/// The part of the screen that shows through a material: wide enough for the
/// blur, and starting on a whole texel of the last level.
fn region(area: Rectangle<i32, Physical>, sigma: f64, unit: i32, screen: Size<i32, Physical>) -> Rectangle<i32, Physical> {
    let margin = (sigma * 2.6).ceil() as i32 + unit;
    let down = |v: i32| v.div_euclid(unit) * unit;
    let up = |v: i32| -down(-v);
    let left = down(area.loc.x - margin).max(0);
    let top = down(area.loc.y - margin).max(0);
    let right = up(area.loc.x + area.size.w + margin).min(screen.w);
    let bottom = up(area.loc.y + area.size.h + margin).min(screen.h);
    Rectangle::new((left, top).into(), ((right - left).max(1), (bottom - top).max(1)).into())
}

/// Draws the scene behind `area` and blurs it, unless nothing changed there.
/// `behind` goes from back to front.
/// Returns whether the picture changed.
#[allow(clippy::too_many_arguments)]
fn update(
    renderer: &mut GlesRenderer,
    programs: (&GlesTexProgram, &GlesTexProgram),
    format: Fourcc,
    picture: &mut Option<Picture>,
    area: Rectangle<i32, Physical>,
    sigma: f64,
    behind: &[SceneElement],
    screen: Size<i32, Physical>,
    scale: f64,
) -> Result<bool, DamageError<GlesError>> {
    let halvings = halvings(sigma);
    let region = region(area, sigma, 1 << halvings, screen);
    let first = halvings.min(1);
    let size = |n: u32| -> Size<i32, Physical> {
        let part = |v: i32| (v + (1 << n) - 1) >> n;
        (part(region.size.w), part(region.size.h)).into()
    };

    // Keep the canvases where they fit.
    let fits = picture.as_ref().is_some_and(|p| {
        p.coarseness == 1 << halvings && p.scene.fits(size(first)) && p.result.fits(size(halvings))
    });
    let mut fresh = !fits;
    if !fits {
        let mut canvas = |n| Canvas::new(renderer, format, size(n)).map_err(DamageError::Rendering);
        *picture = Some(Picture {
            region,
            scene: canvas(first)?,
            halves: (first + 1..=halvings).map(&mut canvas).collect::<Result<_, _>>()?,
            spare: canvas(halvings)?,
            result: canvas(halvings)?,
            tracker: OutputDamageTracker::new(size(first), scale, Transform::Normal),
            coarseness: 1 << halvings,
            sigma,
        });
    }
    let picture = picture.as_mut().unwrap();
    if picture.scene.used != size(first) {
        picture.tracker = OutputDamageTracker::new(size(first), scale, Transform::Normal);
        fresh = true;
    }
    picture.scene.used = size(first);
    for (canvas, n) in picture.halves.iter_mut().zip(first + 1..) {
        canvas.used = size(n);
    }
    picture.spare.used = size(halvings);
    picture.result.used = size(halvings);

    let elements: Vec<Behind> =
        behind.iter().rev().map(|element| Behind { element, origin: region.loc, factor: 1.0 / (1 << first) as f64 }).collect();
    let mut target = renderer.bind(&mut picture.scene.texture).map_err(DamageError::Rendering)?;
    let age = if fresh { 0 } else { 1 };
    let drawn = picture
        .tracker
        .render_output(renderer, &mut target, age, &elements, [0.0, 0.0, 0.0, 1.0])?
        .damage
        .is_some();
    drop(target);
    if !drawn && !fresh && picture.region == region && picture.sigma == sigma {
        return Ok(false);
    }
    picture.region = region;
    picture.sigma = sigma;
    // The last row and column may lie partly outside the screen, where nothing
    // was drawn; leave them out.
    let whole = |v: i32| (v >> first).max(1);
    let filled = Size::from((whole(region.size.w), whole(region.size.h)));
    blur(renderer, programs, picture, filled).map_err(DamageError::Rendering)?;
    Ok(true)
}

fn blur(
    renderer: &mut GlesRenderer,
    (halve, line): (&GlesTexProgram, &GlesTexProgram),
    picture: &mut Picture,
    filled: Size<i32, Physical>,
) -> Result<(), GlesError> {
    let mut from = &picture.scene;
    let mut limit = filled;
    for to in &mut picture.halves {
        pass(renderer, from, limit, to, 2.0, halve, vec![])?;
        limit = to.used;
        from = to;
    }
    // Halving and enlarging already blur a little.
    let left = (picture.sigma / picture.coarseness as f64).powi(2) - 0.75;
    let sigma = Uniform::new("sigma", left.max(0.05).sqrt() as f32);
    let across = vec![Uniform::new("direction", [1.0f32, 0.0]), sigma.clone()];
    pass(renderer, from, limit, &mut picture.spare, 1.0, line, across)?;
    let down = vec![Uniform::new("direction", [0.0f32, 1.0]), sigma];
    pass(renderer, &picture.spare, picture.spare.used, &mut picture.result, 1.0, line, down)
}

/// Fills `to` with a filtered copy of `from`, `ratio` texels to each pixel.
/// Only the texels within `limit` are read.
fn pass(
    renderer: &mut GlesRenderer,
    from: &Canvas,
    limit: Size<i32, Physical>,
    to: &mut Canvas,
    ratio: f64,
    program: &GlesTexProgram,
    mut uniforms: Vec<Uniform<'static>>,
) -> Result<(), GlesError> {
    let have = from.texture.size();
    uniforms.push(Uniform::new("extent", [have.w as f32, have.h as f32, limit.w as f32, limit.h as f32]));
    let all = Rectangle::from_size(to.used);
    let src = Rectangle::from_size((to.used.w as f64 * ratio, to.used.h as f64 * ratio).into());
    let mut target = renderer.bind(&mut to.texture)?;
    let mut frame = renderer.render(&mut target, all.size, Transform::Normal)?;
    let opaque = [all];
    frame.render_texture_from_to(
        &from.texture, src, all, &[all], &opaque, Transform::Normal, 1.0, Some(program), &uniforms,
    )?;
    let _ = frame.finish()?;
    Ok(())
}

/// An element of the scene as drawn into a picture: moved and made smaller.
struct Behind<'a> {
    element: &'a SceneElement,
    origin: Point<i32, Physical>,
    factor: f64,
}

impl Element for Behind<'_> {
    fn id(&self) -> &Id {
        self.element.id()
    }
    fn current_commit(&self) -> CommitCounter {
        self.element.current_commit()
    }
    fn src(&self) -> Rectangle<f64, Buffer> {
        self.element.src()
    }
    fn transform(&self) -> Transform {
        self.element.transform()
    }
    fn geometry(&self, scale: Scale<f64>) -> Rectangle<i32, Physical> {
        let mut g = self.element.geometry(scale);
        g.loc -= self.origin;
        // Round the edges, not the size, so neighbouring parts never gap.
        let edge = |v: i32| (v as f64 * self.factor).round() as i32;
        let (left, top) = (edge(g.loc.x), edge(g.loc.y));
        let (right, bottom) = (edge(g.loc.x + g.size.w), edge(g.loc.y + g.size.h));
        Rectangle::new((left, top).into(), ((right - left).max(1), (bottom - top).max(1)).into())
    }
    fn damage_since(&self, scale: Scale<f64>, commit: Option<CommitCounter>) -> DamageSet<i32, Physical> {
        let grow = |r: Rectangle<i32, Physical>| {
            let mut r = r.to_f64().upscale(self.factor).to_i32_up::<i32>();
            // Shrinking spreads a changed pixel into its neighbours.
            r.loc -= Point::from((1, 1));
            r.size += (2, 2).into();
            r
        };
        self.element.damage_since(scale, commit).into_iter().map(grow).collect()
    }
    fn opaque_regions(&self, scale: Scale<f64>) -> OpaqueRegions<i32, Physical> {
        let shrink = |r: Rectangle<i32, Physical>| {
            // Only pixels that are covered completely; one more is left out
            // because the element itself was rounded.
            let low = |v: i32| (v as f64 * self.factor).ceil() as i32 + 1;
            let high = |v: i32| (v as f64 * self.factor).floor() as i32 - 1;
            let (left, top) = (low(r.loc.x), low(r.loc.y));
            let (right, bottom) = (high(r.loc.x + r.size.w), high(r.loc.y + r.size.h));
            (right > left && bottom > top)
                .then(|| Rectangle::new((left, top).into(), (right - left, bottom - top).into()))
        };
        self.element.opaque_regions(scale).into_iter().filter_map(shrink).collect()
    }
    fn alpha(&self) -> f32 {
        self.element.alpha()
    }
    fn kind(&self) -> Kind {
        self.element.kind()
    }
}

impl RenderElement<GlesRenderer> for Behind<'_> {
    fn draw(
        &self,
        frame: &mut GlesFrame<'_, '_>,
        src: Rectangle<f64, Buffer>,
        dst: Rectangle<i32, Physical>,
        damage: &[Rectangle<i32, Physical>],
        opaque: &[Rectangle<i32, Physical>],
    ) -> Result<(), GlesError> {
        self.element.draw(frame, src, dst, damage, opaque)
    }
}

/// A material ready to be drawn.
#[derive(Debug)]
pub struct MaterialElement {
    id: Id,
    commit: CommitCounter,
    area: Rectangle<i32, Physical>,
    /// Where `area` lies within the whole sheet.
    offset: Point<i32, Physical>,
    shape: Size<i32, Physical>,
    corners: [f64; 4],
    opacity: f32,
    is_solid: bool,
    texture: GlesTexture,
    src: Rectangle<f64, Buffer>,
    program: GlesTexProgram,
    uniforms: Vec<Uniform<'static>>,
}

impl Element for MaterialElement {
    fn id(&self) -> &Id {
        &self.id
    }
    fn current_commit(&self) -> CommitCounter {
        self.commit
    }
    fn src(&self) -> Rectangle<f64, Buffer> {
        self.src
    }
    fn geometry(&self, _: Scale<f64>) -> Rectangle<i32, Physical> {
        self.area
    }
    /// It replaces what is behind it, except around its corners.
    fn opaque_regions(&self, _: Scale<f64>) -> OpaqueRegions<i32, Physical> {
        if self.opacity < 1.0 || !self.is_solid {
            return OpaqueRegions::default();
        }
        solid_parts(self.shape, self.corners)
            .into_iter()
            .filter_map(|part| {
                let mut part = part.intersection(Rectangle::new(self.offset, self.area.size))?;
                part.loc -= self.offset;
                (!part.is_empty()).then_some(part)
            })
            .collect()
    }
}

/// What a rounded rectangle covers completely: its middle, top and bottom.
fn solid_parts(size: Size<i32, Physical>, corners: [f64; 4]) -> [Rectangle<i32, Physical>; 3] {
    let [tl, tr, br, bl] = corners.map(|r| r.ceil() as i32);
    let (top, bottom) = (tl.max(tr), bl.max(br));
    let band = |x: i32, y: i32, right: i32, below: i32| {
        Rectangle::new((x, y).into(), ((right - x).max(0), (below - y).max(0)).into())
    };
    [
        band(0, top, size.w, size.h - bottom),
        band(tl, 0, size.w - tr, top),
        band(bl, size.h - bottom, size.w - br, size.h),
    ]
}

impl RenderElement<GlesRenderer> for MaterialElement {
    fn draw(
        &self,
        frame: &mut GlesFrame<'_, '_>,
        src: Rectangle<f64, Buffer>,
        dst: Rectangle<i32, Physical>,
        damage: &[Rectangle<i32, Physical>],
        opaque: &[Rectangle<i32, Physical>],
    ) -> Result<(), GlesError> {
        frame.render_texture_from_to(
            &self.texture, src, dst, damage, opaque, Transform::Normal, self.opacity, Some(&self.program), &self.uniforms,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn screen() -> Size<i32, Physical> {
        (1920, 1080).into()
    }

    fn rect(x: i32, y: i32, w: i32, h: i32) -> Rectangle<i32, Physical> {
        Rectangle::new((x, y).into(), (w, h).into())
    }

    #[test]
    fn blur_left_for_the_last_level_spans_few_texels() {
        for sigma in [2.6, 5.0, 30.0, 45.0, 60.0, 120.0] {
            let left = sigma / f64::from(1 << halvings(sigma));
            assert!((2.5..5.0).contains(&left), "{sigma}: {left}");
        }
        assert_eq!(halvings(1.0), 0);
    }

    #[test]
    fn picture_holds_still_while_a_window_moves_a_little() {
        let at = |x: i32| region(rect(x, 400, 300, 38), 30.0, 8, screen());
        assert_eq!(at(400), at(401));
        assert_eq!(at(400).loc.x % 8, 0);
        assert!(at(400).contains_rect(rect(400 - 78, 400 - 78, 300 + 156, 38 + 156)));
    }

    #[test]
    fn picture_stays_on_the_screen() {
        let all = rect(0, 0, 1920, 1080);
        for area in [rect(-50, -10, 300, 38), rect(1800, 1060, 300, 200)] {
            assert!(all.contains_rect(region(area, 30.0, 8, screen())));
        }
    }

    #[test]
    fn only_corners_are_not_solid() {
        let parts = solid_parts((100, 38).into(), [12.0, 12.0, 0.0, 0.0]);
        let area: i32 = parts.iter().map(|r| r.size.w * r.size.h).sum();
        assert_eq!(area, 100 * 38 - 2 * 12 * 12);
    }
}
