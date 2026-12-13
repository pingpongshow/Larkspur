//! Title bars for apps that leave them to the desktop: X11 apps and some Wayland
//! ones. They look and work as those that native apps draw themselves.

use std::sync::LazyLock;

use smithay::{
    backend::{
        allocator::Fourcc,
        renderer::{
            element::{Element, Id, RenderElement},
            gles::{GlesError, GlesFrame, GlesRenderer, GlesTexture},
            utils::{CommitCounter, OpaqueRegions},
            ImportMem,
        },
    },
    delegate_xdg_decoration,
    reexports::wayland_protocols::xdg::decoration::zv1::server::zxdg_toplevel_decoration_v1::Mode as Decoration,
    utils::{Buffer, Logical, Physical, Point, Rectangle, Scale, Size, Transform},
    wayland::shell::xdg::{decoration::XdgDecorationHandler, ToplevelSurface},
};

use crate::{
    elements::Clip,
    graphics::{self, Canvas, Color},
    protocols::window::larkspur_window_v1::Buttons,
    rules::rules,
    state::Larkspur,
    window::{Window, BAR},
    windows::{state, Mode},
};

/// Where the buttons are in the bar: left, top and the size of each.
const LEFT: f64 = 10.0;
const SIDE: f64 = 20.0;
/// As apps describe theirs: the middle of the first, and the distance between.
pub const BUTTONS: (i32, i32, i32) = (LEFT as i32 + 10, BAR / 2, SIDE as i32);
const ALL: [Buttons; 3] = [Buttons::Close, Buttons::Minimize, Buttons::Zoom];

/// Until the settings service exists, tests choose with this variable.
pub static DARK: LazyLock<bool> = LazyLock::new(|| std::env::var("LARKSPUR_APPEARANCE").is_ok_and(|v| v == "dark"));

pub struct Colors {
    bar: Color,
    text: Color,
    faint_text: Color,
    separator: Color,
    idle_button: Color,
    /// Drawn just inside the window, so that it stands out from what is behind.
    pub edge: [f32; 4],
}

pub fn colors() -> &'static Colors {
    // As in the kit's `Theme`.
    const LIGHT: Colors = Colors {
        bar: Color::new(0xEAEAEE, 1.0),
        text: Color::new(0x1F2328, 1.0),
        faint_text: Color::new(0x646B76, 1.0),
        separator: Color::new(0, 0.10),
        idle_button: Color::new(0xCDCDD2, 1.0),
        edge: [0.0, 0.0, 0.0, 0.14],
    };
    const DARKER: Colors = Colors {
        bar: Color::new(0x2F3137, 1.0),
        text: Color::new(0xEDEEF1, 1.0),
        faint_text: Color::new(0xA3A9B4, 1.0),
        separator: Color::new(0, 0.35),
        idle_button: Color::new(0x55585F, 1.0),
        edge: [1.0, 1.0, 1.0, 0.16],
    };
    if *DARK { &DARKER } else { &LIGHT }
}

/// Everything a bar's picture depends on.
#[derive(Clone, PartialEq, Debug)]
struct Look {
    pixels: Size<i32, Physical>,
    scale: f64,
    title: String,
    active: bool,
    hovered: bool,
    pressed: Option<Buttons>,
    enabled: Buttons,
}

/// The bar of one window on one screen, drawn again only when it changes.
pub struct Bar {
    look: Look,
    picture: Picture,
}

/// A picture of ours in the scene.
#[derive(Clone)]
pub struct Picture {
    pub id: Id,
    pub commit: CommitCounter,
    pub texture: GlesTexture,
    pub size: Size<i32, Buffer>,
    pub area: Rectangle<i32, Physical>,
    pub alpha: f32,
    /// Cuts it to a window with round corners.
    pub clip: Option<Clip>,
    /// Nothing behind it can be seen, unless `alpha` is less than 1.
    pub opaque: bool,
}

impl Bar {
    fn draw(look: &Look) -> Vec<u8> {
        let colors = colors();
        graphics::draw((look.pixels.w, look.pixels.h).into(), look.scale, |canvas| {
            let width = (look.pixels.w as f64 / look.scale) as f32;
            let height = BAR as f32;
            // The bottom corners lie outside the picture.
            let window = (0.0, 0.0, width, 2.0 * height);
            canvas.clip(window, 12.0);
            canvas.fill(window, 0.0, colors.bar);
            canvas.fill((0.0, height - 1.0, width, 1.0), 0.0, colors.separator);
            for (i, button) in ALL.into_iter().enumerate() {
                Self::draw_button(canvas, look, button, LEFT as f32 + SIDE as f32 * i as f32);
            }
            let inset = (LEFT + 3.0 * SIDE + 10.0) as f32;
            let color = if look.active { colors.text } else { colors.faint_text };
            canvas.title(&look.title, (inset, 0.0, width - 2.0 * inset, height), 13.0, 600, color);
            let [r, g, b, a] = colors.edge;
            canvas.stroke(window, 12.0, 1.0 / look.scale.max(1.0) as f32, Color { r, g, b, a });
        })
    }

