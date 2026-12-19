//! Remote desktop: lets one program see the screen and act as a person at it.
//!
//! Only the program started from LARKSPUR_REMOTE_DESKTOP gets any of this, over
//! its private connection. It speaks the interfaces that `wayvnc` knows. What
//! it types and clicks takes the same path as the PC's own keyboard and mouse,
//! so that shortcuts, menus and window edges work the same from afar.
//!
//! Apps let control the computer through the desktop portal, such as RustDesk,
//! come the same way through the shell, which asked the user first.

use std::{
    collections::HashSet,
    ops::Range,
    sync::Mutex,
    time::{Duration, Instant},
};

use smithay::{
    backend::{
        allocator::Fourcc,
        input::{Axis, AxisSource, ButtonState, KeyState, Keycode},
        renderer::{
            damage::OutputDamageTracker,
            gles::{GlesRenderer, GlesTexture},
            Bind, ExportMem, Offscreen,
        },
    },
    delegate_data_control,
    input::{keyboard::KeyboardTarget, pointer::AxisFrame},
    output::Output,
    reexports::{
        wayland_protocols_misc::zwp_virtual_keyboard_v1::server::{
            zwp_virtual_keyboard_manager_v1::{self, ZwpVirtualKeyboardManagerV1},
            zwp_virtual_keyboard_v1::{self, ZwpVirtualKeyboardV1},
        },
        wayland_protocols_wlr::{
            screencopy::v1::server::{
                zwlr_screencopy_frame_v1::{self, Flags, ZwlrScreencopyFrameV1},
                zwlr_screencopy_manager_v1::{self, ZwlrScreencopyManagerV1},
            },
            virtual_pointer::v1::server::{
                zwlr_virtual_pointer_manager_v1::{self, ZwlrVirtualPointerManagerV1},
                zwlr_virtual_pointer_v1::{self, ZwlrVirtualPointerV1},
            },
        },
        wayland_server::{
            backend::ClientId,
            protocol::{wl_buffer::WlBuffer, wl_pointer, wl_shm},
            Client, DataInit, Dispatch, DisplayHandle, GlobalDispatch, New, Resource, WEnum,
        },
    },
    utils::{Physical, Point, Rectangle, Size, Transform, SERIAL_COUNTER},
    wayland::{
        selection::wlr_data_control::{DataControlHandler, DataControlState},
        shm::with_buffer_contents_mut,
    },
};

use crate::{
    capture::is_capture,
    render::SceneElement,
    state::{ClientState, Larkspur, Role},
};

/// Marks the globals that only the remote desktop program sees.
pub struct RemoteOnly;

pub fn is_remote_desktop(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == Role::RemoteDesktop)
}

/// Announces the interfaces. The clipboard's has its own state to keep.
pub fn announce(dh: &DisplayHandle) -> DataControlState {
    dh.create_global::<Larkspur, ZwlrScreencopyManagerV1, _>(3, RemoteOnly);
    dh.create_global::<Larkspur, ZwlrVirtualPointerManagerV1, _>(2, RemoteOnly);
    dh.create_global::<Larkspur, ZwpVirtualKeyboardManagerV1, _>(1, RemoteOnly);
    DataControlState::new::<Larkspur, _>(dh, None, is_remote_desktop)
}

impl DataControlHandler for Larkspur {
    fn data_control_state(&self) -> &DataControlState {
        &self.data_control_state
    }
}
delegate_data_control!(Larkspur);

// ---- The screen ----

/// A picture the program has asked for.
pub struct Capture {
    screen: u32,
    /// Whether what chooses the picture is in it too.
    shows_tools: bool,
    frame: ZwlrScreencopyFrameV1,
    buffer: WlBuffer,
    /// Wait until something has changed since the last picture.
    when_changed: bool,
    cursor: bool,
    area: Rectangle<i32, Physical>,
}

/// The screen as last sent. Only what changed is drawn and fetched again.
pub struct Mirror {
    texture: GlesTexture,
    tracker: OutputDamageTracker,
    pixels: Vec<u8>,
    size: Size<i32, Physical>,
    kind: Kind,
}

