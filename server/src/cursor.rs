//! Our own pointer shapes, drawn at the exact resolution of the screen.

use std::{collections::HashMap, f32::consts::FRAC_PI_4};

use smithay::{
    backend::{allocator::Fourcc, renderer::element::memory::MemoryRenderBuffer},
    input::pointer::CursorIcon,
    utils::{Logical, Point, Size, Transform},
};

/// Width and height of every cursor image, in points.
pub const SIZE: i32 = 32;

type P = (f32, f32);

enum Part {
    Polygon(Vec<P>),
    /// A line with round ends: from, to, radius.
    Line(P, P, f32),
}

impl Part {
    /// Distance to the edge; negative inside.
    fn distance(&self, p: P) -> f32 {
        let segment = |a: P, b: P| {
            let (dx, dy) = (b.0 - a.0, b.1 - a.1);
            let length = (dx * dx + dy * dy).max(1e-6);
            let t = (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / length).clamp(0.0, 1.0);
            (p.0 - a.0 - t * dx).hypot(p.1 - a.1 - t * dy)
        };
        match self {
            Part::Line(a, b, r) => segment(*a, *b) - r,
            Part::Polygon(points) => {
                let edges = || (0..points.len()).map(|i| (points[i], points[(i + 1) % points.len()]));
                let near = edges().fold(f32::MAX, |d, (a, b)| d.min(segment(a, b)));
                let inside = edges().fold(false, |hit, (a, b)| {
                    hit ^ ((a.1 > p.1) != (b.1 > p.1) && p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0)
                });
                if inside { -near } else { near }
            }
        }
    }
}

/// A shape and its hot spot.
type Shape = (Vec<Part>, P);

fn arrow() -> Shape {
    let outline = vec![(2.5, 2.5), (2.5, 19.5), (6.6, 15.8), (9.6, 22.6), (12.6, 21.3), (9.7, 14.6), (15.2, 14.4)];
    (vec![Part::Polygon(outline)], (2.0, 2.0))
}

/// Two arrow heads joined by a bar, turned by `angle`.
fn double_arrow(angle: f32) -> Vec<Part> {
    let (sin, cos) = angle.sin_cos();
    let turn = |(x, y): P| (16.0 + x * cos - y * sin, 16.0 + x * sin + y * cos);
    let outline = [
        (-10.0, 0.0), (-5.0, -5.0), (-5.0, -1.3), (5.0, -1.3), (5.0, -5.0),
        (10.0, 0.0), (5.0, 5.0), (5.0, 1.3), (-5.0, 1.3), (-5.0, 5.0),
    ];
    vec![Part::Polygon(outline.map(turn).to_vec())]
}

/// How many pictures make a full turn of the wait pointer.
pub const PHASES: usize = 24;

