//! Our own pointer shapes, drawn at the exact resolution of the screen.

use std::{collections::HashMap, io::Write, path::Path};

use smithay::{
    backend::{allocator::Fourcc, renderer::element::memory::MemoryRenderBuffer},
    input::pointer::CursorIcon,
    utils::{Logical, Point, Size, Transform},
};

use crate::graphics::{self, Canvas, Color};

/// Width and height of every cursor image, in points.
pub const SIZE: i32 = 32;
/// How many pictures make a full turn of a pointer that turns, and how long
/// each is shown, in milliseconds.
pub const PHASES: usize = 24;
pub const PHASE_TIME: u32 = 40;

const WHITE: Color = Color::new(0xFFFFFF, 1.0);
const TOP: Color = Color::new(0x2B2E3A, 1.0);
const BOTTOM: Color = Color::new(0x07080B, 1.0);
const RED: Color = Color::new(0xE2464F, 1.0);
const GREEN: Color = Color::new(0x2FA866, 1.0);
const BLUE: Color = Color::new(0x4F66E0, 1.0);

/// Its edge and its tip lie on whole points, to be sharp on every screen.
const ARROW: &str = "M3 2.7 V18.8 L7 15.3 L10.1 22.3 L12.6 21.2 L9.6 14.2 L14.9 13.9 Z";
const HAND: &str = "M10.5 17.2 V6.2 A1.9 1.9 0 0 1 14.3 6.2 V13.3 A1.8 1.8 0 0 1 17.9 13.5 V14.2 A1.75 1.75 0 0 1 21.4 14.5 V15.4 A1.6 1.6 0 0 1 24.6 15.9 V20.6 \
    C24.6 25 22 27.8 17.8 27.8 H16.4 C13.6 27.8 11.9 26.6 10.5 24.3 L6.9 18.7 C5.8 16.8 8.1 15.1 9.6 16.5 Z";
const OPEN_HAND: &str = "M9.4 17.4 L7.6 12.4 A1.65 1.65 0 0 1 10.7 11.3 L12.5 15.2 L11.6 8.3 A1.7 1.7 0 0 1 15 7.9 L16 14.4 L16.3 7.2 A1.7 1.7 0 0 1 19.7 7.3 L19.6 14.6 L21.4 9.8 \
    A1.6 1.6 0 0 1 24.4 10.9 L23.1 18.6 C22.4 23.6 20.3 26.4 16.2 26.4 C12.7 26.4 10.9 24.9 9.1 22.2 L6.2 18.4 C5.2 16.8 7.3 15.2 8.7 16.6 Z";
const FIST: &str = "M9 16.6 V14.9 A1.75 1.75 0 0 1 12.4 14.2 V13.6 A1.85 1.85 0 0 1 16 13.4 A1.85 1.85 0 0 1 19.6 13.7 V14.3 A1.7 1.7 0 0 1 22.9 14.8 V19.7 \
    C22.9 24 20.6 26.4 16.6 26.4 H15.4 C12.4 26.4 10.8 25.1 9.5 22.7 L7.6 19.7 C6.6 18 7.6 16.8 9 16.6 Z";
/// Two arrow heads joined by a bar, around 0,0.
const DOUBLE: &str = "M-10 0 L-5.2 -4.7 V-1.2 H5.2 V-4.7 L10 0 L5.2 4.7 V1.2 H-5.2 V4.7 Z";
/// The same with a gap for the edge that is moved.
const SPLIT: &str = "M-10.4 0 L-6 -4.4 V-1.2 H-2.6 V1.2 H-6 V4.4 Z M10.4 0 L6 -4.4 V-1.2 H2.6 V1.2 H6 V4.4 Z";
const CROSS: &str = "M0 -11 L3.9 -6.8 H1.2 V-1.2 H6.8 V-3.9 L11 0 L6.8 3.9 V1.2 H1.2 V6.8 H3.9 L0 11 L-3.9 6.8 H-1.2 V1.2 H-6.8 V3.9 L-11 0 L-6.8 -3.9 V-1.2 H-1.2 V-6.8 H-3.9 Z";
const PETAL: &str = "M0 -1.8 C-4.9 -4.4 -4.6 -10.4 0 -11.4 C4.6 -10.4 4.9 -4.4 0 -1.8 Z";
const CIRCLE: &str = "M0 -4.5 A4.5 4.5 0 1 1 -0.01 -4.5 Z";