/// With the pointer, and with what chooses the picture.
type Kind = (bool, bool);

const PIXEL: usize = 4;

impl Mirror {
    fn new(renderer: &mut GlesRenderer, size: Size<i32, Physical>, scale: f64, kind: Kind) -> Result<Self, Box<dyn std::error::Error>> {
        Ok(Self {
            texture: renderer.create_buffer(Fourcc::Abgr8888, (size.w, size.h).into())?,
            tracker: OutputDamageTracker::new(size, scale, Transform::Normal),
            pixels: vec![0; size.w as usize * size.h as usize * PIXEL],
            size,
            kind,
        })
    }

    /// Returns what changed.
    fn update(&mut self, renderer: &mut GlesRenderer, elements: &[&SceneElement]) -> Result<Vec<Rectangle<i32, Physical>>, Box<dyn std::error::Error>> {
        let mut target = renderer.bind(&mut self.texture)?;
        let result = self.tracker.render_output(renderer, &mut target, 1, elements, [0.0, 0.0, 0.0, 1.0])?;
        let screen = Rectangle::from_size(self.size);
        let changed: Vec<_> = result.damage.into_iter().flatten().filter_map(|r| r.intersection(screen)).collect();
        let Some(area) = changed.iter().copied().reduce(Rectangle::merge) else { return Ok(changed) };

        let region = Rectangle::new((area.loc.x, area.loc.y).into(), (area.size.w, area.size.h).into());
        // In memory this is blue, green, red, unused, as the program expects.
        let mapping = renderer.copy_framebuffer(&target, region, Fourcc::Argb8888)?;
        let fetched = renderer.map_texture(&mapping)?;
        let (row, stride) = (area.size.w as usize * PIXEL, self.size.w as usize * PIXEL);
        let start = area.loc.y as usize * stride + area.loc.x as usize * PIXEL;
        for (from, to) in fetched.chunks_exact(row).zip(self.pixels[start..].chunks_mut(stride)) {
            to[..row].copy_from_slice(from);
        }
        Ok(changed)
    }
}

impl Larkspur {
    /// Hands out the pictures that were asked for. `pointer` is how many of the
    /// elements, which start at the front, make up the pointer, and `tools` are
    /// those of the program that takes pictures.
    pub fn fulfil_captures(&mut self, screen: usize, elements: &[SceneElement], pointer: usize, tools: Range<usize>) {
        let on = self.screens[screen].id;
        self.captures.retain(|capture| {
            let exists = self.screens.iter().any(|s| s.id == capture.screen);
            if !exists {
                capture.frame.failed();
            }
            exists && capture.frame.is_alive()
        });
        let mut kinds: Vec<Kind> = self.captures.iter().filter(|c| c.screen == on).map(|c| (c.cursor, c.shows_tools)).collect();
        kinds.sort();
        kinds.dedup();
        for kind in kinds {
            let wanted = elements.iter().enumerate().filter(|(i, _)| (kind.0 || *i >= pointer) && (kind.1 || !tools.contains(i)));
            let wanted: Vec<_> = wanted.map(|(_, element)| element).collect();
            self.fulfil_kind(screen, on, &wanted, kind);
        }
    }

    fn fulfil_kind(&mut self, screen: usize, on: u32, elements: &[&SceneElement], kind: Kind) {
        self.last_capture = Some(Instant::now());
        let is_meant = |c: &Capture| c.screen == on && (c.cursor, c.shows_tools) == kind;
        let changed = match self.update_mirror(screen, elements, kind) {
            Ok(changed) => changed,
            Err(err) => {
                tracing::error!("cannot copy the screen: {err}");
                self.screens[screen].mirrors.retain(|m| m.kind != kind);
                self.captures.retain(|capture| {
                    if is_meant(capture) {
                        capture.frame.failed();
                    }
                    !is_meant(capture)
                });
                return;
            }
        };
        let mirror = self.screens[screen].mirrors.iter().find(|m| m.kind == kind).unwrap();
        let time = self.start_time.elapsed();
        self.captures.retain(|capture| {
            if !is_meant(capture) || capture.when_changed && changed.is_empty() {
                return true;
            }
            capture.deliver(mirror, &changed, time);
            false
        });
    }

