use std::{ffi::OsString, path::PathBuf, sync::Arc, time::Instant};

use calloop::{generic::Generic, EventLoop, Interest, LoopHandle, LoopSignal, Mode, PostAction, RegistrationToken};
use smithay::{
    delegate_security_context,
    backend::{input::Keycode, renderer::ImportDma},
    desktop::{PopupGrab, PopupManager, Space},
    input::{
        pointer::{CursorIcon, CursorImageStatus},
        Seat, SeatState,
    },
    reexports::wayland_server::{
        backend::{ClientData, ClientId, DisconnectReason},
        Client, Display, DisplayHandle,
    },
    utils::{Logical, Point},
    wayland::{
        compositor::{CompositorClientState, CompositorState},
        cursor_shape::CursorShapeManagerState,
        dmabuf::{DmabufFeedbackBuilder, DmabufState},
        fractional_scale::FractionalScaleManagerState,
        input_method::InputMethodManagerState,
        output::OutputManagerState,
        pointer_gestures::PointerGesturesState,
        selection::{data_device::DataDeviceState, wlr_data_control::DataControlState},
        shell::{wlr_layer::WlrLayerShellState, xdg::{decoration::XdgDecorationState, XdgShellState}},
        xdg_activation::XdgActivationState,
        xdg_foreign::XdgForeignState,
        tablet_manager::TabletManagerState,
        text_input::TextInputManagerState,
        viewporter::ViewporterState,
        security_context::{SecurityContext, SecurityContextHandler, SecurityContextListenerSource, SecurityContextState},
        virtual_keyboard::VirtualKeyboardManagerState,
        shm::ShmState,
        socket::ListeningSocketSource,
    },
};

use smithay::reexports::wayland_protocols::xdg::shell::server::xdg_toplevel::WmCapabilities;

use crate::{
    devices::Devices,
    capture, desktop,
    displays::Displays,
    protocols::displays::larkspur_displays_v1::LarkspurDisplaysV1,
    settings::Look,
    alive::Questions,
    apps::App,
    lock::{is_lock, Lock},
    layers::is_shell,
    shell::Shell,
    rules::AppKey,
    keys::HeldChord,
    protocols::{
        app::larkspur_app_manager_v1::LarkspurAppManagerV1,
        appmenu::org_kde_kwin_appmenu_manager::OrgKdeKwinAppmenuManager,
        gtk::gtk_shell1::GtkShell1,
        shell::larkspur_shell_v1::{LarkspurShellV1, MediaKey},
        material::larkspur_material_manager_v1::LarkspurMaterialManagerV1,
        window::{larkspur_window_manager_v1::LarkspurWindowManagerV1, larkspur_window_v1::Buttons},
    },
    backend::Backend,
    debug::Stats,
    remote::{self, Capture},
    render::{self, Scene},
    screen_reader::ScreenReader,
    screens::Screens,
    spring::{Spring, SpringRect},
    window::Window,
    x11,
};

pub struct Larkspur {
    // Field order matters: screens must go before the device that owns them.
    pub screens: Screens,
    pub backend: Backend,
    pub scene: Scene,
    /// The GPU does not work at the moment.
    pub graphics_lost: bool,
    /// Until the first picture is complete, or this moment. What was on the
    /// screens before us stays until then, instead of a black one.
    pub opening: Option<Instant>,
    /// A display has had a picture of ours.
    pub has_shown: bool,
    /// Something changed that any screen may show.
    pub needs_redraw: bool,
    /// The last frame was part of an animation.
    pub animating: bool,
    pub last_tick: Instant,
    /// Less than 1 to look at animations closely, in tests.
    pub tempo: f64,
    /// The screen to take a picture of, and the file for it.
    pub screenshot: Option<(u32, PathBuf)>,
    /// Pictures of the screen that the remote desktop waits for.
    pub captures: Vec<Capture>,
    /// The program that takes pictures of the screen.
    pub capture: capture::Tool,
    pub last_capture: Option<Instant>,
    pub stats: Stats,

    pub start_time: Instant,
    pub socket_name: OsString,
    pub display_handle: DisplayHandle,
    pub loop_handle: LoopHandle<'static, Larkspur>,
    pub loop_signal: LoopSignal,

