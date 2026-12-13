//! Pictures and films of the screen, which a program of ours takes.
//!
//! Every other app has to do without: what is on the screen may be anything.
//! The program is started when the user asks for a picture. It gets its own
//! connection, so nobody can pass for it, and ends by itself when it is done.

use std::{
    io::Read,
    sync::{Arc, Mutex},
};

use smithay::{
    reexports::wayland_server::{
        backend::ClientId,
        protocol::{wl_shm, wl_surface::WlSurface},
        Client, DataInit, Dispatch, DisplayHandle, GlobalDispatch, New, Resource,
    },
    utils::{Physical, Size},
    wayland::{selection::data_device::set_data_device_selection, shm::with_buffer_contents_mut},
};

use crate::{
    protocols::capture::{
        larkspur_capture_v1::{self, Kind, LarkspurCaptureV1},
        larkspur_picture_v1::{self, LarkspurPictureV1},
    },
    rules::is_sheet,
    state::{ClientState, Larkspur, Role},
    window::Window,
};

/// No picture on the clipboard is larger than this, in bytes.
const MOST: u64 = 512 << 20;

pub struct Tool {
    command: Option<String>,
    is_running: bool,
    /// It came so far as to hear what was asked.
    was_ready: bool,
    object: Option<LarkspurCaptureV1>,
    /// What was asked for before it was ready.
    asked: Vec<(Kind, bool)>,
    is_recording: bool,
    /// The windows that it was last told of.
    windows: Vec<Window>,
}

impl Tool {
    pub fn new(dh: &DisplayHandle) -> Self {
        dh.create_global::<Larkspur, LarkspurCaptureV1, _>(1, ());
        Self {
            command: std::env::var("LARKSPUR_SCREENSHOT").ok().filter(|command| !command.is_empty()),
            is_running: false,
            was_ready: false,
            object: None,
            asked: Vec::new(),
            is_recording: false,
            windows: Vec::new(),
        }
    }

    pub fn is_recording(&self) -> bool {
        self.is_recording
    }
}

pub fn is_capture(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == Role::Capture)
}

pub fn is_capture_surface(surface: &WlSurface) -> bool {
    surface.client().is_some_and(|client| is_capture(&client))
}

impl Larkspur {
    pub fn take_picture(&mut self, kind: Kind, to_clipboard: bool) {
        if self.lock.is_locked() {
            return;
        }
        if let Some(object) = &self.capture.object {
            self.tell_scales(object);
            return object.asked(kind, to_clipboard as u32);
        }
        self.capture.asked.push((kind, to_clipboard));
        self.run_capture();
    }

    fn tell_scales(&self, object: &LarkspurCaptureV1) {
        for screen in self.screens.iter() {
            object.screen(screen.name.clone(), screen.scale());
        }
    }

    fn run_capture(&mut self) {
        if self.capture.is_running {
            return;
        }
        let Some(command) = self.capture.command.clone() else {
            self.capture.asked.clear();
            return tracing::warn!("there is no program for pictures of the screen");
        };
        (self.capture.is_running, self.capture.was_ready) = (true, false);
        let ended = |state: &mut Larkspur, status: String| {
            state.capture.is_running = false;
            state.capture.object = None;
            state.capture.windows.clear();
            state.set_recording(false);
            // Copies of whole screens, which take much memory.
            state.screens.iter_mut().for_each(|s| s.mirrors.clear());
            if !status.ends_with(": 0") || !state.capture.was_ready {
                tracing::warn!("the screenshot program ended ({status})");
                // Otherwise one that cannot start would be tried for ever.
                state.capture.asked.clear();
            } else if !state.capture.asked.is_empty() {
                // It was asked just as it was about to go.
                state.run_capture();
            }
        };
        if let Err(err) = self.run_helper(Role::Capture, &command, Vec::new(), ended) {
            tracing::error!("cannot start the screenshot program: {err}");
            self.capture.is_running = false;
            self.capture.asked.clear();
        }
    }

    pub fn stop_recording(&mut self) {
        if let Some(object) = self.capture.object.as_ref().filter(|_| self.capture.is_recording) {
            object.stop();
        }
    }

    fn set_recording(&mut self, is_on: bool) {
        if std::mem::replace(&mut self.capture.is_recording, is_on) != is_on {
            self.shell.recording(is_on);
        }
    }