    fn update_mirror(&mut self, screen: usize, elements: &[&SceneElement], kind: Kind) -> Result<Vec<Rectangle<i32, Physical>>, Box<dyn std::error::Error>> {
        let screen = &mut self.screens[screen];
        let size = screen.pixels();
        let renderer = &mut self.backend.renderer;
        screen.mirrors.retain(|m| m.size == size);
        let known = screen.mirrors.iter().position(|m| m.kind == kind);
        let index = match known {
            Some(index) => index,
            None => {
                let scale = screen.scale();
                screen.mirrors.push(Mirror::new(renderer, size, scale, kind)?);
                screen.mirrors.len() - 1
            }
        };
        screen.mirrors[index].update(renderer, elements)
    }
}

impl Capture {
    fn deliver(&self, mirror: &Mirror, changed: &[Rectangle<i32, Physical>], time: Duration) {
        let area = self.area;
        let row = area.size.w as usize * PIXEL;
        let copied = with_buffer_contents_mut(&self.buffer, |memory, length, buffer| {
            let fits = (buffer.width, buffer.height) == (area.size.w, area.size.h)
                && matches!(buffer.format, wl_shm::Format::Xrgb8888 | wl_shm::Format::Argb8888)
                && buffer.offset >= 0
                && buffer.stride as usize >= row
                && buffer.offset as usize + buffer.stride as usize * (area.size.h as usize - 1) + row <= length;
            if !fits {
                return false;
            }
            let stride = mirror.size.w as usize * PIXEL;
            let first = area.loc.y as usize * stride + area.loc.x as usize * PIXEL;
            for (y, from) in mirror.pixels[first..].chunks(stride).take(area.size.h as usize).enumerate() {
                // SAFETY: the check above keeps every row within the memory, and
                // the program cannot see `pixels`, so the two never overlap.
                unsafe {
                    let to = memory.add(buffer.offset as usize + y * buffer.stride as usize);
                    std::ptr::copy_nonoverlapping(from.as_ptr(), to, row);
                }
            }
            true
        });
        match copied {
            Ok(true) => {}
            Ok(false) => {
                self.frame.post_error(zwlr_screencopy_frame_v1::Error::InvalidBuffer, "the buffer does not fit the picture");
                return;
            }
            Err(_) => return self.frame.failed(),
        }
        self.frame.flags(Flags::empty());
        if self.when_changed {
            for part in changed.iter().filter_map(|r| r.intersection(area)) {
                let at = part.loc - area.loc;
                self.frame.damage(at.x as u32, at.y as u32, part.size.w as u32, part.size.h as u32);
            }
        }
        let seconds = time.as_secs();
        self.frame.ready((seconds >> 32) as u32, seconds as u32, time.subsec_nanos());
    }
}

pub struct FrameData {
    screen: u32,
    cursor: bool,
    area: Rectangle<i32, Physical>,
    used: Mutex<bool>,
}

impl GlobalDispatch<ZwlrScreencopyManagerV1, RemoteOnly> for Larkspur {
    fn bind(state: &mut Self, _: &DisplayHandle, _: &Client, new: New<ZwlrScreencopyManagerV1>, _: &RemoteOnly, init: &mut DataInit<'_, Self>) {
        init.init(new, ());
        // A newcomer has nothing yet, so all of the screen counts as changed.
        state.screens.iter_mut().for_each(|s| s.mirrors.clear());
    }

    fn can_view(client: Client, _: &RemoteOnly) -> bool {
        is_remote_desktop(&client) || is_capture(&client)
    }
}

