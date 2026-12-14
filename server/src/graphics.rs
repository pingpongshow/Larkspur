//! Draws text and shapes into memory with the library that apps use, so that
//! what the server draws looks the same. See `graphics/include`.

use std::{
    ffi::{c_void, CString},
    marker::PhantomData,
    os::unix::ffi::OsStrExt,
    path::Path,
    ptr,
};

use smithay::utils::{Buffer, Size};

use crate::wallpaper::Placement;

#[repr(C)]
#[derive(Clone, Copy)]
struct CRect {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

impl Color {
    pub const fn new(hex: u32, a: f32) -> Self {
        const fn part(hex: u32, shift: u32) -> f32 {
            ((hex >> shift) & 0xff) as f32 / 255.0
        }
        Self { r: part(hex, 16), g: part(hex, 8), b: part(hex, 0), a }
    }
    pub fn darker(self, amount: f32) -> Self {
        let k = 1.0 - amount;
        Self { r: self.r * k, g: self.g * k, b: self.b * k, a: self.a }
    }
}

#[repr(C)]
struct CStyle {
    family: *const std::ffi::c_char,
    size: f32,
    weight: i32,
    color: Color,
    align: i32,
    max_lines: i32,
    tab_width: f32,
    /// A font of its own, which we never have.
    font: *const c_void,
}
// The same numbers are in graphics/src/text.cc. Whoever changes a structure there has to
// change it here too: a field that is missing here would be read from anywhere.
const _: () = assert!(std::mem::size_of::<CStyle>() == 56 && std::mem::size_of::<CMetrics>() == 20);

#[repr(C)]
struct CMetrics {
    width: f32,
    height: f32,
    baseline: f32,
    lines: i32,
    truncated: bool,
}

unsafe extern "C" {
    fn mg_canvas_create_raster(pixels: *mut c_void, width: i32, height: i32, stride: usize) -> *mut c_void;
    fn mg_canvas_destroy(canvas: *mut c_void);
    fn mg_canvas_scale(canvas: *mut c_void, x: f32, y: f32);
    fn mg_canvas_clip(canvas: *mut c_void, r: CRect, radius: f32);
    fn mg_canvas_fill(canvas: *mut c_void, r: CRect, radius: f32, color: Color);
    fn mg_canvas_stroke(canvas: *mut c_void, r: CRect, radius: f32, width: f32, color: Color);
    fn mg_canvas_line(canvas: *mut c_void, x0: f32, y0: f32, x1: f32, y1: f32, width: f32, color: Color);
    fn mg_canvas_save(canvas: *mut c_void);
    fn mg_canvas_restore(canvas: *mut c_void);
    fn mg_canvas_translate(canvas: *mut c_void, x: f32, y: f32);
    fn mg_canvas_rotate(canvas: *mut c_void, degrees: f32);
    fn mg_path_create(svg: *const std::ffi::c_char) -> *mut c_void;
    fn mg_path_destroy(path: *mut c_void);
    fn mg_canvas_stroke_path(canvas: *mut c_void, path: *const c_void, width: f32, color: Color);
    fn mg_canvas_fill_path_gradient(canvas: *mut c_void, path: *const c_void, top: Color, bottom: Color);
    fn mg_image_load(path: *const std::ffi::c_char, width: i32, height: i32) -> *mut c_void;
    fn mg_image_destroy(image: *mut c_void);
    fn mg_image_get_size(image: *const c_void, width: *mut i32, height: *mut i32);
    fn mg_canvas_draw_image(canvas: *mut c_void, image: *const c_void, area: CRect, radius: f32, opacity: f32, shade: f32);
    fn mg_text_create(text: *const u16, length: usize, style: *const CStyle, from: usize, to: usize, width: f32) -> *mut c_void;
    fn mg_text_destroy(text: *mut c_void);
    fn mg_text_get_metrics(text: *const c_void) -> CMetrics;
    fn mg_text_draw(text: *mut c_void, canvas: *mut c_void, x: f32, y: f32);
}

/// x, y, width, height.
pub type Area = (f32, f32, f32, f32);

fn rect(r: Area) -> CRect {
    CRect { x: r.0, y: r.1, width: r.2, height: r.3 }
}

pub struct Canvas<'a> {
    raw: *mut c_void,
    pixels: PhantomData<&'a mut [u8]>,
}

