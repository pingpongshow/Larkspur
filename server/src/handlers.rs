//! Wayland protocol handlers.

use std::{
    io::Write,
    os::fd::OwnedFd,
    sync::Arc,
    time::{Duration, Instant},
};

use smithay::{
    backend::{
        allocator::dmabuf::Dmabuf,
        renderer::{utils::on_commit_buffer_handler, ImportDma},
    },
    delegate_compositor, delegate_cursor_shape, delegate_data_device, delegate_dmabuf,
    delegate_fractional_scale, delegate_input_method_manager, delegate_output, delegate_pointer_gestures, delegate_seat,
    delegate_shm, delegate_tablet_manager, delegate_viewporter,
    delegate_virtual_keyboard_manager,
    delegate_xdg_activation, delegate_xdg_shell, delegate_xdg_system_bell,
    desktop::{
        find_popup_root_surface, get_popup_toplevel_coords, utils::bbox_from_surface_tree,
        PopupKeyboardGrab, PopupKind, PopupManager, PopupPointerGrab, PopupUngrabStrategy,
    },
    input::{
        pointer::{CursorImageStatus, Focus, GrabStartData},
        Seat, SeatHandler, SeatState,
    },
    reexports::{
        wayland_protocols::xdg::shell::server::xdg_toplevel::ResizeEdge,
        wayland_server::{
            protocol::{wl_buffer::WlBuffer, wl_data_device_manager::DndAction, wl_output::WlOutput, wl_seat::WlSeat, wl_surface::WlSurface},
            Client, Resource,
        },
    },
    utils::{Logical, Point, Rectangle, Serial, SERIAL_COUNTER},
    wayland::{
        buffer::BufferHandler,
        compositor::{
            get_parent, is_sync_subsurface, with_states, CompositorClientState, CompositorHandler,
            CompositorState,
        },
        dmabuf::{DmabufGlobal, DmabufHandler, DmabufState, ImportNotifier},
        fractional_scale::{with_fractional_scale, FractionalScaleHandler},
        input_method::{self, InputMethodHandler, InputMethodSeat},
        output::OutputHandler,
        selection::{
            data_device::{
                set_data_device_focus, DataDeviceHandler, DataDeviceState,
            },
            SelectionHandler, SelectionTarget,
        },
        shell::xdg::{
            ShellClient,
            PopupSurface, PositionerState, ToplevelSurface, XdgShellHandler, XdgShellState,
            XdgToplevelSurfaceData,
        },
        shm::{ShmHandler, ShmState},
        tablet_manager::TabletSeatHandler,
        xdg_activation::{XdgActivationHandler, XdgActivationState, XdgActivationToken, XdgActivationTokenData},
        xdg_system_bell::XdgSystemBellHandler,
    },
};

use crate::{
    grabs::{Action, WindowGrab},
    keys::KeyFocus,
    rules::{app, parent_changed},
    state::{ClientState, Larkspur, Role},
    window::Window,
    windows::Mode,
};

/// Marks a token from the app in use, or from the shell.
struct Trusted;

/// How long an app may take to open the window it was started for.
const TOKEN_LIFE: Duration = Duration::from_secs(30);

impl CompositorHandler for Larkspur {
    fn compositor_state(&mut self) -> &mut CompositorState {
        &mut self.compositor_state
    }