impl Dispatch<ZwlrScreencopyManagerV1, ()> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &ZwlrScreencopyManagerV1, request: zwlr_screencopy_manager_v1::Request, _: &(),
        _: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        use zwlr_screencopy_manager_v1::Request;
        let (Request::CaptureOutput { ref output, .. } | Request::CaptureOutputRegion { ref output, .. }) = request else { return };
        let source = state.screens.iter().find(|s| s.output.owns(output));
        let id = source.map_or(0, |s| s.id);
        let screen = Rectangle::from_size(source.map(|s| s.pixels()).unwrap_or_default());
        let (frame, cursor, area) = match request {
            Request::CaptureOutput { frame, overlay_cursor, .. } => (frame, overlay_cursor, Some(screen)),
            Request::CaptureOutputRegion { frame, overlay_cursor, x, y, width, height, .. } => {
                let scale = source.map_or(1.0, |s| s.scale());
                let wanted = Rectangle::<f64, smithay::utils::Logical>::new(
                    (x as f64, y as f64).into(),
                    (width.max(0) as f64, height.max(0) as f64).into(),
                );
                (frame, overlay_cursor, wanted.to_physical(scale).to_i32_round().intersection(screen))
            }
            _ => return,
        };
        let area = area.filter(|a| !a.is_empty());
        let data = FrameData { screen: id, cursor: cursor != 0, area: area.unwrap_or_default(), used: Mutex::new(false) };
        let frame = init.init(frame, data);
        let Some(area) = area else { return frame.failed() };
        let (w, h) = (area.size.w as u32, area.size.h as u32);
        frame.buffer(wl_shm::Format::Xrgb8888, w, h, w * PIXEL as u32);
        if frame.version() >= 3 {
            frame.buffer_done();
        }
    }
}

impl Dispatch<ZwlrScreencopyFrameV1, FrameData> for Larkspur {
    fn request(
        state: &mut Self, client: &Client, frame: &ZwlrScreencopyFrameV1, request: zwlr_screencopy_frame_v1::Request, data: &FrameData,
        _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use zwlr_screencopy_frame_v1::{Error, Request};
        let (buffer, when_changed) = match request {
            Request::Copy { buffer } => (buffer, false),
            Request::CopyWithDamage { buffer } => (buffer, true),
            _ => return,
        };
        if std::mem::replace(&mut *data.used.lock().unwrap(), true) {
            return frame.post_error(Error::AlreadyUsed, "each frame can be copied once");
        }
        let (cursor, area) = (data.cursor, data.area);
        // Dark displays show nothing, also to somebody elsewhere.
        state.somebody_is_looking();
        state.captures.push(Capture { screen: data.screen, shows_tools: !is_capture(client), frame: frame.clone(), buffer, when_changed, cursor, area });
        // Something may have changed since the last picture.
        state.needs_redraw = true;
    }
}

// ---- The pointer ----

#[derive(Default)]
pub struct PointerData(Mutex<RemotePointer>, Option<Output>);

#[derive(Default)]
struct RemotePointer {
    held: HashSet<u32>,
    /// Scrolling, collected until the frame ends.
    scroll: Option<AxisFrame>,
}

impl GlobalDispatch<ZwlrVirtualPointerManagerV1, RemoteOnly> for Larkspur {
    fn bind(_: &mut Self, _: &DisplayHandle, _: &Client, new: New<ZwlrVirtualPointerManagerV1>, _: &RemoteOnly, init: &mut DataInit<'_, Self>) {
        init.init(new, ());
    }

    fn can_view(client: Client, _: &RemoteOnly) -> bool {
        is_remote_desktop(&client)
    }
}

impl Dispatch<ZwlrVirtualPointerManagerV1, ()> for Larkspur {
    fn request(
        _: &mut Self, _: &Client, _: &ZwlrVirtualPointerManagerV1, request: zwlr_virtual_pointer_manager_v1::Request, _: &(),
        _: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        use zwlr_virtual_pointer_manager_v1::Request;
        match request {
            Request::CreateVirtualPointer { id, .. } => {
                init.init(id, PointerData::default());
            }
            Request::CreateVirtualPointerWithOutput { id, output, .. } => {
                init.init(id, PointerData(Default::default(), output.as_ref().and_then(Output::from_resource)));
            }
            _ => {}
        }
    }
}