impl Canvas<'_> {
    pub fn clip(&mut self, r: Area, radius: f32) {
        unsafe { mg_canvas_clip(self.raw, rect(r), radius) }
    }
    pub fn fill(&mut self, r: Area, radius: f32, color: Color) {
        unsafe { mg_canvas_fill(self.raw, rect(r), radius, color) }
    }
    pub fn stroke(&mut self, r: Area, radius: f32, width: f32, color: Color) {
        unsafe { mg_canvas_stroke(self.raw, rect(r), radius, width, color) }
    }
    pub fn line(&mut self, from: (f32, f32), to: (f32, f32), width: f32, color: Color) {
        unsafe { mg_canvas_line(self.raw, from.0, from.1, to.0, to.1, width, color) }
    }
    /// Draws with another origin.
    pub fn moved(&mut self, x: f32, y: f32, body: impl FnOnce(&mut Self)) {
        self.changed(|raw| unsafe { mg_canvas_translate(raw, x, y) }, body)
    }
    pub fn scaled(&mut self, factor: f32, body: impl FnOnce(&mut Self)) {
        self.changed(|raw| unsafe { mg_canvas_scale(raw, factor, factor) }, body)
    }
    pub fn turned(&mut self, degrees: f32, body: impl FnOnce(&mut Self)) {
        self.changed(|raw| unsafe { mg_canvas_rotate(raw, degrees) }, body)
    }
    fn changed(&mut self, change: impl FnOnce(*mut c_void), body: impl FnOnce(&mut Self)) {
        unsafe { mg_canvas_save(self.raw) };
        change(self.raw);
        body(self);
        unsafe { mg_canvas_restore(self.raw) };
    }
    /// Along an outline given as SVG path data, with round ends and corners.
    pub fn stroke_path(&mut self, d: &str, width: f32, color: Color) {
        self.with_path(d, |raw, path| unsafe { mg_canvas_stroke_path(raw, path, width, color) });
    }
    /// Colours that change evenly from the top of the outline to its bottom.
    pub fn fill_path(&mut self, d: &str, top: Color, bottom: Color) {
        self.with_path(d, |raw, path| unsafe { mg_canvas_fill_path_gradient(raw, path, top, bottom) });
    }
    fn with_path(&mut self, d: &str, draw: impl FnOnce(*mut c_void, *const c_void)) {
        let text = CString::new(d).expect("outlines are plain text");
        unsafe {
            let path = mg_path_create(text.as_ptr());
            assert!(!path.is_null(), "not an outline: {d}");
            draw(self.raw, path);
            mg_path_destroy(path);
        }
    }
    /// One line in the middle of an area, cut off with an ellipsis if too long.
    pub fn title(&mut self, text: &str, r: Area, size: f32, weight: i32, color: Color) {
        let utf16: Vec<u16> = text.encode_utf16().collect();
        if utf16.is_empty() || r.2 < 1.0 {
            return;
        }
        let family = c"Inter";
        let style = CStyle { family: family.as_ptr(), size, weight, color, align: 1, max_lines: 1, tab_width: 0.0, font: std::ptr::null() };
        // SAFETY: the text and style live until the call returns, and the
        // library keeps neither.
        unsafe {
            let layout = mg_text_create(utf16.as_ptr(), utf16.len(), &style, 0, 0, r.2);
            if layout.is_null() {
                return;
            }
            let height = mg_text_get_metrics(layout).height;
            mg_text_draw(layout, self.raw, r.0, r.1 + (r.3 - height) / 2.0);
            mg_text_destroy(layout);
        }
    }
}

/// Draws a picture in premultiplied BGRA. `body` works in points, of which
/// `scale` pixels make one.
pub fn draw(size: Size<i32, Buffer>, scale: f64, body: impl FnOnce(&mut Canvas<'_>)) -> Vec<u8> {
    let stride = size.w.max(0) as usize * 4;
    let mut pixels = vec![0u8; stride * size.h.max(0) as usize];
    if pixels.is_empty() {
        return pixels;
    }
    // SAFETY: the canvas is destroyed before the pixels go anywhere.
    unsafe {
        let raw = mg_canvas_create_raster(pixels.as_mut_ptr().cast(), size.w, size.h, stride);
        if raw != ptr::null_mut() {
            mg_canvas_scale(raw, scale as f32, scale as f32);
            body(&mut Canvas { raw, pixels: PhantomData });
            mg_canvas_destroy(raw);
        }
    }
    pixels
}

/// A picture from a file, on an area of this size over a colour. None if the
/// file cannot be read. It takes a while for photos.
pub fn picture(file: &Path, size: Size<i32, Buffer>, placement: Placement, color: Color) -> Option<Vec<u8>> {
    /// The largest that is read; larger ones are made smaller.
    const LARGEST: i32 = 4096;
    let path = CString::new(file.as_os_str().as_bytes()).ok()?;
    // SAFETY: the picture is destroyed after its last use.
    unsafe {
        let image = mg_image_load(path.as_ptr(), LARGEST, LARGEST);
        if image.is_null() {
            return None;
        }
        let (mut w, mut h) = (0, 0);
        mg_image_get_size(image, &mut w, &mut h);
        let (x, y) = (size.w as f32 / w as f32, size.h as f32 / h as f32);
        let factor = match placement {
            Placement::Fill => x.max(y),
            Placement::Fit => x.min(y),
            Placement::Center => 1.0,
        };
        let (width, height) = (w as f32 * factor, h as f32 * factor);
        let area = CRect { x: ((size.w as f32 - width) / 2.0).round(), y: ((size.h as f32 - height) / 2.0).round(), width, height };
        let pixels = draw(size, 1.0, |canvas| {
            canvas.fill((0.0, 0.0, size.w as f32, size.h as f32), 0.0, color);
            mg_canvas_draw_image(canvas.raw, image, area, 0.0, 1.0, 0.0);
        });
        mg_image_destroy(image);
        Some(pixels)
    }
}