    fn client_compositor_state<'a>(&self, client: &'a Client) -> &'a CompositorClientState {
        &client.get_data::<ClientState>().unwrap().compositor_state
    }

    fn commit(&mut self, surface: &WlSurface) {
        self.before_commit(surface);
        on_commit_buffer_handler::<Self>(surface);
        if !is_sync_subsurface(surface) {
            self.layer_committed(surface);
            self.drag_committed(surface);
            let mut root = surface.clone();
            while let Some(parent) = get_parent(&root) {
                root = parent;
            }
            if let Some(window) = self.window_for(&root) {
                window.on_commit();
                self.window_committed(&window);
            }
        }

        // The first commit of a window or popup asks us for its configuration.
        if let Some(window) = self.window_for(surface) {
            let configured = with_states(surface, |states| {
                let data = states.data_map.get::<XdgToplevelSurfaceData>().unwrap();
                data.lock().unwrap().initial_configure_sent
            });
            if !configured {
                window.surface().send_configure();
            }
        }
        self.popups.commit(surface);
        if let Some(PopupKind::Xdg(popup)) = self.popups.find_popup(surface) {
            if !popup.is_initial_configure_sent() {
                let _ = popup.send_configure();
            }
        }
        if let Some(PopupKind::InputMethod(popup)) = self.popups.find_popup(surface) {
            self.place_input_method_popup(&popup);
        }
        self.needs_redraw = true;
    }
}

impl XdgShellHandler for Larkspur {
    fn xdg_shell_state(&mut self) -> &mut XdgShellState {
        &mut self.xdg_shell_state
    }

    fn client_pong(&mut self, client: ShellClient) {
        self.app_answered(&client);
    }

    fn new_toplevel(&mut self, surface: ToplevelSurface) {
        let window = Window::new(surface);
        let step = 32 * (self.windows_opened % 8);
        self.windows_opened += 1;
        let at = self.area(self.active_screen()).loc;
        // It comes to the front with its first commit, when its rules are known.
        self.space.map_element(window, at + Point::from((160 + step, 110 + step)), false);
    }

    fn parent_changed(&mut self, surface: ToplevelSurface) {
        parent_changed(&surface);
        // If it has the keyboard already, the app it is for is the one in front.
        let window = self.window_for(surface.wl_surface()).filter(|w| self.active_window().as_ref() == Some(w));
        if window.as_ref().is_some_and(|w| app(w) != self.front_app) {
            self.focus_window(window);
        }
    }

    fn toplevel_destroyed(&mut self, surface: ToplevelSurface) {
        if let Some(window) = self.window_for(surface.wl_surface()) {
            self.disappear(&window);
            self.window_closed(&window);
        }
    }

    fn new_popup(&mut self, surface: PopupSurface, _: PositionerState) {
        self.menu_appears();
        self.keep_popup_on_screen(&surface);
        let _ = self.popups.track_popup(PopupKind::Xdg(surface));
    }

    fn popup_destroyed(&mut self, popup: PopupSurface) {
        let surface = popup.wl_surface().clone();
        let parent = popup.get_parent_surface();
        let root = find_popup_root_surface(&PopupKind::Xdg(popup.clone())).ok();
        self.menu_disappears(&PopupKind::Xdg(popup));
        // What was chosen in a menu may be to copy something, which only an app
        // with the keyboard can. So its window has it again at once.
        let keyboard = self.seat.get_keyboard().unwrap();
        if keyboard.current_focus().is_some_and(|f| f.0 == surface) && root.is_some_and(|r| self.window_for(&r).is_some()) {
            self.popups.cleanup();
            keyboard.set_focus(self, parent.map(KeyFocus), SERIAL_COUNTER.next_serial());
        }
        self.needs_redraw = true;
    }

    fn reposition_request(&mut self, surface: PopupSurface, positioner: PositionerState, token: u32) {
        surface.with_pending_state(|state| {
            state.geometry = positioner.get_geometry();
            state.positioner = positioner;
        });
        self.keep_popup_on_screen(&surface);
        surface.send_repositioned(token);
    }

    fn move_request(&mut self, surface: ToplevelSurface, seat: WlSeat, serial: Serial) {
        self.start_grab(&surface, seat, serial, Action::Move);
    }

    fn resize_request(&mut self, surface: ToplevelSurface, seat: WlSeat, serial: Serial, edges: ResizeEdge) {
        self.start_grab(&surface, seat, serial, Action::Resize(edges));
    }