fn axis_of(axis: WEnum<wl_pointer::Axis>) -> Option<Axis> {
    match axis.into_result().ok()? {
        wl_pointer::Axis::VerticalScroll => Some(Axis::Vertical),
        wl_pointer::Axis::HorizontalScroll => Some(Axis::Horizontal),
        _ => None,
    }
}

impl Dispatch<ZwlrVirtualPointerV1, PointerData> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &ZwlrVirtualPointerV1, request: zwlr_virtual_pointer_v1::Request, data: &PointerData,
        _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use zwlr_virtual_pointer_v1::Request;
        state.somebody_is_there();
        let mut remote = data.0.lock().unwrap();
        match request {
            Request::Motion { time, dx, dy } => {
                let pos = state.seat.get_pointer().unwrap().current_location() + Point::from((dx, dy));
                state.pointer_moved(pos, time);
            }
            Request::MotionAbsolute { time, x, y, x_extent, y_extent } if x_extent > 0 && y_extent > 0 => {
                let screen = data.1.as_ref().and_then(|output| state.space.output_geometry(output));
                let screen = screen.unwrap_or_else(|| state.screen());
                let part = |at: u32, of: u32, length: i32| at as f64 / of as f64 * length as f64;
                let at = (part(x, x_extent, screen.size.w as i32), part(y, y_extent, screen.size.h as i32));
                state.pointer_moved(screen.loc.to_f64() + Point::from(at), time);
            }
            Request::Button { time, button, state: pressed } => {
                let pressed = pressed == WEnum::Value(wl_pointer::ButtonState::Pressed);
                let is_new = if pressed { remote.held.insert(button) } else { remote.held.remove(&button) };
                if is_new {
                    state.press_button(button, if pressed { ButtonState::Pressed } else { ButtonState::Released }, time);
                }
            }
            Request::Axis { time, axis, value } => {
                let Some(axis) = axis_of(axis) else { return };
                let scroll = remote.scroll.take().unwrap_or(AxisFrame::new(time));
                remote.scroll = Some(scroll.value(axis, value));
            }
            Request::AxisDiscrete { time, axis, value, discrete } => {
                let Some(axis) = axis_of(axis) else { return };
                let scroll = remote.scroll.take().unwrap_or(AxisFrame::new(time));
                remote.scroll = Some(scroll.value(axis, value).v120(axis, discrete.clamp(-100, 100) * 120));
            }
            Request::AxisSource { axis_source } => {
                let source = match axis_source {
                    WEnum::Value(wl_pointer::AxisSource::Finger) => AxisSource::Finger,
                    WEnum::Value(wl_pointer::AxisSource::Continuous) => AxisSource::Continuous,
                    _ => AxisSource::Wheel,
                };
                let time = state.start_time.elapsed().as_millis() as u32;
                remote.scroll = Some(remote.scroll.take().unwrap_or(AxisFrame::new(time)).source(source));
            }
            Request::AxisStop { time, axis } => {
                let Some(axis) = axis_of(axis) else { return };
                remote.scroll = Some(remote.scroll.take().unwrap_or(AxisFrame::new(time)).stop(axis));
            }
            Request::Frame => {
                if let Some(scroll) = remote.scroll.take() {
                    state.scroll_by(scroll);
                }
            }
            _ => {}
        }
    }

    /// Nobody is there to let go any more.
    fn destroyed(state: &mut Self, _: ClientId, _: &ZwlrVirtualPointerV1, data: &PointerData) {
        let held = std::mem::take(&mut data.0.lock().unwrap().held);
        let time = state.start_time.elapsed().as_millis() as u32;
        held.into_iter().for_each(|button| state.press_button(button, ButtonState::Released, time));
    }
}

// ---- The keyboard ----

#[derive(Default)]
pub struct KeyboardData(Mutex<RemoteKeyboard>);