/// Black with a white outline and a soft shadow, so that it shows on anything.
fn body(canvas: &mut Canvas, outlines: &[&str]) {
    canvas.moved(0.0, 0.9, |canvas| {
        for (width, strength) in [(5.4, 0.05), (4.2, 0.07), (3.2, 0.10)] {
            for d in outlines {
                canvas.stroke_path(d, width, Color::new(0, strength));
            }
        }
    });
    for d in outlines {
        canvas.stroke_path(d, 2.5, WHITE);
    }
    for d in outlines {
        canvas.fill_path(d, TOP, BOTTOM);
    }
}

/// The same for shapes that are lines.
fn lines(canvas: &mut Canvas, d: &str, width: f32) {
    canvas.moved(0.0, 0.8, |canvas| {
        canvas.stroke_path(d, width + 3.4, Color::new(0, 0.08));
        canvas.stroke_path(d, width + 2.4, Color::new(0, 0.12));
    });
    canvas.stroke_path(d, width + 1.9, WHITE);
    canvas.stroke_path(d, width, BOTTOM);
}

/// A round sign at the arrow's foot.
fn badge(canvas: &mut Canvas, color: Color, sign: &str) {
    canvas.moved(20.0, 22.0, |canvas| {
        canvas.moved(0.0, 0.8, |canvas| canvas.stroke_path(CIRCLE, 3.4, Color::new(0, 0.16)));
        canvas.stroke_path(CIRCLE, 2.2, WHITE);
        canvas.fill_path(CIRCLE, color, color.darker(0.14));
        canvas.stroke_path(sign, 1.5, WHITE);
    });
}

/// A larkspur blossom whose petals fade one after another.
fn flower(canvas: &mut Canvas, at: (f32, f32), size: f32, phase: usize) {
    let turn = phase as f32 / PHASES as f32 * 360.0;
    canvas.moved(at.0, at.1, |canvas| {
        canvas.scaled(size, |canvas| {
            let petals = |canvas: &mut Canvas, draw: &dyn Fn(&mut Canvas, f32)| {
                for i in 0..5 {
                    canvas.turned(turn - i as f32 * 72.0, |canvas| draw(canvas, 1.0 - i as f32 * 0.19));
                }
            };
            petals(canvas, &|canvas, _| canvas.stroke_path(PETAL, 4.0, Color::new(0, 0.10)));
            petals(canvas, &|canvas, _| canvas.stroke_path(PETAL, 2.4, WHITE));
            petals(canvas, &|canvas, strength| {
                // Mixed with white, so that the background never shows through.
                let mix = |c: Color| {
                    let part = |v: f32| v * strength + 1.0 - strength;
                    Color { r: part(c.r), g: part(c.g), b: part(c.b), a: 1.0 }
                };
                canvas.fill_path(PETAL, mix(Color::new(0x7A68EC, 1.0)), mix(Color::new(0x4534B8, 1.0)));
            });
        });
    });
}

