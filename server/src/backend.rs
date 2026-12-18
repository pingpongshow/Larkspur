//! Display, GPU and input device setup.

use smithay::{
    backend::{
        allocator::{
            gbm::{GbmAllocator, GbmBufferFlags, GbmDevice},
            Fourcc,
        },
        drm::{DrmDevice, DrmDeviceFd, DrmEvent, GbmBufferedSurface},
        egl::{
            self,
            context::{GlAttributes, PixelFormatRequirements},
            ffi::egl as raw,
            EGLContext, EGLDisplay,
        },
        input::InputEvent,
        libinput::{LibinputInputBackend, LibinputSessionInterface},
        renderer::gles::GlesRenderer,
        session::{libseat::LibSeatSession, Event as SessionEvent, Session},
        udev::{primary_gpu, UdevBackend, UdevEvent},
    },
    reexports::{
        drm::control::{connector, crtc, property, Device as ControlDevice, Mode, ModeFlags, ModeTypeFlags},
        input::Libinput,
        rustix::fs::OFlags,
    },
    utils::DeviceFd,
};

use crate::{edid::Monitor, state::Larkspur};
use calloop::EventLoop;

pub type Surface = GbmBufferedSurface<GbmAllocator<DrmDeviceFd>, ()>;

pub struct Backend {
    pub renderer: GlesRenderer,
    egl: EGLDisplay,
    /// Says whether the GPU was reset, if the driver can tell.
    reset_status: Option<unsafe extern "C" fn() -> u32>,
    pub drm: DrmDevice,
    gbm: GbmDevice<DrmDeviceFd>,
    pub session: LibSeatSession,
    pub gpu_dev_id: u64,
    /// The screens are still as another program left them.
    is_untouched: bool,
}

pub fn init(event_loop: &mut EventLoop<Larkspur>) -> Result<Backend, Box<dyn std::error::Error>> {
    let (mut session, notifier) = LibSeatSession::new()?;
    let seat = session.seat();
    let path = primary_gpu(&seat)?.ok_or("no GPU found")?;
    let gpu_dev_id = smithay::reexports::rustix::fs::stat(&path)?.st_rdev;
    let fd = session.open(
        &path,
        OFlags::RDWR | OFlags::CLOEXEC | OFlags::NOCTTY | OFlags::NONBLOCK,
    )?;
    let fd = DrmDeviceFd::new(DeviceFd::from(fd));
    // What the screens show stays until we have a picture; see `open`.
    let (drm, drm_notifier) = DrmDevice::new(fd.clone(), false)?;
    let gbm = GbmDevice::new(fd)?;

    // SAFETY: the GBM device outlives the display, which keeps its own clone.
    let egl = unsafe { EGLDisplay::new(gbm.clone())? };
    let (renderer, reset_status) = new_renderer(&egl)?;

    let handle = event_loop.handle();
    handle.insert_source(drm_notifier, |event, _, state| match event {
        DrmEvent::VBlank(crtc) => state.frame_shown(crtc),
        DrmEvent::Error(err) => tracing::error!("display error: {err}"),
    })?;

    // The kernel reports a plugged or unplugged screen as a change of the GPU.
    handle.insert_source(UdevBackend::new(&seat)?, move |event, _, state| {
        if matches!(event, UdevEvent::Changed { device_id } if device_id == gpu_dev_id) {
            state.update_screens();
        }
    })?;

    let mut libinput =
        Libinput::new_with_udev::<LibinputSessionInterface<LibSeatSession>>(session.clone().into());
    libinput
        .udev_assign_seat(&seat)
        .map_err(|_| "cannot attach input devices to the seat")?;
    handle.insert_source(LibinputInputBackend::new(libinput.clone()), |mut event, _, state| {
        match &mut event {
            InputEvent::DeviceAdded { device } => state.devices.added(device),
            InputEvent::DeviceRemoved { device } => state.devices.removed(device),
            _ => {}
        }
        if matches!(event, InputEvent::DeviceAdded { .. } | InputEvent::DeviceRemoved { .. }) {
            state.tell_tablet_mode();
        }
        state.process_input_event(event)
    })?;

    handle.insert_source(notifier, move |event, _, state| match event {
        SessionEvent::PauseSession => {
            libinput.suspend();
            state.screen_reader.forget_held_keys();
            state.backend.drm.pause();
        }
        SessionEvent::ActivateSession => {
            if libinput.resume().is_err() {
                tracing::error!("cannot resume input devices");
            }
            if let Err(err) = state.backend.drm.activate(true) {
                tracing::error!("cannot resume display: {err}");
            }
            state.reset_screens();
            // Screens may have come and gone in the meantime.
            state.update_screens();
        }
    })?;

    Ok(Backend { renderer, egl, reset_status, drm, gbm, session, gpu_dev_id, is_untouched: true })
}