    fn draw_button(canvas: &mut Canvas<'_>, look: &Look, button: Buttons, x: f32) {
        let enabled = look.enabled.contains(button);
        let mut color = match button {
            _ if !enabled || !look.active && !look.hovered => colors().idle_button,
            Buttons::Close => Color::new(0xE8604F, 1.0),
            Buttons::Minimize => Color::new(0xE5AE38, 1.0),
            _ => Color::new(0x4FAF5B, 1.0),
        };
        if look.pressed == Some(button) {
            color = color.darker(0.25);
        }
        let y = (BAR as f32 - SIDE as f32) / 2.0;
        let dot = (x + 4.0, y + 4.0, 12.0, 12.0);
        canvas.fill(dot, 6.0, color);
        canvas.stroke(dot, 6.0, 0.5, Color::new(0, 0.18));
        if !look.hovered || !enabled {
            return;
        }
        let ink = Color::new(0, 0.55);
        let mut line = |a: (f32, f32), b: (f32, f32)| canvas.line((x + a.0, y + a.1), (x + b.0, y + b.1), 1.3, ink);
        match button {
            Buttons::Close => {
                line((8.0, 8.0), (12.0, 12.0));
                line((12.0, 8.0), (8.0, 12.0));
            }
            Buttons::Minimize => line((7.3, 10.0), (12.7, 10.0)),
            _ => {
                line((7.3, 10.0), (12.7, 10.0));
                line((10.0, 7.3), (10.0, 12.7));
            }
        }
    }
}

/// What the mouse does to a title bar.
#[derive(Clone, Copy, Default, PartialEq, Debug)]
pub struct Touch {
    pub hovered: bool,
    pub pressed: Option<Buttons>,
}

/// The bar as it looks now. `pixels` is its size when the window does not move.
pub fn place(
    renderer: &mut GlesRenderer,
    window: &Window,
    screen: u32,
    pixels: Size<i32, Physical>,
    area: Rectangle<i32, Physical>,
    scale: f64,
    alpha: f32,
) -> Result<Picture, GlesError> {
    let enabled = enabled(window);
    let title = window.title();
    let mut st = state(window);
    let look = Look {
        pixels,
        scale,
        title,
        active: st.emphasis.target > 0.5,
        hovered: st.touch.hovered,
        pressed: st.touch.pressed,
        enabled,
    };
    let old = st.bars.remove(&screen);
    let mut bar = match old {
        Some(bar) if bar.look == look => bar,
        old => {
            let size: Size<i32, Buffer> = (pixels.w, pixels.h).into();
            let texture = renderer.import_memory(&Bar::draw(&look), Fourcc::Argb8888, size, false)?;
            let (id, mut commit) = old.map_or_else(|| (Id::new(), CommitCounter::default()), |b| (b.picture.id, b.picture.commit));
            commit.increment();
            Bar { look, picture: Picture { id, commit, texture, size, area, alpha, clip: None, opaque: false } }
        }
    };
    if bar.picture.alpha != alpha {
        bar.picture.commit.increment();
    }
    (bar.picture.area, bar.picture.alpha) = (area, alpha);
    let picture = bar.picture.clone();
    st.bars.insert(screen, bar);
    Ok(picture)
}

/// The buttons that do something for this window.
fn enabled(window: &Window) -> Buttons {
    let rules = rules(window);
    let mut buttons = Buttons::empty();
    for button in ALL {
        let works = button != Buttons::Zoom || !crate::windows::is_fixed_size(window);
        buttons.set(button, works && rules.allow(button));
    }
    buttons
}

impl Larkspur {
    /// The button that we have to handle at a point, and whether the point is so
    /// near them that their symbols show. An app that draws its own title bar
    /// also handles it, for as long as it answers.
    fn frame_button(&self, window: &Window, pos: Point<f64, Logical>) -> (bool, Option<Buttons>) {
        if window.bar() == 0 && !self.is_busy(window) {
            return (false, None);
        }
        let Some((frame, (area, side))) = self.drawn_frame(window).zip(rules(window).button_area()) else { return (false, None) };
        let at = pos - frame.loc;
        if !area.contains(at) {
            return (false, None);
        }
        let button = ALL[((at.x - area.loc.x) / side) as usize % ALL.len()];
        (true, Some(button).filter(|b| enabled(window).contains(*b)))
    }