/// Draws a shape on a square of 32 and returns its hot spot.
fn draw(icon: CursorIcon, phase: usize, canvas: &mut Canvas) -> (f64, f64) {
    use CursorIcon as I;
    let middle = (16.0, 16.0);
    let tip = (3.0, 3.0);
    let arrow = |canvas: &mut Canvas| body(canvas, &[ARROW]);
    let turned = |canvas: &mut Canvas, degrees: f32, d: &str| {
        // Its shadow must fall straight down however it is turned.
        canvas.moved(16.0, 16.0, |canvas| body(canvas, &[&turn(d, degrees)]));
    };
    match icon {
        I::Text => {
            lines(canvas, "M13.2 7.6 C15 7.6 16 8.4 16 10 C16 8.4 17 7.6 18.8 7.6 M16 10 V22 M13.2 24.4 C15 24.4 16 23.6 16 22 C16 23.6 17 24.4 18.8 24.4", 1.4);
            middle
        }
        I::VerticalText => {
            lines(canvas, "M7.6 13.2 C7.6 15 8.4 16 10 16 C8.4 16 7.6 17 7.6 18.8 M10 16 H22 M24.4 13.2 C24.4 15 23.6 16 22 16 C23.6 16 24.4 17 24.4 18.8", 1.4);
            middle
        }
        I::Pointer => {
            body(canvas, &[HAND]);
            canvas.stroke_path("M14.3 13.6 V17.4 M17.9 14.4 V17.8 M21.4 15.6 V18.2", 0.9, Color::new(0xFFFFFF, 0.8));
            (12.0, 5.0)
        }
        I::Grab => {
            body(canvas, &[OPEN_HAND]);
            middle
        }
        I::Grabbing => {
            body(canvas, &[FIST]);
            canvas.stroke_path("M12.4 14.6 V17.2 M16 14 V17.2 M19.6 14.6 V17.2", 0.9, Color::new(0xFFFFFF, 0.8));
            middle
        }
        I::EwResize | I::EResize | I::WResize => { turned(canvas, 0.0, DOUBLE); middle }
        I::NsResize | I::NResize | I::SResize => { turned(canvas, 90.0, DOUBLE); middle }
        I::NwseResize | I::NwResize | I::SeResize => { turned(canvas, 45.0, DOUBLE); middle }
        I::NeswResize | I::NeResize | I::SwResize => { turned(canvas, -45.0, DOUBLE); middle }
        I::ColResize => { turned(canvas, 0.0, &format!("{SPLIT} M-0.9 -8 H0.9 V8 H-0.9 Z")); middle }
        I::RowResize => { turned(canvas, 90.0, &format!("{SPLIT} M-0.9 -8 H0.9 V8 H-0.9 Z")); middle }
        I::Move | I::AllScroll | I::AllResize => { turned(canvas, 0.0, CROSS); middle }
        I::Crosshair => {
            lines(canvas, "M16 6.5 V25.5 M6.5 16 H25.5", 1.2);
            middle
        }
        I::Cell => {
            body(canvas, &["M14.1 8 H17.9 V14.1 H24 V17.9 H17.9 V24 H14.1 V17.9 H8 V14.1 H14.1 Z"]);
            middle
        }
        I::NotAllowed | I::NoDrop => {
            arrow(canvas);
            badge(canvas, RED, "M-2.1 0 H2.1");
            tip
        }
        I::Copy => {
            arrow(canvas);
            badge(canvas, GREEN, "M-2.1 0 H2.1 M0 -2.1 V2.1");
            tip
        }
        I::Alias => {
            arrow(canvas);
            badge(canvas, BLUE, "M-2 1.8 C-2 -0.4 -0.8 -1 1.6 -1 M0.2 -2.5 L1.8 -1 L0.2 0.5");
            tip
        }
        I::ContextMenu => {
            arrow(canvas);
            badge(canvas, BLUE, "M-1.9 -1.3 H1.9 M-1.9 1.3 H1.9");
            tip
        }
        I::Help => {
            arrow(canvas);
            badge(canvas, BLUE, "M-1.4 -1 A1.5 1.5 0 1 1 0.5 0.2 L0 0.9 M0 2.5 V2.51");
            tip
        }
        I::ZoomIn | I::ZoomOut => {
            lines(canvas, "M19.6 18.6 L25 24", 3.2);
            let glass = Color::new(0xFFFFFF, 0.72);
            canvas.fill_path("M14 6 A7 7 0 1 1 13.99 6 Z", glass, glass);
            lines(canvas, "M14 6 A7 7 0 1 1 13.99 6 Z", 2.0);
            canvas.stroke_path(if icon == I::ZoomIn { "M11 13 H17 M14 10 V16" } else { "M11 13 H17" }, 1.7, BOTTOM);
            (14.0, 13.0)
        }
        I::Wait => {
            flower(canvas, (16.0, 16.0), 0.95, phase);
            middle
        }
        I::Progress => {
            arrow(canvas);
            flower(canvas, (20.5, 22.0), 0.52, phase);
            tip
        }
        _ => {
            arrow(canvas);
            tip
        }
    }
}