    fn maximize_request(&mut self, surface: ToplevelSurface) {
        self.change_mode(&surface, |_| Mode::Zoomed);
    }

    fn unmaximize_request(&mut self, surface: ToplevelSurface) {
        self.change_mode(&surface, |mode| if mode == Mode::Zoomed { Mode::Normal } else { mode });
    }

    fn fullscreen_request(&mut self, surface: ToplevelSurface, output: Option<WlOutput>) {
        let Some(window) = self.window_for(surface.wl_surface()) else { return };
        let wanted = output.and_then(|o| self.screens.iter().position(|s| s.output.owns(&o)));
        let screen = wanted.unwrap_or_else(|| self.screen_of(&window));
        self.set_mode_on(&window, Mode::Fullscreen, screen);
    }

    fn unfullscreen_request(&mut self, surface: ToplevelSurface) {
        if let Some(window) = self.window_for(surface.wl_surface()) {
            self.leave_fullscreen(&window);
        }
    }

    fn minimize_request(&mut self, surface: ToplevelSurface) {
        if let Some(window) = self.window_for(surface.wl_surface()) {
            self.minimize(&window);
        }
    }

    /// A menu wants all input until it closes; a click elsewhere closes it.
    fn grab(&mut self, popup: PopupSurface, seat: WlSeat, serial: Serial) {
        let Some(seat) = Seat::<Self>::from_resource(&seat) else { return };
        let popup = PopupKind::Xdg(popup);
        let Ok(root) = find_popup_root_surface(&popup) else { return };
        if !self.may_have_menus(&root) || self.keeps_keyboard_from(Some(&root)) {
            return;
        }
        // Going from one menu of the menu bar to the next, the first has just
        // closed. The app in between should not notice.
        self.popups.cleanup();
        if let Some(old) = self.menu.take_if(|menu| menu.has_ended()) {
            self.release_menu(&old);
        }
        let Ok(mut grab) = self.popups.grab_popup(KeyFocus(root), popup, &seat, serial) else { return };
        let previous = grab.previous_serial().unwrap_or(serial);
        let keyboard = seat.get_keyboard().unwrap();
        let pointer = seat.get_pointer().unwrap();
        // An input method holds the keyboard whenever a text field is in use.
        let composing = seat.input_method().keyboard_grabbed();
        let keyboard_taken = !composing
            && keyboard.is_grabbed()
            && !(keyboard.has_grab(serial) || keyboard.has_grab(previous));
        let pointer_taken =
            pointer.is_grabbed() && !(pointer.has_grab(serial) || pointer.has_grab(previous));
        if keyboard_taken || pointer_taken {
            grab.ungrab(PopupUngrabStrategy::All);
            return;
        }
        keyboard.set_focus(self, grab.current_grab(), serial);
        if !composing {
            keyboard.set_grab(self, PopupKeyboardGrab::new(&grab), serial);
        }
        pointer.set_grab(self, PopupPointerGrab::new(&grab), serial, Focus::Keep);
        self.menu = Some(grab);
    }
}

impl Larkspur {
    fn start_grab(&mut self, surface: &ToplevelSurface, seat: WlSeat, serial: Serial, action: Action) {
        let Some(seat) = Seat::<Self>::from_resource(&seat) else { return };
        // A finger is the mouse from now on, when it is a finger that drags.
        let pressed = active_press(&seat, surface.wl_surface(), serial);
        let Some(start) = pressed.or_else(|| self.touch_as_mouse(surface.wl_surface(), serial)) else { return };
        let Some(window) = self.window_for(surface.wl_surface()) else { return };
        // A sheet can only be moved together with its window.
        let window = if let Action::Move = action { self.base_of(&window) } else { window };
        let Some(grab) = WindowGrab::new(self, window, start, action) else { return };
        seat.get_pointer().unwrap().set_grab(self, grab, serial, Focus::Clear);
    }