    /// The pointer is over this window's title bar, or over none.
    pub fn hover_frame(&mut self, window: Option<&Window>, pos: Point<f64, Logical>) {
        let held = self.held_button.clone();
        for other in self.space.elements() {
            let (hovered, button) = match window {
                Some(w) if w == other => self.frame_button(w, pos),
                _ => (false, None),
            };
            let pressed = held.as_ref().filter(|(w, b)| w == other && button == Some(*b)).map(|(_, b)| *b);
            let touch = Touch { hovered, pressed };
            if std::mem::replace(&mut state(other).touch, touch) != touch {
                self.needs_redraw = true;
            }
        }
    }

    /// Returns whether a button is there, which then waits for the release.
    pub fn press_frame_button(&mut self, window: &Window, pos: Point<f64, Logical>) -> bool {
        let (near, button) = self.frame_button(window, pos);
        self.held_button = button.map(|b| (window.clone(), b));
        self.hover_frame(Some(window), pos);
        near
    }

    pub fn release_frame_button(&mut self, pos: Point<f64, Logical>) {
        let Some((window, held)) = self.held_button.take() else { return };
        let hit = self.frame_button(&window, pos).1 == Some(held);
        self.hover_frame(Some(&window).filter(|_| hit), pos);
        if !hit || !self.is_shown(&window) {
            return;
        }
        match held {
            Buttons::Close => window.surface().send_close(),
            Buttons::Minimize => self.minimize(&window),
            _ if state(&window).mode == Mode::Fullscreen => {}
            _ => self.toggle_zoom(&window),
        }
    }

    fn decorate(&mut self, toplevel: &ToplevelSurface, mode: Decoration) {
        toplevel.with_pending_state(|s| s.decoration_mode = Some(mode));
        if toplevel.is_initial_configure_sent() {
            toplevel.send_pending_configure();
        }
    }
}

impl XdgDecorationHandler for Larkspur {
    fn new_decoration(&mut self, toplevel: ToplevelSurface) {
        self.decorate(&toplevel, Decoration::ServerSide);
    }
    fn request_mode(&mut self, toplevel: ToplevelSurface, mode: Decoration) {
        self.decorate(&toplevel, mode);
    }
    fn unset_mode(&mut self, toplevel: ToplevelSurface) {
        self.decorate(&toplevel, Decoration::ServerSide);
    }
}
delegate_xdg_decoration!(Larkspur);

impl Element for Picture {
    fn id(&self) -> &Id {
        &self.id
    }
    fn current_commit(&self) -> CommitCounter {
        self.commit
    }
    fn src(&self) -> Rectangle<f64, Buffer> {
        Rectangle::from_size(self.size.to_f64())
    }
    fn geometry(&self, _: Scale<f64>) -> Rectangle<i32, Physical> {
        self.area
    }
    fn opaque_regions(&self, _: Scale<f64>) -> OpaqueRegions<i32, Physical> {
        (self.opaque && self.alpha >= 1.0).then(|| Rectangle::from_size(self.area.size)).into_iter().collect()
    }
    fn alpha(&self) -> f32 {
        self.alpha
    }
}

impl RenderElement<GlesRenderer> for Picture {
    fn draw(
        &self,
        frame: &mut GlesFrame<'_, '_>,
        src: Rectangle<f64, Buffer>,
        dst: Rectangle<i32, Physical>,
        damage: &[Rectangle<i32, Physical>],
        opaque: &[Rectangle<i32, Physical>],
    ) -> Result<(), GlesError> {
        // As many texels to a pixel as needed, so that it stays crisp when small.
        let per_pixel = (src.size.w / dst.size.w.max(1) as f64).max(src.size.h / dst.size.h.max(1) as f64);
        let taps = if per_pixel > 1.02 { per_pixel.ceil().min(8.0) as f32 } else { 1.0 };
        let cut = self.clip.as_ref().map(|clip| (&clip.program, clip.uniforms(self.size.to_f64(), src, dst, taps)));
        let (program, uniforms) = cut.unzip();
        let uniforms = uniforms.unwrap_or_default();
        frame.render_texture_from_to(&self.texture, src, dst, damage, opaque, Transform::Normal, self.alpha, program, &uniforms)
    }
}