/// An outline turned around 0,0. It has straight lines only.
fn turn(d: &str, degrees: f32) -> String {
    let (sin, cos) = degrees.to_radians().sin_cos();
    let (mut x, mut y, mut out) = (0.0f32, 0.0f32, String::new());
    let mut words = d.split_whitespace().peekable();
    while let Some(word) = words.next() {
        let (command, rest) = match word.chars().next() {
            Some(c) if c.is_ascii_alphabetic() => (c, &word[1..]),
            _ => ('L', word),
        };
        let number = |s: &str| s.parse::<f32>().unwrap_or(0.0);
        match command {
            'Z' => {
                out += "Z ";
                continue;
            }
            'H' => x = number(rest),
            'V' => y = number(rest),
            _ => (x, y) = (number(rest), number(words.next().unwrap_or("0"))),
        }
        out += &format!("{}{:.3} {:.3} ", if command == 'M' { 'M' } else { 'L' }, x * cos - y * sin, x * sin + y * cos);
    }
    out
}

/// Size of the picture itself.
pub fn pixels(scale: f64) -> Size<i32, Logical> {
    let across = (SIZE as f64 * scale).round() as i32;
    (across, across).into()
}

/// Whether the picture changes all the time.
pub fn turns(icon: CursorIcon) -> bool {
    matches!(icon, CursorIcon::Wait | CursorIcon::Progress)
}

/// Premultiplied BGRA, and the hot spot in points.
fn picture(icon: CursorIcon, phase: usize, scale: f64) -> (Vec<u8>, (f64, f64)) {
    let across = pixels(scale).w;
    let mut hot = (0.0, 0.0);
    let pixels = graphics::draw((across, across).into(), across as f64 / SIZE as f64, |canvas| hot = draw(icon, phase, canvas));
    (pixels, hot)
}

#[derive(Default)]
pub struct Cursors(HashMap<(CursorIcon, usize, u64), (MemoryRenderBuffer, Point<f64, Logical>)>);

impl Cursors {
    /// The image and its hot spot, in points.
    pub fn get(&mut self, icon: CursorIcon, phase: usize, scale: f64) -> &(MemoryRenderBuffer, Point<f64, Logical>) {
        let phase = if turns(icon) { phase % PHASES } else { 0 };
        self.0.entry((icon, phase, scale.to_bits())).or_insert_with(|| {
            let (pixels, hot) = picture(icon, phase, scale);
            let across = self::pixels(scale).w;
            (MemoryRenderBuffer::from_slice(&pixels, Fourcc::Argb8888, (across, across), 1, Transform::Normal, None), hot.into())
        })
    }
}

// MARK: For other programs

/// Every shape, with the names that X11 apps know it by. The first is the one in CSS.
const NAMES: &[(CursorIcon, &str)] = {
    use CursorIcon as I;
    &[
        (I::Default, "default left_ptr arrow top_left_arrow"),
        (I::ContextMenu, "context-menu"),
        (I::Help, "help question_arrow whats_this left_ptr_help"),
        (I::Pointer, "pointer hand hand1 hand2 pointing_hand"),
        (I::Progress, "progress left_ptr_watch half-busy"),
        (I::Wait, "wait watch"),
        (I::Cell, "cell plus"),
        (I::Crosshair, "crosshair cross tcross cross_reverse"),
        (I::Text, "text xterm ibeam"),
        (I::VerticalText, "vertical-text"),
        (I::Alias, "alias link dnd-link"),
        (I::Copy, "copy dnd-copy"),
        (I::Move, "move dnd-move all-scroll fleur size_all"),
        (I::NotAllowed, "not-allowed no-drop dnd-none dnd-no-drop crossed_circle forbidden circle"),
        (I::Grab, "grab openhand"),
        (I::Grabbing, "grabbing closedhand"),
        (I::EwResize, "ew-resize e-resize w-resize size_hor h_double_arrow left_side right_side"),
        (I::NsResize, "ns-resize n-resize s-resize size_ver v_double_arrow top_side bottom_side"),
        (I::NeswResize, "nesw-resize ne-resize sw-resize size_bdiag top_right_corner bottom_left_corner"),
        (I::NwseResize, "nwse-resize nw-resize se-resize size_fdiag top_left_corner bottom_right_corner"),
        (I::ColResize, "col-resize sb_h_double_arrow split_h"),
        (I::RowResize, "row-resize sb_v_double_arrow split_v"),
        (I::ZoomIn, "zoom-in"),
        (I::ZoomOut, "zoom-out"),
    ]
};