    fn change_mode(&mut self, surface: &ToplevelSurface, next: impl Fn(Mode) -> Mode) {
        if let Some(window) = self.window_for(surface.wl_surface()) {
            let mode = crate::windows::state(&window).mode;
            self.set_mode(&window, next(mode));
        }
    }

    /// Puts the list of candidates just below the text being typed, or above
    /// it when there is no room.
    fn place_input_method_popup(&self, popup: &input_method::PopupSurface) {
        let Some(parent) = popup.get_parent() else { return };
        let Some(window) = self.window_for(&parent.surface) else { return };
        let Some(frame) = self.space.element_geometry(&window) else { return };
        let screen = self.area(self.screen_of(&window));
        let size = bbox_from_surface_tree(popup.wl_surface(), (0, 0)).size;
        let caret = popup.text_input_rectangle();
        let gap = 4;
        let content = frame.loc + Point::from((0, window.bar()));
        let mut at = content + caret.loc + Point::from((0, caret.size.h + gap));
        if at.y + size.h > screen.loc.y + screen.size.h {
            at.y = content.y + caret.loc.y - gap - size.h;
        }
        at.x = at.x.min(screen.loc.x + screen.size.w - size.w).max(screen.loc.x);
        at.y = at.y.max(screen.loc.y);
        popup.set_location(at - content);
    }

    pub fn keep_popup_on_screen(&self, popup: &PopupSurface) {
        let kind = PopupKind::Xdg(popup.clone());
        let Ok(root) = find_popup_root_surface(&kind) else { return };
        let window = self.window_for(&root);
        let place = match &window {
            Some(window) => self.space.element_geometry(window).map(|frame| frame.loc + Point::from((0, window.bar()))),
            None => self.layer_place(&root),
        };
        let Some(place) = place else { return };
        // The screen with the place it opens from, as a window can span two.
        let parent = place + get_popup_toplevel_coords(&kind);
        let anchor = popup.with_pending_state(|state| state.positioner.anchor_rect);
        let middle = parent + anchor.loc + anchor.size.downscale(2).to_point();
        let screen = self.screen_at(middle.to_f64());
        // A menu as tall as the screen keeps clear of its edges, but those of
        // the menu bar hang from it.
        let gap = if window.is_some() { 4 } else { 0 };
        let inside = |mut area: Rectangle<i32, Logical>| {
            area.loc.y += gap;
            area.size.h -= gap + 4;
            area.loc -= parent;
            area
        };
        let (free, all) = (inside(self.usable_area(screen)), inside(self.menu_area(screen)));
        popup.with_pending_state(|state| {
            // Beside the Dock, if there is room for all of it.
            let beside = state.positioner.get_unconstrained_geometry(free);
            let fits = window.is_some() && state.positioner.rect_size == beside.size && free.contains_rect(beside);
            state.geometry = if fits { beside } else { state.positioner.get_unconstrained_geometry(all) };
        });
    }
}

/// An app may only start a drag in response to a real, current mouse press
/// inside one of its own surfaces.
fn active_press(seat: &Seat<Larkspur>, surface: &WlSurface, serial: Serial) -> Option<GrabStartData<Larkspur>> {
    let pointer = seat.get_pointer()?;
    if !pointer.has_grab(serial) {
        return None;
    }
    let start = pointer.grab_start_data()?;
    let (focus, _) = start.focus.as_ref()?;
    focus.id().same_client_as(&surface.id()).then_some(start)
}

impl SeatHandler for Larkspur {
    type KeyboardFocus = KeyFocus;
    type PointerFocus = WlSurface;
    type TouchFocus = WlSurface;

    fn seat_state(&mut self) -> &mut SeatState<Self> {
        &mut self.seat_state
    }

    fn cursor_image(&mut self, _: &Seat<Self>, image: CursorImageStatus) {
        if matches!(image, CursorImageStatus::Named(icon) if crate::cursor::turns(icon)) {
            self.turn_pointer();
        }
        self.cursor_status = image;
        self.needs_redraw = true;
    }