fn shape(icon: CursorIcon, phase: usize) -> Shape {
    use CursorIcon as I;
    let middle = (16.0, 16.0);
    match icon {
        I::Text => (
            vec![
                Part::Line((16.0, 9.0), (16.0, 23.0), 0.7),
                Part::Line((13.0, 7.5), (16.0, 9.0), 0.7),
                Part::Line((19.0, 7.5), (16.0, 9.0), 0.7),
                Part::Line((13.0, 24.5), (16.0, 23.0), 0.7),
                Part::Line((19.0, 24.5), (16.0, 23.0), 0.7),
            ],
            middle,
        ),
        I::VerticalText => (
            vec![
                Part::Line((9.0, 16.0), (23.0, 16.0), 0.7),
                Part::Line((7.5, 13.0), (9.0, 16.0), 0.7),
                Part::Line((7.5, 19.0), (9.0, 16.0), 0.7),
                Part::Line((24.5, 13.0), (23.0, 16.0), 0.7),
                Part::Line((24.5, 19.0), (23.0, 16.0), 0.7),
            ],
            middle,
        ),
        I::Pointer => (
            vec![
                // Pointing finger, three folded ones, thumb and palm.
                Part::Line((12.0, 6.0), (12.0, 17.0), 1.9),
                Part::Line((15.6, 13.4), (15.6, 18.0), 1.8),
                Part::Line((18.9, 14.2), (18.9, 18.0), 1.7),
                Part::Line((21.8, 15.4), (21.8, 19.0), 1.5),
                Part::Line((7.6, 16.0), (11.5, 21.0), 1.7),
                Part::Polygon(vec![(10.2, 16.0), (23.2, 16.5), (23.2, 20.5), (21.2, 26.0), (12.8, 26.0), (10.2, 21.0)]),
            ],
            (12.0, 5.0),
        ),
        I::EwResize | I::EResize | I::WResize | I::ColResize => (double_arrow(0.0), middle),
        I::NsResize | I::NResize | I::SResize | I::RowResize => (double_arrow(2.0 * FRAC_PI_4), middle),
        I::NwseResize | I::NwResize | I::SeResize => (double_arrow(FRAC_PI_4), middle),
        I::NeswResize | I::NeResize | I::SwResize => (double_arrow(-FRAC_PI_4), middle),
        I::Move | I::AllScroll | I::AllResize | I::Grab | I::Grabbing => {
            let mut parts = double_arrow(0.0);
            parts.extend(double_arrow(2.0 * FRAC_PI_4));
            (parts, middle)
        }
        I::Crosshair | I::Cell => (
            vec![
                Part::Line((16.0, 7.0), (16.0, 25.0), 0.6),
                Part::Line((7.0, 16.0), (25.0, 16.0), 0.6),
            ],
            middle,
        ),
        I::NotAllowed | I::NoDrop => {
            let at = |i: usize| {
                let (sin, cos) = (i as f32 / 32.0 * 8.0 * FRAC_PI_4).sin_cos();
                (16.0 + 7.0 * cos, 16.0 + 7.0 * sin)
            };
            let mut parts: Vec<_> = (0..32).map(|i| Part::Line(at(i), at(i + 1), 1.2)).collect();
            parts.push(Part::Line((11.2, 11.2), (20.8, 20.8), 1.2));
            (parts, middle)
        }
        I::Wait => {
            // Three quarters of a ring, which turns.
            let at = |i: usize| {
                let (sin, cos) = ((i as f32 / 32.0 + phase as f32 / PHASES as f32) * 8.0 * FRAC_PI_4).sin_cos();
                (16.0 + 7.0 * cos, 16.0 + 7.0 * sin)
            };
            ((0..24).map(|i| Part::Line(at(i), at(i + 1), 1.5)).collect(), middle)
        }
        _ => arrow(),
    }
}

/// Size of the picture itself.
pub fn pixels(scale: f64) -> Size<i32, Logical> {
    let across = (SIZE as f64 * scale).round() as i32;
    (across, across).into()
}

/// Black with a thin white outline, so it shows on any background.
fn rasterise(parts: &[Part], scale: f64) -> MemoryRenderBuffer {
    let pixels_across = pixels(scale).w;
    let unit = SIZE as f32 / pixels_across as f32;
    let mut pixels = Vec::with_capacity((pixels_across * pixels_across * 4) as usize);
    for py in 0..pixels_across {
        for px in 0..pixels_across {
            let (mut fill, mut outline) = (0.0f32, 0.0f32);
            for s in 0..16 {
                let x = (px as f32 + (s % 4) as f32 / 4.0 + 0.125) * unit;
                let y = (py as f32 + (s / 4) as f32 / 4.0 + 0.125) * unit;
                let d = parts.iter().fold(f32::MAX, |d, part| d.min(part.distance((x, y))));
                if d <= 0.0 {
                    fill += 1.0 / 16.0;
                } else if d < 1.2 {
                    outline += 1.0 / 16.0;
                }
            }
            let white = (outline * 255.0) as u8;
            pixels.extend([white, white, white, ((fill + outline) * 255.0) as u8]);
        }
    }
    let size = (pixels_across, pixels_across);
    MemoryRenderBuffer::from_slice(&pixels, Fourcc::Argb8888, size, 1, Transform::Normal, None)
}

#[derive(Default)]
pub struct Cursors(HashMap<(CursorIcon, usize, u64), (MemoryRenderBuffer, Point<f64, Logical>)>);

impl Cursors {
    /// The image and its hot spot, in points.
    pub fn get(&mut self, icon: CursorIcon, phase: usize, scale: f64) -> &(MemoryRenderBuffer, Point<f64, Logical>) {
        let phase = if icon == CursorIcon::Wait { phase % PHASES } else { 0 };
        self.0.entry((icon, phase, scale.to_bits())).or_insert_with(|| {
            let (parts, hot) = shape(icon, phase);
            (rasterise(&parts, scale), (hot.0 as f64, hot.1 as f64).into())
        })
    }
}