/// Asks the driver to say when the GPU was reset. Without that, some end the
/// whole program instead.
fn new_renderer(egl: &EGLDisplay) -> Result<(GlesRenderer, Option<unsafe extern "C" fn() -> u32>), Box<dyn std::error::Error>> {
    if egl.extensions().iter().any(|e| e == "EGL_EXT_create_context_robustness") {
        match robust_context(egl) {
            Ok(context) => {
                // SAFETY: this context is only ever current on the main thread.
                let renderer = unsafe { GlesRenderer::new(context)? };
                // SAFETY: the function has this type under each name.
                let status = unsafe {
                    let found = ["glGetGraphicsResetStatusEXT", "glGetGraphicsResetStatusKHR", "glGetGraphicsResetStatus"]
                        .map(|name| egl::get_proc_address(name));
                    let found = found.into_iter().find(|f| !f.is_null());
                    found.map(|f| std::mem::transmute::<*const std::ffi::c_void, unsafe extern "C" fn() -> u32>(f))
                };
                return Ok((renderer, status));
            }
            Err(err) => tracing::warn!("no notice of GPU resets: {err}"),
        }
    }
    // SAFETY: as above.
    Ok((unsafe { GlesRenderer::new(EGLContext::new(egl)?)? }, None))
}

fn robust_context(egl: &EGLDisplay) -> Result<EGLContext, Box<dyn std::error::Error>> {
    let attributes = GlAttributes { version: (2, 0), profile: None, debug: false, vsync: false };
    let (_, config) = egl.choose_config(attributes, PixelFormatRequirements::_8_bit())?;
    let handle = egl.get_display_handle();
    let wanted = [
        raw::CONTEXT_CLIENT_VERSION as i32, 2,
        raw::CONTEXT_OPENGL_RESET_NOTIFICATION_STRATEGY_EXT as i32, raw::LOSE_CONTEXT_ON_RESET_EXT as i32,
        raw::NONE as i32,
    ];
    // SAFETY: the display and the configuration are valid, and the backend
    // keeps the display for as long as it draws.
    unsafe {
        let context = raw::CreateContext(**handle, config, raw::NO_CONTEXT, wanted.as_ptr());
        if context == raw::NO_CONTEXT {
            return Err(format!("EGL error {:#x}", raw::GetError()).into());
        }
        Ok(EGLContext::from_raw(**handle, config, context)?)
    }
}

impl Backend {
    /// Whether the graphics card is the pretended one of a virtual machine.
    pub fn is_virtual(&mut self) -> bool {
        let name = self.renderer.with_context(|gl| unsafe {
            let name = gl.GetString(smithay::backend::renderer::gles::ffi::RENDERER);
            (!name.is_null()).then(|| std::ffi::CStr::from_ptr(name.cast()).to_string_lossy().into_owned())
        });
        name.ok().flatten().is_some_and(|name| name.to_lowercase().contains("virgl"))
    }

    /// The GPU hung or lost its memory, so nothing of ours is left there.
    pub fn was_reset(&mut self) -> bool {
        let Some(status) = self.reset_status else { return false };
        // SAFETY: called with our context current.
        self.renderer.with_context(|_| unsafe { status() } != 0).unwrap_or(true)
    }

    /// Returns the old renderer, for when nothing uses it any more.
    pub fn start_over(&mut self) -> Result<GlesRenderer, Box<dyn std::error::Error>> {
        let (renderer, status) = new_renderer(&self.egl)?;
        self.reset_status = status;
        Ok(std::mem::replace(&mut self.renderer, renderer))
    }

    /// The screens that are plugged in and can show something.
    pub fn connected(&self) -> Vec<connector::Info> {
        let resources = match self.drm.resource_handles() {
            Ok(resources) => resources,
            Err(err) => {
                tracing::error!("cannot list the screens: {err}");
                return Vec::new();
            }
        };
        let all = resources.connectors().iter().filter_map(|c| self.drm.get_connector(*c, true).ok());
        all.filter(|c| c.state() == connector::State::Connected && !c.modes().is_empty())
            // Virtual reality headsets are not for windows.
            .filter(|c| self.property(c.handle(), "non-desktop").is_none_or(|value| value == 0))
            .collect()
    }

    fn property(&self, connector: connector::Handle, name: &str) -> Option<property::RawValue> {
        let properties = self.drm.get_properties(connector).ok()?;
        let found = properties.iter().find(|(property, _)| {
            self.drm.get_property(**property).is_ok_and(|info| info.name().to_str() == Ok(name))
        });
        found.map(|(_, value)| *value)
    }

    pub fn monitor(&self, connector: connector::Handle) -> Option<Monitor> {
        let blob = self.property(connector, "EDID").filter(|blob| *blob != 0)?;
        Monitor::read(&self.drm.get_property_blob(blob).ok()?)
    }

    /// The display pipelines that can drive this screen.
    pub fn pipelines(&self, connector: &connector::Info) -> Vec<crtc::Handle> {
        let Ok(resources) = self.drm.resource_handles() else { return Vec::new() };
        let encoders = connector.encoders().iter().filter_map(|e| self.drm.get_encoder(*e).ok());
        // The one in use comes first, so that the picture can stay.
        let in_use = connector.current_encoder().and_then(|e| self.drm.get_encoder(e).ok()?.crtc());
        let mut found: Vec<_> = in_use.into_iter().collect();
        for crtc in encoders.flat_map(|e| resources.filter_crtcs(e.possible_crtcs())) {
            if !found.contains(&crtc) {
                found.push(crtc);
            }
        }
        found
    }