    fn focus_changed(&mut self, seat: &Seat<Self>, focused: Option<&KeyFocus>) {
        let client = focused.and_then(|s| self.display_handle.get_client(s.0.id()).ok());
        set_data_device_focus(&self.display_handle, seat, client);
    }
}

impl DmabufHandler for Larkspur {
    fn dmabuf_state(&mut self) -> &mut DmabufState {
        &mut self.dmabuf_state
    }

    fn dmabuf_imported(&mut self, _: &DmabufGlobal, dmabuf: Dmabuf, notifier: ImportNotifier) {
        if self.backend.renderer.import_dmabuf(&dmabuf, None).is_ok() {
            let _ = notifier.successful::<Self>();
        } else {
            notifier.failed();
        }
    }
}

impl ShmHandler for Larkspur {
    fn shm_state(&self) -> &ShmState {
        &self.shm_state
    }
}

impl DataDeviceHandler for Larkspur {
    fn data_device_state(&self) -> &DataDeviceState {
        &self.data_device_state
    }

    /// Option copies and Command moves where either is possible.
    fn action_choice(&mut self, available: DndAction, preferred: DndAction) -> DndAction {
        let keys = self.seat.get_keyboard().map(|keyboard| keyboard.modifier_state()).unwrap_or_default();
        let wanted = match () {
            _ if preferred.is_empty() => preferred,
            _ if keys.alt => DndAction::Copy,
            _ if keys.logo => DndAction::Move,
            _ => preferred,
        };
        [wanted, preferred, DndAction::Copy, DndAction::Move, DndAction::Ask]
            .into_iter()
            .find(|action| !action.is_empty() && available.contains(*action))
            .unwrap_or(DndAction::None)
    }
}

impl SelectionHandler for Larkspur {
    /// What the window server itself has on the clipboard.
    type SelectionUserData = Arc<Vec<u8>>;

    fn send_selection(&mut self, _: SelectionTarget, _: String, to: OwnedFd, _: Seat<Self>, content: &Arc<Vec<u8>>) {
        let content = content.clone();
        // The reader may be slow, or never read at all.
        std::thread::spawn(move || {
            let _ = rustix::fs::fcntl_getfl(&to).and_then(|flags| rustix::fs::fcntl_setfl(&to, flags - rustix::fs::OFlags::NONBLOCK));
            let _ = std::fs::File::from(to).write_all(&content);
        });
    }
}

impl BufferHandler for Larkspur {
    fn buffer_destroyed(&mut self, _: &WlBuffer) {}
}

impl InputMethodHandler for Larkspur {
    fn new_popup(&mut self, popup: input_method::PopupSurface) {
        self.place_input_method_popup(&popup);
        if let Err(err) = self.popups.track_popup(PopupKind::from(popup)) {
            tracing::warn!("cannot show the input method window: {err}");
        }
    }

    fn popup_repositioned(&mut self, popup: input_method::PopupSurface) {
        self.place_input_method_popup(&popup);
        self.needs_redraw = true;
    }

    fn dismiss_popup(&mut self, popup: input_method::PopupSurface) {
        if let Some(parent) = popup.get_parent().map(|parent| parent.surface.clone()) {
            let _ = PopupManager::dismiss_popup(&parent, &PopupKind::from(popup));
        }
        self.needs_redraw = true;
    }

    fn parent_geometry(&self, parent: &WlSurface) -> Rectangle<i32, Logical> {
        self.window_for(parent).map(|w| w.content()).unwrap_or_default()
    }
}