#[derive(Default)]
struct RemoteKeyboard {
    held: HashSet<u32>,
    /// The modifiers the next key is meant to be typed with.
    modifiers: u32,
}

// Bits of the modifiers as xkb numbers them, the same in every layout.
const SHIFT: u32 = 1 << 0;
const LEVEL3: u32 = 1 << 7;

/// Shift, Control, Option, Command and the locks, as the kernel numbers them.
fn is_modifier(key: u32) -> bool {
    matches!(key, 29 | 42 | 54 | 56 | 58 | 69 | 97 | 100 | 125 | 126)
}

impl GlobalDispatch<ZwpVirtualKeyboardManagerV1, RemoteOnly> for Larkspur {
    fn bind(_: &mut Self, _: &DisplayHandle, _: &Client, new: New<ZwpVirtualKeyboardManagerV1>, _: &RemoteOnly, init: &mut DataInit<'_, Self>) {
        init.init(new, RemoteOnly);
    }

    fn can_view(client: Client, _: &RemoteOnly) -> bool {
        is_remote_desktop(&client)
    }
}

impl Dispatch<ZwpVirtualKeyboardManagerV1, RemoteOnly> for Larkspur {
    fn request(
        _: &mut Self, _: &Client, _: &ZwpVirtualKeyboardManagerV1, request: zwp_virtual_keyboard_manager_v1::Request, _: &RemoteOnly,
        _: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        if let zwp_virtual_keyboard_manager_v1::Request::CreateVirtualKeyboard { id, .. } = request {
            init.init(id, KeyboardData::default());
        }
    }
}

impl Dispatch<ZwpVirtualKeyboardV1, KeyboardData> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &ZwpVirtualKeyboardV1, request: zwp_virtual_keyboard_v1::Request, data: &KeyboardData,
        _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use zwp_virtual_keyboard_v1::Request;
        let mut remote = data.0.lock().unwrap();
        match request {
            Request::Key { time, key, state: pressed } if key < 0x300 => {
                let pressed = pressed == 1;
                // Viewers repeat held keys; apps do that by themselves.
                let is_new = if pressed { remote.held.insert(key) } else { remote.held.remove(&key) };
                if is_new {
                    let modifiers = (!is_modifier(key)).then_some(remote.modifiers);
                    state.remote_key(key, pressed, modifiers, time);
                }
            }
            Request::Modifiers { mods_depressed, .. } => remote.modifiers = mods_depressed,
            // Our own keyboard layout applies, and the program is set to the same.
            _ => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, _: &ZwpVirtualKeyboardV1, data: &KeyboardData) {
        let held = std::mem::take(&mut data.0.lock().unwrap().held);
        let time = state.start_time.elapsed().as_millis() as u32;
        held.into_iter().for_each(|key| state.remote_key(key, false, None, time));
    }
}

impl Larkspur {
    /// Some viewers send "A" without ever pressing Shift. The program then asks
    /// for Shift during this key alone.
    pub fn remote_key(&mut self, key: u32, pressed: bool, modifiers: Option<u32>, time: u32) {
        self.somebody_is_there();
        let keyboard = self.seat.get_keyboard().unwrap();
        let before = keyboard.modifier_state();
        let mut during = before;
        if let Some(modifiers) = modifiers {
            during.shift = modifiers & SHIFT != 0;
            during.iso_level3_shift = modifiers & LEVEL3 != 0;
        }
        let differs = during.shift != before.shift || during.iso_level3_shift != before.iso_level3_shift;
        if differs {
            self.show_modifiers(during);
        }
        let state = if pressed { KeyState::Pressed } else { KeyState::Released };
        self.press_key(Keycode::new(key + 8), state, time);
        if differs {
            self.show_modifiers(before);
        }
    }

    fn show_modifiers(&mut self, modifiers: smithay::input::keyboard::ModifiersState) {
        let keyboard = self.seat.get_keyboard().unwrap();
        keyboard.set_modifier_state(modifiers);
        if let Some(focus) = keyboard.current_focus() {
            let seat = self.seat.clone();
            KeyboardTarget::modifiers(&focus, &seat, self, keyboard.modifier_state(), SERIAL_COUNTER.next_serial());
        }
    }
}