    fn list_windows(&mut self, object: &LarkspurCaptureV1) {
        self.capture.windows.clear();
        for screen in 0..self.screens.len() {
            let origin = self.area(screen).loc.to_f64();
            for seen in self.seen_on(screen) {
                // Sheets belong to the window below them.
                let Some(frame) = self.drawn_frame(&seen.window).filter(|f| !f.is_empty() && !is_sheet(&seen.window)) else { continue };
                object.window(
                    self.capture.windows.len() as u32,
                    self.screens[screen].name.clone(),
                    seen.window.title(),
                    frame.loc.x - origin.x,
                    frame.loc.y - origin.y,
                    frame.size.w,
                    frame.size.h,
                );
                self.capture.windows.push(seen.window);
            }
        }
        object.windows_done();
    }
}

impl GlobalDispatch<LarkspurCaptureV1, ()> for Larkspur {
    fn bind(state: &mut Self, _: &DisplayHandle, _: &Client, new: New<LarkspurCaptureV1>, _: &(), init: &mut DataInit<'_, Self>) {
        let object = init.init(new, ());
        state.tell_scales(&object);
        for (kind, to_clipboard) in state.capture.asked.drain(..) {
            object.asked(kind, to_clipboard as u32);
        }
        state.capture.was_ready = true;
        state.capture.object = Some(object);
    }

    fn can_view(client: Client, _: &()) -> bool {
        is_capture(&client)
    }
}

impl Dispatch<LarkspurCaptureV1, ()> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, object: &LarkspurCaptureV1, request: larkspur_capture_v1::Request, _: &(), dh: &DisplayHandle,
        init: &mut DataInit<'_, Self>,
    ) {
        match request {
            larkspur_capture_v1::Request::ListWindows => state.list_windows(object),
            larkspur_capture_v1::Request::PutOnClipboard { file } => {
                let mut picture = Vec::new();
                match std::fs::File::from(file).take(MOST).read_to_end(&mut picture) {
                    Ok(_) => set_data_device_selection(dh, &state.seat, vec!["image/png".into()], Arc::new(picture)),
                    Err(err) => tracing::warn!("cannot copy a picture: {err}"),
                }
            }
            larkspur_capture_v1::Request::SetRecording { is_on } => state.set_recording(is_on != 0),
            larkspur_capture_v1::Request::TakeWindow { id, window, with_shadow } => {
                let window = state.capture.windows.get(window as usize).cloned();
                let taken = window.ok_or_else(|| "there is no such window".into()).and_then(|w| state.picture_of(&w, with_shadow != 0));
                match taken {
                    Ok((size, scale, pixels)) => {
                        let picture = init.init(id, Some(Taken { size, pixels: Mutex::new(pixels) }));
                        picture.size(size.w as u32, size.h as u32, scale);
                    }
                    Err(err) => {
                        tracing::warn!("no picture of a window: {err}");
                        init.init(id, None).failed();
                    }
                }
            }
            _ => {}
        }
    }

    /// It goes: what is asked for from now on is for the next one.
    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurCaptureV1, _: &()) {
        state.capture.object.take_if(|now| now == object);
    }
}

pub struct Taken {
    size: Size<i32, Physical>,
    /// Empty once they have been copied.
    pixels: Mutex<Vec<u8>>,
}

impl Dispatch<LarkspurPictureV1, Option<Taken>> for Larkspur {
    fn request(
        _: &mut Self, _: &Client, object: &LarkspurPictureV1, request: larkspur_picture_v1::Request, taken: &Option<Taken>,
        _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        let larkspur_picture_v1::Request::Copy { buffer } = request else { return };
        let Some(taken) = taken else { return object.failed() };
        let pixels = std::mem::take(&mut *taken.pixels.lock().unwrap());
        let (row, rows) = (taken.size.w as usize * 4, taken.size.h as usize);
        let copied = with_buffer_contents_mut(&buffer, |memory, length, buffer| {
            let fits = (buffer.width, buffer.height) == (taken.size.w, taken.size.h)
                && buffer.format == wl_shm::Format::Argb8888
                && buffer.offset >= 0
                && buffer.stride as usize >= row
                && buffer.offset as usize + buffer.stride as usize * (rows - 1) + row <= length
                && pixels.len() == row * rows;
            for (y, from) in pixels.chunks_exact(row).enumerate().filter(|_| fits) {
                // SAFETY: the check above keeps every row within the memory.
                unsafe { std::ptr::copy_nonoverlapping(from.as_ptr(), memory.add(buffer.offset as usize + y * buffer.stride as usize), row) };
            }
            fits
        });
        if copied.unwrap_or(false) { object.ready() } else { object.failed() }
    }
}