    /// Open windows at their final positions, back to front.
    pub space: Space<Window>,
    /// Minimised windows, oldest first.
    pub shelf: Vec<Window>,
    /// Windows kept off the screen for now, and where they belong: the palettes
    /// of inactive apps, sheets that wait or whose window is minimised, and all
    /// on other desktops. Back to front, as in `space`.
    pub hidden: Vec<(Window, Point<i32, Logical>)>,
    /// The window whose commands the menu bar shows.
    pub main_window: Option<Window>,
    /// The window with the keyboard, also while a menu of the shell has it.
    pub key_window: Option<Window>,
    /// The app in use. It can go on without a window.
    pub front_app: Option<AppKey>,
    /// Apps that the user has hidden.
    pub hidden_apps: Vec<AppKey>,
    pub shell: Shell,
    pub touch: crate::touch::Touch,
    pub lock: Lock,
    pub switcher: crate::switcher::Switcher,
    pub shortcuts: crate::shortcuts::Shortcuts,
    /// The shell records a shortcut, so every key goes to it.
    pub capturing_keys: Option<ClientId>,
    /// The key for sound, light or music that is held, and what it is for.
    pub media_key: Option<(Keycode, MediaKey)>,
    /// The left button is down, but counts as the right one.
    pub right_click: bool,
    /// The last press in a title bar, to notice double-clicks.
    pub title_click: Option<(Window, u32, Point<f64, Logical>)>,
    /// The button of a drawn title bar that the mouse went down on.
    pub held_button: Option<(Window, Buttons)>,
    /// Where X11 apps connect, and what waits for the first one.
    pub x11: Option<x11::Display>,
    pub x11_waiting: Vec<RegistrationToken>,
    pub activation_state: XdgActivationState,
    pub foreign_state: XdgForeignState,
    /// What apps were last asked, to see whether they still answer.
    pub questions: Questions,
    pub pointer_turns: bool,
    pub last_bell: Option<Instant>,
    pub wallpapers: crate::wallpaper::Wallpapers,
    pub panel: SpringRect,
    pub panel_opacity: Spring,
    pub shelf_frames_scheduled: bool,
    /// What has closed and still fades away, the oldest first.
    pub ghosts: Vec<crate::motion::Ghost>,
    /// A window that the mouse moves.
    pub carried: Option<crate::desks::Carried>,
    pub overview: crate::overview::Overview,
    /// What three or more fingers are doing on a trackpad.
    pub gesture: Option<crate::gestures::Gesture>,
    /// What is being dragged from one app to another.
    pub dragging: Option<crate::drag::Dragging>,
    /// A minimised window the mouse button went down on.
    pub pressed_thumbnail: Option<Window>,
    /// Windows moved, so what is under the pointer may have changed.
    pub pointer_stale: bool,
    /// Shown instead of the app's cursor during a drag, or beside a window.
    pub grab_cursor: Option<CursorIcon>,
    pub edge_cursor: Option<CursorIcon>,
    pub popups: PopupManager,
    /// The open menu that holds the pointer and keyboard.
    pub menu: Option<PopupGrab<Larkspur>>,
    /// Running native apps.
    pub apps: Vec<App>,
    /// Light or dark, and what goes with it.
    pub look: Look,
    pub devices: Devices,
    pub displays: Displays,
    pub night_light: crate::night_light::NightLight,
    pub held_chord: Option<HeldChord>,
    pub screen_reader: ScreenReader,
    pub windows_opened: i32,
    pub cursor_status: CursorImageStatus,

    pub compositor_state: CompositorState,
    pub xdg_shell_state: XdgShellState,
    pub shm_state: ShmState,
    pub dmabuf_state: DmabufState,
    pub _output_manager_state: OutputManagerState,
    pub seat_state: SeatState<Larkspur>,
    pub data_device_state: DataDeviceState,
    pub data_control_state: DataControlState,
    pub seat: Seat<Self>,
}