// ---- Apps let control the computer through the portal ----

impl Larkspur {
    fn now(&self) -> u32 {
        self.start_time.elapsed().as_millis() as u32
    }

    /// To a place of a picture of a screen, as large as the app was sent it.
    pub fn remote_point(&mut self, screen: &str, x: f64, y: f64, width: u32, height: u32) {
        self.somebody_is_there();
        let Some(screen) = self.screens.iter().find(|s| s.name == screen) else { return };
        let Some(area) = self.space.output_geometry(&screen.output) else { return };
        if width == 0 || height == 0 {
            return;
        }
        let at = (x.clamp(0.0, width as f64) / width as f64 * area.size.w as f64, y.clamp(0.0, height as f64) / height as f64 * area.size.h as f64);
        let time = self.now();
        self.pointer_moved(area.loc.to_f64() + Point::from(at), time);
    }

    pub fn remote_move(&mut self, dx: f64, dy: f64) {
        self.somebody_is_there();
        let pos = self.seat.get_pointer().unwrap().current_location() + Point::from((dx, dy));
        let time = self.now();
        self.pointer_moved(pos, time);
    }

    pub fn remote_button(&mut self, button: u32, pressed: bool) {
        self.somebody_is_there();
        let time = self.now();
        self.press_button(button, if pressed { ButtonState::Pressed } else { ButtonState::Released }, time);
    }

    /// As a trackpad does, or by steps of a wheel.
    pub fn remote_scroll(&mut self, dx: f64, dy: f64, steps: (i32, i32), finished: bool) {
        self.somebody_is_there();
        let mut frame = AxisFrame::new(self.now());
        if steps != (0, 0) {
            frame = frame.source(AxisSource::Wheel);
            for (axis, n) in [(Axis::Horizontal, steps.0), (Axis::Vertical, steps.1)] {
                if n != 0 {
                    let n = n.clamp(-100, 100);
                    frame = frame.value(axis, n as f64 * 15.0).v120(axis, n * 120);
                }
            }
        } else {
            frame = frame.source(AxisSource::Finger);
            for (axis, value) in [(Axis::Horizontal, dx), (Axis::Vertical, dy)] {
                if value != 0.0 {
                    frame = frame.value(axis, value);
                }
                if finished {
                    frame = frame.stop(axis);
                }
            }
        }
        self.scroll_by(frame);
    }

    /// A key as the kernel numbers it, or the key of the user's layout with a symbol.
    pub fn remote_typed(&mut self, key: u32, is_symbol: bool, pressed: bool) {
        let time = self.now();
        if !is_symbol {
            if key < 0x300 {
                self.remote_key(key, pressed, None, time);
            }
            return;
        }
        let Some((code, modifiers)) = self.key_with_symbol(key) else { return };
        self.remote_key(code, pressed, Some(modifiers), time);
    }

    /// The key of the layout in use that types a symbol, with Shift and Option as it needs.
    fn key_with_symbol(&mut self, symbol: u32) -> Option<(u32, u32)> {
        let keyboard = self.seat.get_keyboard().unwrap();
        keyboard.with_xkb_state(self, |context| {
            let xkb = context.xkb().lock().unwrap();
            // SAFETY: the keymap does not outlive the lock.
            let (keymap, layout) = (unsafe { xkb.keymap() }, xkb.active_layout());
            // Plain keys first, then with Shift, with Option, with both.
            [0, SHIFT, LEVEL3, SHIFT | LEVEL3].into_iter().enumerate().find_map(|(level, modifiers)| {
                (1..0x300u32).find_map(|code| {
                    let symbols = keymap.key_get_syms_by_level((code + 8).into(), layout.0, level as u32);
                    (symbols.len() == 1 && symbols[0].raw() == symbol).then_some((code, modifiers))
                })
            })
        })
    }
}
