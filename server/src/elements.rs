//! Render elements of our own.

use smithay::{
    backend::renderer::{
        element::{surface::{WaylandSurfaceRenderElement, WaylandSurfaceTexture}, Element, Id, Kind, RenderElement, UnderlyingStorage},
        gles::{GlesError, GlesFrame, GlesPixelProgram, GlesRenderer, GlesTexProgram, Uniform},
        utils::{CommitCounter, DamageSet, OpaqueRegions},
        Texture,
    },
    utils::{Buffer, Physical, Point, Rectangle, Scale, Size, Transform},
};

/// A rectangle filled by a pixel shader, positioned in exact screen pixels.
#[derive(Clone, Debug)]
pub struct ShaderElement {
    shader: GlesPixelProgram,
    id: Id,
    commit: CommitCounter,
    area: Rectangle<i32, Physical>,
    params: [f32; 4],
    opaque: bool,
}

impl ShaderElement {
    pub fn new(shader: GlesPixelProgram, opaque: bool) -> Self {
        Self {
            shader,
            id: Id::new(),
            commit: CommitCounter::default(),
            area: Rectangle::default(),
            params: [0.0; 4],
            opaque,
        }
    }

    /// The element to draw this frame. Keeping `self` between frames lets
    /// damage tracking see when nothing changed.
    pub fn place(&mut self, area: Rectangle<i32, Physical>, params: [f32; 4]) -> Self {
        if self.area.size != area.size || self.params != params {
            self.commit.increment();
        }
        self.area = area;
        self.params = params;
        self.clone()
    }
}

impl Element for ShaderElement {
    fn id(&self) -> &Id {
        &self.id
    }
    fn current_commit(&self) -> CommitCounter {
        self.commit
    }
    fn src(&self) -> Rectangle<f64, Buffer> {
        Rectangle::from_size((self.area.size.w as f64, self.area.size.h as f64).into())
    }
    fn geometry(&self, _: Scale<f64>) -> Rectangle<i32, Physical> {
        self.area
    }
    fn opaque_regions(&self, _: Scale<f64>) -> OpaqueRegions<i32, Physical> {
        self.opaque.then(|| Rectangle::from_size(self.area.size)).into_iter().collect()
    }
}

impl RenderElement<GlesRenderer> for ShaderElement {
    fn draw(
        &self,
        frame: &mut GlesFrame<'_, '_>,
        src: Rectangle<f64, Buffer>,
        dst: Rectangle<i32, Physical>,
        damage: &[Rectangle<i32, Physical>],
        _: &[Rectangle<i32, Physical>],
    ) -> Result<(), GlesError> {
        frame.render_pixel_shader_to(
            &self.shader,
            src,
            dst,
            (self.area.size.w, self.area.size.h).into(),
            Some(damage),
            1.0,
            &[Uniform::new("params", self.params)],
        )
    }
}

/// Part of a window drawn at another size, averaging all the pixels that fall
/// into each one on screen so that small windows stay crisp and do not shimmer.
pub struct ScaledSurface {
    pub surface: WaylandSurfaceRenderElement<GlesRenderer>,
    pub origin: Point<i32, Physical>,
    pub factor: Scale<f64>,
    pub program: GlesTexProgram,
    /// The window to cut it to, if we round its corners.
    pub clip: Option<Clip>,
}

#[derive(Clone)]
pub struct Clip {
    /// The whole window, title bar included, on screen.
    pub window: Rectangle<i32, Physical>,
    pub radius: f64,
    /// 0 if a title bar has the top corners.
    pub top_radius: f64,
    pub edge_width: f64,
    pub edge: [f32; 4],
    pub program: GlesTexProgram,
}

impl Clip {
    /// Draws `src` of a texture of size `whole` at `dst`, averaging `taps` by `taps` texels.
    pub fn uniforms(&self, whole: Size<f64, Buffer>, src: Rectangle<f64, Buffer>, dst: Rectangle<i32, Physical>, taps: f32) -> Vec<Uniform<'static>> {
        let (x, y) = (dst.size.w as f64 / src.size.w.max(1.0), dst.size.h as f64 / src.size.h.max(1.0));
        let (dx, dy) = (dst.loc.x - self.window.loc.x, dst.loc.y - self.window.loc.y);
        let to_window = [
            (whole.w * x) as f32,
            (whole.h * y) as f32,
            (dx as f64 - src.loc.x * x) as f32,
            (dy as f64 - src.loc.y * y) as f32,
        ];
        let step = [(src.size.w / whole.w) as f32 / dst.size.w.max(1) as f32, (src.size.h / whole.h) as f32 / dst.size.h.max(1) as f32];
        vec![
            Uniform::new("pixel", step),
            Uniform::new("taps", taps),
            Uniform::new("to_window", to_window),
            Uniform::new("window", [self.window.size.w as f32, self.window.size.h as f32]),
            Uniform::new("shape", [self.radius as f32, self.edge_width as f32, self.top_radius as f32]),
            Uniform::new("edge", self.edge),
        ]
    }
}