impl Larkspur {
    pub fn new(
        event_loop: &mut EventLoop<'static, Larkspur>,
        display: Display<Self>,
        mut backend: Backend,
    ) -> Result<Self, Box<dyn std::error::Error>> {
        let dh = display.handle();
        let mut seat_state = SeatState::new();
        let mut seat = seat_state.new_wl_seat(&dh, "seat0");
        seat.add_keyboard(Default::default(), 400, 30)?;
        seat.add_pointer();
        seat.add_touch();

        let mut dmabuf_state = DmabufState::new();
        let feedback =
            DmabufFeedbackBuilder::new(backend.gpu_dev_id, backend.renderer.dmabuf_formats())
                .build()?;
        // These only announce themselves; nothing needs to be kept.
        ViewporterState::new::<Self>(&dh);
        FractionalScaleManagerState::new::<Self>(&dh);
        smithay::wayland::alpha_modifier::AlphaModifierState::new::<Self>(&dh);
        TabletManagerState::new::<Self>(&dh);
        CursorShapeManagerState::new::<Self>(&dh);
        smithay::wayland::xdg_system_bell::XdgSystemBellState::new::<Self>(&dh);
        XdgDecorationState::new::<Self>(&dh);
        PointerGesturesState::new::<Self>(&dh);
        TextInputManagerState::new::<Self>(&dh);
        dh.create_global::<Self, LarkspurAppManagerV1, _>(5, ());
        dh.create_global::<Self, LarkspurDisplaysV1, _>(2, ());
        dh.create_global::<Self, LarkspurMaterialManagerV1, _>(1, ());
        dh.create_global::<Self, LarkspurWindowManagerV1, _>(4, ());
        dh.create_global::<Self, LarkspurShellV1, _>(4, ());
        dh.create_global::<Self, GtkShell1, _>(4, ());
        let layers = WlrLayerShellState::new_with_filter::<Self, _>(&dh, |client| is_shell(client) || is_lock(client) || capture::is_capture(client) || desktop::is_desktop_app(client));
        let has_shell = std::env::var("LARKSPUR_SHELL").is_ok_and(|command| !command.is_empty());
        if has_shell {
            dh.create_global::<Self, OrgKdeKwinAppmenuManager, _>(2, ());
        }
        // Both could read or fake typing, so only our own input method gets them.
        // Whoever came in that way can't open another one.
        SecurityContextState::new::<Self, _>(&dh, |client| is_free(client) && client.get_data::<ClientState>().is_some_and(|c| c.role.is_app()));
        InputMethodManagerState::new::<Self, _>(&dh, is_input_method);
        VirtualKeyboardManagerState::new::<Self, _>(&dh, is_input_method);

        let data_control_state = remote::announce(&dh);

        dmabuf_state.create_global_with_default_feedback::<Self>(&dh, &feedback);

        Ok(Self {
            scene: Scene::new(&mut backend.renderer)?,
            graphics_lost: false,
            has_shown: false,
            opening: Some(Instant::now() + render::OPENING),
            screens: Screens::default(),
            backend,
            needs_redraw: true,
            animating: false,
            shelf: Vec::new(),
            hidden: Vec::new(),
            main_window: None,
            key_window: None,
            front_app: None,
            hidden_apps: Vec::new(),
            shell: Shell::new(layers, has_shell),
            touch: Default::default(),
            lock: Lock::new(&dh, &event_loop.handle()),
            switcher: Default::default(),
            shortcuts: crate::shortcuts::Shortcuts::load(),
            capturing_keys: None,
            media_key: None,
            right_click: false,
            title_click: None,
            held_button: None,
            // The login screen runs no apps.
            x11: std::env::var_os("LARKSPUR_LOGIN").is_none_or(|on| on.is_empty())
                .then(|| x11::Display::open().inspect_err(|err| tracing::warn!("X11 apps cannot run: {err}")).ok()).flatten(),
            x11_waiting: Vec::new(),
            activation_state: XdgActivationState::new::<Self>(&dh),
            foreign_state: XdgForeignState::new::<Self>(&dh),
            questions: Questions::new(),
            pointer_turns: false,
            last_bell: None,
            wallpapers: Default::default(),
            panel: SpringRect::at(Default::default()),
            panel_opacity: Spring::at(0.0),
            shelf_frames_scheduled: false,
            ghosts: Vec::new(),
            dragging: None,
            carried: None,
            overview: Default::default(),
            gesture: None,
            pressed_thumbnail: None,
            pointer_stale: false,
            grab_cursor: None,
            edge_cursor: None,
            last_tick: Instant::now(),
            tempo: 1.0,
            screenshot: None,
            captures: Vec::new(),
            capture: capture::Tool::new(&dh),
            last_capture: None,
            stats: Stats::default(),
            start_time: Instant::now(),
            compositor_state: CompositorState::new::<Self>(&dh),
            xdg_shell_state: XdgShellState::new_with_capabilities::<Self>(
                &dh,
                [WmCapabilities::Fullscreen, WmCapabilities::Maximize, WmCapabilities::Minimize],
            ),
            shm_state: ShmState::new::<Self>(&dh, vec![]),
            dmabuf_state,
            _output_manager_state: OutputManagerState::new_with_xdg_output::<Self>(&dh),
            data_device_state: DataDeviceState::new::<Self>(&dh),
            data_control_state,
            seat_state,
            seat,
            space: Space::default(),
            popups: PopupManager::default(),
            menu: None,
            apps: Vec::new(),
            look: Look::default(),
            devices: Devices::default(),
            displays: Displays::default(),
            night_light: Default::default(),
            held_chord: None,
            screen_reader: ScreenReader::start(),
            windows_opened: 0,
            cursor_status: CursorImageStatus::default_named(),
            loop_handle: event_loop.handle(),
            loop_signal: event_loop.get_signal(),
            socket_name: listen(display, event_loop)?,
            display_handle: dh,
        })
    }
}