/// Writes all shapes as a pointer theme, for programs that draw the pointer
/// themselves. One of 24 is as large as ours is on the screen.
pub fn write_theme(to: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(to.join("cursors"))?;
    std::fs::write(to.join("cursor.theme"), "[Icon Theme]\nName=Larkspur\n")?;
    for (icon, names) in NAMES {
        let mut names = names.split(' ');
        let first = names.next().unwrap();
        std::fs::File::create(to.join("cursors").join(first))?.write_all(&x11_file(*icon))?;
        for name in names {
            let link = to.join("cursors").join(name);
            let _ = std::fs::remove_file(&link);
            std::os::unix::fs::symlink(first, link)?;
        }
    }
    Ok(())
}

/// The format of the X cursor library: a table, then the pictures.
fn x11_file(icon: CursorIcon) -> Vec<u8> {
    const IMAGE: u32 = 0xfffd_0002;
    let phases = if turns(icon) { PHASES } else { 1 };
    let mut pictures = Vec::new();
    for nominal in [24u32, 32, 36, 48, 64, 72, 96] {
        let scale = nominal as f64 / 24.0;
        for phase in 0..phases {
            let (pixels, hot) = picture(icon, phase, scale);
            let across = self::pixels(scale).w as u32;
            let spot = |v: f64| (v * scale).round() as u32;
            let delay = if phases > 1 { PHASE_TIME } else { 0 };
            let head = [36, IMAGE, nominal, 1, across, across, spot(hot.0), spot(hot.1), delay];
            let mut chunk: Vec<u8> = head.iter().flat_map(|v| v.to_le_bytes()).collect();
            chunk.extend(pixels);
            pictures.push((nominal, chunk));
        }
    }
    let mut out = b"Xcur".to_vec();
    out.extend([16, 0x1_0000, pictures.len() as u32].iter().flat_map(|v: &u32| v.to_le_bytes()));
    let mut at = 16 + 12 * pictures.len() as u32;
    for (nominal, chunk) in &pictures {
        out.extend([IMAGE, *nominal, at].iter().flat_map(|v| v.to_le_bytes()));
        at += chunk.len() as u32;
    }
    out.extend(pictures.into_iter().flat_map(|(_, chunk)| chunk));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn outlines_turn() {
        assert_eq!(turn("M1 0 H2 V3 L4 5 Z", 90.0).replace("-0.000", "0.000"), "M0.000 1.000 L0.000 2.000 L-3.000 2.000 L-5.000 4.000 Z ");
    }

    #[test]
    fn every_shape_is_drawn_whole() {
        for (icon, names) in NAMES {
            let (pixels, hot) = picture(*icon, 0, 1.0);
            let alpha = |x: usize, y: usize| pixels[(y * 32 + x) * 4 + 3];
            assert!((0..32 * 32).any(|i| alpha(i % 32, i / 32) == 255), "{names}");
            // Nothing is cut off, and the hot spot is in the picture.
            assert!((0..32).all(|i| alpha(i, 31) < 40 && alpha(31, i) < 40 && alpha(i, 0) < 60 && alpha(0, i) < 60), "{names}");
            assert!((0.0..32.0).contains(&hot.0) && (0.0..32.0).contains(&hot.1), "{names}");
        }
    }

    #[test]
    fn x11_files_add_up() {
        let file = x11_file(CursorIcon::Default);
        let word = |at: usize| u32::from_le_bytes(file[at..at + 4].try_into().unwrap()) as usize;
        assert_eq!((&file[..4], word(4), word(12)), (&b"Xcur"[..], 16, 7));
        let last = word(16 + 12 * 6 + 8);
        assert_eq!(file.len(), last + 36 + word(last + 16) * word(last + 20) * 4);
    }
}