impl FractionalScaleHandler for Larkspur {
    fn new_fractional_scale(&mut self, surface: WlSurface) {
        let mut root = surface.clone();
        while let Some(parent) = get_parent(&root) {
            root = parent;
        }
        // New windows open on the screen in use; menus know theirs already.
        let popup_root = self.popups.find_popup(&root).and_then(|popup| find_popup_root_surface(&popup).ok());
        let owner = popup_root.as_ref().unwrap_or(&root);
        let screen = self.window_for(owner).map(|w| self.screen_of(&w)).or_else(|| self.layer_screen(owner));
        let screen = screen.unwrap_or_else(|| self.active_screen());
        let scale = self.screens[screen].scale();
        with_states(&surface, |states| {
            with_fractional_scale(states, |s| s.set_preferred_scale(scale));
        });
    }
}

impl XdgActivationHandler for Larkspur {
    fn activation_state(&mut self) -> &mut XdgActivationState {
        &mut self.activation_state
    }

    /// Only the app in use may hand over to another window.
    /// Others can only ask for attention.
    fn token_created(&mut self, _: XdgActivationToken, data: XdgActivationTokenData) -> bool {
        self.activation_state.retain_tokens(|_, data| data.timestamp.elapsed() < TOKEN_LIFE);
        let Some(client) = data.client_id.clone().and_then(|id| self.display_handle.backend_handle().get_client_data(id).ok()) else {
            return false;
        };
        let is_shell = client.downcast_ref::<ClientState>().is_some_and(|c| matches!(c.role, Role::Shell | Role::Capture));
        let owner = self.active_window().map(|w| w.surface().wl_surface().clone()).or_else(|| self.desktop_in_use()).and_then(|s| s.client());
        if is_shell || owner.map(|c| c.id()) == data.client_id {
            data.user_data.insert_if_missing_threadsafe(|| Trusted);
        }
        true
    }

    fn request_activation(&mut self, token: XdgActivationToken, data: XdgActivationTokenData, surface: WlSurface) {
        self.activation_state.remove_token(&token);
        let Some(window) = self.window_for(&surface).filter(|_| data.timestamp.elapsed() < TOKEN_LIFE) else { return };
        if data.user_data.get::<Trusted>().is_none() {
            if let Some(key) = app(&window) {
                self.ask_for_attention(&key);
            }
        } else if self.is_minimized(&window) {
            self.restore(&window);
        } else if window.surface().is_initial_configure_sent() {
            self.focus_window(Some(window));
        }
    }
}

impl TabletSeatHandler for Larkspur {}
impl OutputHandler for Larkspur {}

delegate_compositor!(Larkspur);
delegate_shm!(Larkspur);
delegate_dmabuf!(Larkspur);
delegate_seat!(Larkspur);
delegate_data_device!(Larkspur);
delegate_output!(Larkspur);
delegate_xdg_shell!(Larkspur);
delegate_xdg_activation!(Larkspur);

/// Lets a dialog of one program belong to a window of another.
impl smithay::wayland::xdg_foreign::XdgForeignHandler for Larkspur {
    fn xdg_foreign_state(&mut self) -> &mut smithay::wayland::xdg_foreign::XdgForeignState {
        &mut self.foreign_state
    }
}
smithay::delegate_xdg_foreign!(Larkspur);
delegate_viewporter!(Larkspur);
delegate_fractional_scale!(Larkspur);
smithay::delegate_alpha_modifier!(Larkspur);
impl XdgSystemBellHandler for Larkspur {
    fn ring(&mut self, _: Option<WlSurface>) {
        // Some terminals ring for every key.
        if self.last_bell.is_none_or(|at| at.elapsed() > Duration::from_millis(100)) {
            self.last_bell = Some(Instant::now());
            self.shell.bell();
        }
    }
}
delegate_xdg_system_bell!(Larkspur);
delegate_cursor_shape!(Larkspur);
delegate_tablet_manager!(Larkspur);
delegate_pointer_gestures!(Larkspur);
delegate_input_method_manager!(Larkspur);
delegate_virtual_keyboard_manager!(Larkspur);