impl Element for ScaledSurface {
    fn id(&self) -> &Id {
        self.surface.id()
    }
    fn current_commit(&self) -> CommitCounter {
        self.surface.current_commit()
    }
    fn src(&self) -> Rectangle<f64, Buffer> {
        self.surface.src()
    }
    fn transform(&self) -> Transform {
        self.surface.transform()
    }
    fn geometry(&self, scale: Scale<f64>) -> Rectangle<i32, Physical> {
        let mut g = self.surface.geometry(scale);
        g.loc -= self.origin;
        // Round the edges, not the size, so neighbouring parts never gap.
        let mut g = g.to_f64().upscale(self.factor).to_i32_round::<i32>();
        g.size.w = g.size.w.max(1);
        g.size.h = g.size.h.max(1);
        g.loc += self.origin;
        g
    }
    fn damage_since(&self, scale: Scale<f64>, commit: Option<CommitCounter>) -> DamageSet<i32, Physical> {
        self.surface
            .damage_since(scale, commit)
            .into_iter()
            .map(|r| {
                // Averaging spreads a changed pixel into its neighbours.
                let mut r = r.to_f64().upscale(self.factor).to_i32_up::<i32>();
                r.loc -= Point::from((1, 1));
                r.size += (2, 2).into();
                r
            })
            .collect()
    }
    fn opaque_regions(&self, scale: Scale<f64>) -> OpaqueRegions<i32, Physical> {
        // While its size changes, what is behind stays drawn.
        let Some(clip) = self.clip.as_ref().filter(|_| self.factor == Scale::from(1.0)) else { return Default::default() };
        let at = self.geometry(scale).loc;
        let (radius, edge, top) = (clip.radius.ceil() as i32, clip.edge_width.ceil() as i32, clip.top_radius.ceil() as i32);
        let mut inner = clip.window;
        inner.loc -= at;
        inner.loc += Point::from((edge, top));
        inner.size -= (2 * edge, top + radius.max(edge)).into();
        self.surface.opaque_regions(scale).into_iter().filter_map(|r| r.intersection(inner)).collect()
    }
    fn alpha(&self) -> f32 {
        self.surface.alpha()
    }
    fn kind(&self) -> Kind {
        self.surface.kind()
    }
}

impl RenderElement<GlesRenderer> for ScaledSurface {
    fn draw(
        &self,
        frame: &mut GlesFrame<'_, '_>,
        src: Rectangle<f64, Buffer>,
        dst: Rectangle<i32, Physical>,
        damage: &[Rectangle<i32, Physical>],
        opaque: &[Rectangle<i32, Physical>],
    ) -> Result<(), GlesError> {
        // How many texture pixels land on one screen pixel, in each direction.
        let per_pixel = (src.size.w / dst.size.w.max(1) as f64).max(src.size.h / dst.size.h.max(1) as f64);
        let taps = if per_pixel > 1.02 { per_pixel.ceil().min(8.0) as f32 } else { 1.0 };
        let clip = self.clip.as_ref().filter(|_| self.surface.transform() == Transform::Normal);
        if let Some(clip) = clip {
            // The surface shows `src` of its texture, whose whole width is 1.
            let whole = self.surface.buffer_size().to_f64();
            let whole = match self.surface.texture() {
                WaylandSurfaceTexture::Texture(t) => t.size().to_f64(),
                WaylandSurfaceTexture::SolidColor(_) => Size::from((whole.w, whole.h)),
            };
            frame.override_default_tex_program(clip.program.clone(), clip.uniforms(whole, src, dst, taps));
        } else if taps > 1.0 {
            let step = [1.0 / dst.size.w.max(1) as f32, 1.0 / dst.size.h.max(1) as f32];
            frame.override_default_tex_program(
                self.program.clone(),
                vec![Uniform::new("pixel", step), Uniform::new("taps", taps)],
            );
        }
        let result = self.surface.draw(frame, src, dst, damage, opaque);
        frame.clear_tex_program_override();
        result
    }
    fn underlying_storage(&self, _: &mut GlesRenderer) -> Option<UnderlyingStorage<'_>> {
        None
    }
}