fn listen(
    display: Display<Larkspur>,
    event_loop: &mut EventLoop<'static, Larkspur>,
) -> Result<OsString, Box<dyn std::error::Error>> {
    let socket = ListeningSocketSource::new_auto()?;
    let name = socket.socket_name().to_os_string();
    event_loop.handle().insert_source(socket, |stream, _, state| {
        if let Err(err) = state
            .display_handle
            .insert_client(stream, Arc::new(ClientState::default()))
        {
            tracing::warn!("rejected client: {err}");
        }
    })?;
    event_loop.handle().insert_source(
        Generic::new(display, Interest::READ, Mode::Level),
        |_, display, state| {
            // SAFETY: the display is never dropped while the loop runs.
            unsafe { display.get_mut().dispatch_clients(state)? };
            Ok(PostAction::Continue)
        },
    )?;
    Ok(name)
}

#[derive(Default)]
pub struct ClientState {
    pub compositor_state: CompositorClientState,
    pub role: Role,
    /// The name of an app that runs in a container, as the container gives it.
    /// Such an app gets only what it needs for its windows.
    pub container: Option<String>,
}

/// What a program may do beyond what every app can.
#[derive(Clone, Copy, Default, PartialEq)]
pub enum Role {
    #[default]
    App,
    InputMethod,
    RemoteDesktop,
    /// Stands for every X11 app.
    X11,
    /// Draws the menu bar and the Dock.
    Shell,
    /// Asks for the password.
    Lock,
    /// Takes pictures of the screen.
    Capture,
    /// Files, which also shows those on the desktop.
    Desktop,
}

impl Role {
    /// An app in the Dock like any other.
    pub fn is_app(self) -> bool {
        matches!(self, Role::App | Role::Desktop)
    }
}

impl std::fmt::Display for Role {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Role::App => "app",
            Role::InputMethod => "input method",
            Role::RemoteDesktop => "remote desktop",
            Role::X11 => "X11 support",
            Role::Shell => "shell",
            Role::Lock => "lock screen",
            Role::Capture => "screenshot program",
            Role::Desktop => "desktop",
        })
    }
}

/// An app that is in no container, or one of our own parts.
pub fn is_free(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.container.is_none())
}

/// Flatpak makes a way in of its own for each app, so that we know them apart.
impl SecurityContextHandler for Larkspur {
    fn context_created(&mut self, source: SecurityContextListenerSource, context: SecurityContext) {
        let name = context.app_id.filter(|id| !id.is_empty()).unwrap_or_else(|| "unknown".into());
        let added = self.loop_handle.insert_source(source, move |stream, _, state| {
            let data = ClientState { container: Some(name.clone()), ..Default::default() };
            if let Err(err) = state.display_handle.insert_client(stream, Arc::new(data)) {
                tracing::warn!("rejected client: {err}");
            }
        });
        if let Err(err) = added {
            tracing::warn!("no way in for an app in a container: {err}");
        }
    }
}
delegate_security_context!(Larkspur);

fn is_input_method(client: &Client) -> bool {
    client.get_data::<ClientState>().is_some_and(|c| c.role == Role::InputMethod)
}

impl ClientData for ClientState {
    fn initialized(&self, _: ClientId) {}
    fn disconnected(&self, _: ClientId, _: DisconnectReason) {}
}