    /// Switches a screen on, in the best mode that works.
    /// `first` is what the user wants.
    pub fn open(&mut self, connector: &connector::Info, crtc: crtc::Handle, first: Option<Mode>) -> Result<(Surface, Mode), Box<dyn std::error::Error>> {
        if !std::mem::take(&mut self.is_untouched) {
            return self.open_with(connector, crtc, first);
        }
        self.open_with(connector, crtc, first).or_else(|err| {
            // What another program left may be in the way.
            tracing::info!("switching all screens off first: {err}");
            self.drm.reset_state()?;
            self.open_with(connector, crtc, first)
        })
    }

    fn open_with(&mut self, connector: &connector::Info, crtc: crtc::Handle, first: Option<Mode>) -> Result<(Surface, Mode), Box<dyn std::error::Error>> {
        let formats = self.renderer.egl_context().dmabuf_render_formats().clone();
        let mut last = "it has no modes".into();
        // A cable or the GPU may be too slow for what the screen can do.
        for mode in first.into_iter().chain(by_preference(connector.modes())).take(8) {
            let allocator =
                GbmAllocator::new(self.gbm.clone(), GbmBufferFlags::RENDERING | GbmBufferFlags::SCANOUT);
            let surface = match self.drm.create_surface(crtc, mode, &[connector.handle()]) {
                Ok(surface) => surface,
                Err(err) => {
                    last = err.into();
                    continue;
                }
            };
            match Surface::new(surface, allocator, &[Fourcc::Xrgb8888, Fourcc::Argb8888], formats.clone()) {
                Ok(surface) => return Ok((surface, mode)),
                Err(err) => {
                    tracing::warn!("{:?} at {} Hz does not work: {err}", mode.size(), mode.vrefresh());
                    last = err.into();
                }
            }
        }
        Err(last)
    }
}

/// The screen's own resolution as often a second as it can, then the others
/// from large to small.
pub fn by_preference(modes: &[Mode]) -> Vec<Mode> {
    let wanted = std::env::var("LARKSPUR_MODE").ok();
    let is_wanted = |m: &Mode| wanted.as_deref() == Some(&format!("{}x{}", m.size().0, m.size().1));
    if wanted.is_some() && !modes.iter().any(is_wanted) {
        tracing::warn!("this screen has no {} mode; using its own", wanted.as_deref().unwrap());
    }
    let own = modes.iter().find(|m| m.mode_type().contains(ModeTypeFlags::PREFERRED)).or(modes.first());
    let own = own.map(|m| m.size());
    let mut modes = modes.to_vec();
    modes.sort_by_key(|m| {
        let (w, h) = m.size();
        let interlaced = m.flags().contains(ModeFlags::INTERLACE);
        let size = u32::from(w) * u32::from(h);
        std::cmp::Reverse((is_wanted(m), Some(m.size()) == own && !interlaced, !interlaced, size, m.vrefresh()))
    });
    modes
}

/// Gives every screen a pipeline of its own, as far as possible. `choices`
/// holds what each can use.
pub fn share_out<T: Copy + PartialEq>(choices: &[Vec<T>], taken: &[T]) -> Vec<Option<T>> {
    fn find<T: Copy + PartialEq>(i: usize, choices: &[Vec<T>], taken: &[T], given: &mut Vec<Option<T>>, tried: &mut Vec<T>) -> bool {
        for pipeline in &choices[i] {
            if taken.contains(pipeline) || tried.contains(pipeline) {
                continue;
            }
            tried.push(*pipeline);
            // Take it, or have its owner move to another one.
            let owner = given.iter().position(|g| *g == Some(*pipeline));
            if owner.is_none_or(|owner| find(owner, choices, taken, given, tried)) {
                given[i] = Some(*pipeline);
                return true;
            }
        }
        false
    }
    let mut given = vec![None; choices.len()];
    for i in 0..choices.len() {
        find(i, choices, taken, &mut given, &mut Vec::new());
    }
    given
}

#[cfg(test)]
mod tests {
    use super::share_out;

    #[test]
    fn every_screen_gets_a_pipeline_if_there_is_a_way() {
        assert_eq!(share_out(&[vec![1, 2], vec![1]], &[]), [Some(2), Some(1)]);
        assert_eq!(share_out(&[vec![1, 2, 3], vec![1, 2], vec![1]], &[]), [Some(3), Some(2), Some(1)]);
    }

    #[test]
    fn pipelines_in_use_stay_where_they_are() {
        assert_eq!(share_out(&[vec![1, 2], vec![1]], &[1]), [Some(2), None]);
        assert_eq!(share_out::<u8>(&[vec![]], &[]), [None]);
    }
}
