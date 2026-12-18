use smithay::{
    desktop::PopupUngrabStrategy,
    backend::{
        input::{
            AbsolutePositionEvent, Axis, AxisSource, ButtonState, Event, GestureBeginEvent, GestureEndEvent,
            GesturePinchUpdateEvent as _, GestureSwipeUpdateEvent as _, InputBackend, InputEvent,
            KeyState, KeyboardKeyEvent, Keycode, PointerAxisEvent, PointerButtonEvent, PointerMotionEvent,
            TabletToolButtonEvent, TabletToolTipEvent, TabletToolTipState,
        },
        session::Session,
    },
    input::{
        keyboard::{keysyms, FilterResult},
        pointer::{
            AxisFrame, ButtonEvent, Focus, GestureHoldBeginEvent, GestureHoldEndEvent, GesturePinchBeginEvent,
            GesturePinchEndEvent, GesturePinchUpdateEvent, GestureSwipeBeginEvent, GestureSwipeEndEvent,
            GestureSwipeUpdateEvent, GrabStartData, MotionEvent,
        },
    },
    reexports::wayland_server::Resource,
    utils::{Logical, Point, Serial, SERIAL_COUNTER},
};

use crate::{
    apps::Keys,
    grabs::{Action, WindowGrab},
    overview::Kind,
    protocols::{capture::larkspur_capture_v1::Kind as Wanted, shell::larkspur_shell_v1::{MediaKey, StatusPart}, window::larkspur_window_v1::Buttons},
    rules::rules,
    keys::{kernel_code, letter, translate, Chord, Translation},
    state::Larkspur,
    shortcuts::{Press, System},
    switcher::{digit, is_window_key, switch_key, Step, SwitchKey},
    window::Window,
    windows::{state, Mode},
};

/// As the kernel numbers them.
const BTN_LEFT: u32 = 0x110;
const BTN_RIGHT: u32 = 0x111;

enum Shortcut {
    Quit,
    CloseWindow,
    MinimizeWindow,
    ToggleFullscreen,
    QuitApp,
    ForceQuit,
    HideApp,
    HideOthers,
    FocusMenuBar,
    FocusDock,
    ToggleDockHiding,
    Search,
    Lock,
    LogOut,
    NextLayout,
    Status(StatusPart),
    Media(MediaKey, bool),
    CancelDrag,
    ShowForceQuit,
    /// Keys an app expects in place of the ones pressed.
    Chords(Vec<Chord>),
    Keys(Vec<Press>),
    Nothing,
    StartSwitcher(Step),
    Switcher(SwitchKey),
    Overview(Kind),
    AppOverview,
    CloseOverview,
    StepDesk(i32),
    Desktop(usize),
    Picture(Wanted, bool),
    StopRecording,
    SwitchWindow { back: bool },
    SwitchVt(i32),
}

/// The keys for sound, light and music, which are the system's.
fn media_key(symbol: u32) -> Option<MediaKey> {
    Some(match symbol {
        keysyms::KEY_XF86AudioRaiseVolume => MediaKey::VolumeUp,
        keysyms::KEY_XF86AudioLowerVolume => MediaKey::VolumeDown,
        keysyms::KEY_XF86AudioMute => MediaKey::Mute,
        keysyms::KEY_XF86AudioMicMute => MediaKey::MuteMicrophone,
        keysyms::KEY_XF86MonBrightnessUp => MediaKey::BrightnessUp,
        keysyms::KEY_XF86MonBrightnessDown => MediaKey::BrightnessDown,
        keysyms::KEY_XF86KbdBrightnessUp => MediaKey::KeyboardLightUp,
        keysyms::KEY_XF86KbdBrightnessDown => MediaKey::KeyboardLightDown,
        keysyms::KEY_XF86AudioPlay | keysyms::KEY_XF86AudioPause => MediaKey::Play,
        keysyms::KEY_XF86AudioStop => MediaKey::Stop,
        keysyms::KEY_XF86AudioNext => MediaKey::Next,
        keysyms::KEY_XF86AudioPrev => MediaKey::Previous,
        _ => return None,
    })
}

impl Larkspur {
    pub fn process_input_event<I: InputBackend>(&mut self, event: InputEvent<I>) {
        let is_input = !matches!(event, InputEvent::DeviceAdded { .. } | InputEvent::DeviceRemoved { .. });
        // What is let go of was pressed before, so apps have to hear of it.
        let is_end = matches!(&event, InputEvent::Keyboard { event } if event.state() == KeyState::Released)
            || matches!(&event, InputEvent::PointerButton { event } if event.state() == ButtonState::Released)
            || matches!(&event, InputEvent::TouchUp { .. } | InputEvent::TouchCancel { .. } | InputEvent::TouchFrame { .. } | InputEvent::SwitchToggle { .. })
            || matches!(&event, InputEvent::TabletToolTip { event } if event.tip_state() == TabletToolTipState::Up)
            || matches!(&event, InputEvent::TabletToolButton { event } if event.button_state() == ButtonState::Released);
        if is_input && self.somebody_is_there() && !is_end {
            return;
        }
        match event {
            InputEvent::Keyboard { event } => {
                // The user may have given the modifier keys other places.
                let pressed = event.state() == KeyState::Pressed;
                if let Some(code) = self.shortcuts.stands_for(kernel_code(event.key_code()), pressed) {
                    self.press_key((code + 8).into(), event.state(), event.time_msec());
                }
            }
            InputEvent::TouchDown { event } => self.touch_down::<I>(event),
            InputEvent::TouchMotion { event } => self.touch_motion::<I>(event),
            InputEvent::TouchUp { event } => self.touch_up::<I>(event),
            InputEvent::TouchFrame { .. } => self.touch_frame(),
            InputEvent::TouchCancel { .. } => self.touch_cancel(),
            InputEvent::SwitchToggle { event } => self.switch_toggled::<I>(event),
            InputEvent::TabletToolProximity { event } => self.pen_moved::<I>(&event),
            InputEvent::TabletToolAxis { event } => self.pen_moved::<I>(&event),
            InputEvent::TabletToolTip { event } => self.pen_tip::<I>(&event),
            InputEvent::TabletToolButton { event } => self.pen_button::<I>(&event),
            InputEvent::PointerMotion { event } => {
                self.show_pointer();
                let pos = self.seat.get_pointer().unwrap().current_location() + event.delta();
                self.pointer_moved(pos, event.time_msec());
            }
            InputEvent::PointerMotionAbsolute { event } => {
                self.show_pointer();
                // Virtual machines stand for the main screen.
                let screen = self.screen();
                let pos = event.position_transformed(screen.size) + screen.loc.to_f64();
                self.pointer_moved(pos, event.time_msec());
            }
            InputEvent::PointerButton { event } => {
                self.show_pointer();
                self.press_button(event.button_code(), event.state(), event.time_msec())
            },
            InputEvent::PointerAxis { event } => self.scroll::<I>(event),
            _ if !self.lock.is_locked() && self.system_gesture(&event) => {}
            _ => self.gesture(event),
        }
    }

    pub fn press_key(&mut self, code: Keycode, key_state: KeyState, time: u32) {
        if self.screen_reader_takes(code, key_state, time) {
            return;
        }
        if self.lock.is_locked() {
            return self.press_key_locked(code, key_state, time);
        }
        let pressed = key_state == KeyState::Pressed;
        // Option or Command may change what a drop would do.
        self.pointer_stale |= self.dragging.is_some();
        // Letting go of the real key, or pressing another, ends its replacement.
        if pressed || self.held_chord.as_ref().is_some_and(|held| held.pressed == code) {
            self.release_chord(time);
        }
        if !pressed {
            self.stop_repeating(Some(code));
            if let Some((_, key)) = self.media_key.take_if(|(held, _)| *held == code) {
                self.shell.media_key(key, false, false);
            }
        }
        let switching = self.switcher.is_open();
        let keyboard = self.seat.get_keyboard().unwrap();
        let keys = keyboard.current_focus().map_or(Keys::Native, |focus| self.keys_of(&focus.0));
        let app_rules = keyboard.current_focus().and_then(|focus| self.rules_for_keys(&focus.0)).filter(|_| !keys.is_raw());
        let has_tabs = keyboard.current_focus().and_then(|focus| self.window_for(&focus.0)).is_some_and(|w| rules(&w).tabs > 1);
        let capturing = self.is_recording_keys();
        if let Some(focus) = keyboard.current_focus().filter(|_| pressed) {
            self.ask_if_alive(&focus.0);
        }
        let shortcut = keyboard.input(
            self,
            code,
            key_state,
            SERIAL_COUNTER.next_serial(),
            time,
            |data, mods, key| {
                if !pressed {
                    return FilterResult::Forward;
                }
                match key.modified_sym().raw() {
                    keysyms::KEY_BackSpace | keysyms::KEY_Terminate_Server if mods.ctrl && mods.alt => {
                        return FilterResult::Intercept(Shortcut::Quit);
                    }
                    n @ keysyms::KEY_XF86Switch_VT_1..=keysyms::KEY_XF86Switch_VT_12 => {
                        let vt = n - keysyms::KEY_XF86Switch_VT_1 + 1;
                        return FilterResult::Intercept(Shortcut::SwitchVt(vt as i32));
                    }
                    _ => {}
                }
                // With Shift some of them have no meaning of their own.
                if let Some(media) = key.raw_syms().iter().chain([&key.modified_sym()]).find_map(|s| media_key(s.raw())) {
                    return FilterResult::Intercept(Shortcut::Media(media, mods.shift && mods.alt));
                }
                if data.dragging.is_some() && key.modified_sym().raw() == keysyms::KEY_Escape {
                    return FilterResult::Intercept(Shortcut::CancelDrag);
                }
                let (number, letter) = (kernel_code(key.raw_code()), letter(&key));
                if switching {
                    // Apps still learn of Shift and the like.
                    if key.modified_sym().is_modifier_key() {
                        return FilterResult::Forward;
                    }
                    return FilterResult::Intercept(Shortcut::Switcher(switch_key(number, letter, mods.shift)));
                }
                if capturing {
                    return FilterResult::Forward;
                }
                if data.overview.is_open && key.modified_sym().raw() == keysyms::KEY_Escape && data.menu.is_none() {
                    return FilterResult::Intercept(Shortcut::CloseOverview);
                }
                let press = Press::new(mods, number, letter);
                let mut system = data.shortcuts.system(&press);
                if system.is_none() && is_window_key(number, None) {
                    // The key left of 1, whatever the layout has there.
                    system = data.shortcuts.system(&Press::new(mods, number, Some('`')));
                }
                if let (None, Some(digit)) = (system, digit(number)) {
                    // Some layouts have the digits on Shift.
                    system = data.shortcuts.system(&Press::new(mods, number, Some(digit)));
                }
                if system.is_none() && key.raw_syms().iter().any(|s| s.raw() == keysyms::KEY_Print) {
                    // Most keyboards of PCs have a key for this.
                    let wanted = if mods.shift { Wanted::Screen } else { Wanted::Panel };
                    return FilterResult::Intercept(Shortcut::Picture(wanted, mods.ctrl && mods.shift));
                }
                // Nothing to change to, so the key belongs to the app.
                let system = system.filter(|(what, _)| *what != System::Layout || data.has_several_layouts());
                if let Some((what, back)) = system {
                    return FilterResult::Intercept(match what {
                        System::SwitchApps => Shortcut::StartSwitcher(if back { Step::Back } else { Step::Next }),
                        System::SwitchWindows => Shortcut::SwitchWindow { back },
                        System::MenuBar => Shortcut::FocusMenuBar,
                        System::Dock => Shortcut::FocusDock,
                        System::DockHiding => Shortcut::ToggleDockHiding,
                        System::Search => Shortcut::Search,
                        System::Lock => Shortcut::Lock,
                        System::LogOut => Shortcut::LogOut,
                        System::Layout => Shortcut::NextLayout,
                        System::StatusMenus => Shortcut::Status(StatusPart::Menus),
                        System::Notifications => Shortcut::Status(StatusPart::Notifications),
                        System::ControlCenter => Shortcut::Status(StatusPart::ControlCenter),
                        System::Focus => Shortcut::Status(StatusPart::Focus),
                        System::Overview => Shortcut::Overview(Kind::Windows),
                        System::ShowDesktop => Shortcut::Overview(Kind::Desktop),
                        System::AppWindows => Shortcut::AppOverview,
                        System::PreviousSpace => Shortcut::StepDesk(-1),
                        System::NextSpace => Shortcut::StepDesk(1),
                        System::Desktop(number) => Shortcut::Desktop(number.into()),
                        System::Picture(wanted, to_clipboard) => Shortcut::Picture(wanted, to_clipboard),
                        System::StopRecording => Shortcut::StopRecording,
                    });
                }
                if let Some(wanted) = app_rules.as_ref().and_then(|rules| rules.chosen(&press)) {
                    return FilterResult::Intercept(Shortcut::Keys(wanted.to_vec()));
                }
                // The key with three windows on it, which many laptops have.
                if key.modified_sym().raw() == keysyms::KEY_XF86LaunchA {
                    return FilterResult::Intercept(if mods.ctrl { Shortcut::AppOverview } else { Shortcut::Overview(Kind::Windows) });
                }
                // For an app that does not react.
                if mods.logo && mods.alt && !mods.ctrl && key.raw_syms().iter().any(|s| s.raw() == keysyms::KEY_Escape) {
                    let now = mods.shift;
                    return FilterResult::Intercept(if now { Shortcut::ForceQuit } else { Shortcut::ShowForceQuit });
                }
                if mods.logo && !mods.ctrl && !mods.shift && letter == Some('h') && keys != Keys::Raw {
                    return FilterResult::Intercept(if mods.alt { Shortcut::HideOthers } else { Shortcut::HideApp });
                }
                if mods.logo && !mods.alt && !mods.shift {
                    match letter {
                        Some('m') if !mods.ctrl && keys != Keys::Raw => return FilterResult::Intercept(Shortcut::MinimizeWindow),
                        Some('f') if mods.ctrl => return FilterResult::Intercept(Shortcut::ToggleFullscreen),
                        Some('w') if !mods.ctrl && keys == Keys::Native && !has_tabs => {
                            return FilterResult::Intercept(Shortcut::CloseWindow)
                        }
                        Some('q') if !mods.ctrl && keys == Keys::Native => {
                            return FilterResult::Intercept(Shortcut::QuitApp)
                        }
                        _ => {}
                    }
                }
                if let Some(rules) = &app_rules {
                    if let Some(wanted) = data.shortcuts.known(rules, keys, &press) {
                        return FilterResult::Intercept(Shortcut::Keys(wanted.to_vec()));
                    }
                }
                match translate(keys, mods, number, letter) {
                    Translation::Same => FilterResult::Forward,
                    Translation::Chords(chords) => FilterResult::Intercept(Shortcut::Chords(chords)),
                    Translation::Nothing => FilterResult::Intercept(Shortcut::Nothing),
                    Translation::CloseWindow => FilterResult::Intercept(Shortcut::CloseWindow),
                    Translation::QuitApp => FilterResult::Intercept(Shortcut::QuitApp),
                }
            },
        );
        if pressed && shortcut.is_none() && keyboard.current_focus().is_none() {
            self.send_shortcut(code, keyboard.modifier_state());
        }
        if switching && !self.switcher.is_held(&keyboard.modifier_state()) {
            return self.finish_switching(keyboard.modifier_state().alt);
        }
        match shortcut {
            Some(Shortcut::StartSwitcher(direction)) => self.start_switching(direction, code),
            Some(Shortcut::Switcher(key)) => self.use_switcher(key, code),
            Some(Shortcut::SwitchWindow { back }) => self.switch_window(back),
            Some(Shortcut::Quit) => self.loop_signal.stop(),
            Some(Shortcut::SwitchVt(vt)) => {
                self.cancel_switching();
                if let Err(err) = self.backend.session.change_vt(vt) {
                    tracing::warn!("cannot switch to console {vt}: {err}");
                }
            }
            Some(Shortcut::CancelDrag) => self.cancel_drag(time),
            Some(Shortcut::CloseWindow) => {
                if let Some(window) = self.active_window().filter(|w| rules(w).allow(Buttons::Close)) {
                    window.surface().send_close();
                }
            }
            Some(Shortcut::MinimizeWindow) => {
                if let Some(window) = self.active_window() {
                    self.minimize(&window);
                }
            }
            Some(Shortcut::ToggleFullscreen) => {
                if let Some(window) = self.active_window() {
                    self.toggle_fullscreen(&window);
                }
            }
            Some(Shortcut::ShowForceQuit) => self.shell.show_force_quit(),
            Some(Shortcut::Lock) => self.lock(),
            Some(Shortcut::LogOut) => self.shell.log_out(),
            Some(Shortcut::FocusMenuBar) => self.shell.focus_menu_bar(),
            Some(Shortcut::FocusDock) => self.shell.focus_dock(),
            Some(Shortcut::ToggleDockHiding) => self.shell.toggle_dock_hiding(),
            Some(Shortcut::NextLayout) => self.next_layout(),
            Some(Shortcut::Search) => {
                self.close_overview();
                self.shell.search()
            }
            Some(Shortcut::Status(part)) => {
                self.close_overview();
                self.shell.status(part)
            }
            Some(Shortcut::Media(key, fine)) => {
                if let Some((_, old)) = self.media_key.replace((code, key)) {
                    self.shell.media_key(old, false, false);
                }
                self.shell.media_key(key, true, fine)
            }
            Some(Shortcut::Overview(kind)) => self.toggle_overview(kind),
            Some(Shortcut::AppOverview) => match self.app_overview() {
                _ if self.overview.is_open => self.close_overview(),
                Some(kind) => self.open_overview(kind),
                None => {}
            },
            Some(Shortcut::CloseOverview) => self.leave_overview(),
            Some(Shortcut::StepDesk(by)) => self.step_desk(by),
            Some(Shortcut::Desktop(number)) => self.go_to_desktop(number),
            Some(Shortcut::Picture(wanted, to_clipboard)) => self.take_picture(wanted, to_clipboard),
            Some(Shortcut::StopRecording) => self.stop_recording(),
            Some(app_command) if matches!(
                app_command,
                Shortcut::QuitApp | Shortcut::ForceQuit | Shortcut::HideApp | Shortcut::HideOthers
            ) => {
                let Some(app) = self.front_app.clone() else { return };
                match app_command {
                    Shortcut::QuitApp => self.quit_app(&app),
                    Shortcut::ForceQuit => self.force_quit(&app),
                    Shortcut::HideApp => self.hide_app(&app),
                    _ => self.hide_others(&app),
                }
            }
            Some(Shortcut::Chords(chords)) => self.press_chords(code, &chords, time),
            Some(Shortcut::Keys(wanted)) => self.press_named(code, &wanted, time),
            Some(_) | None => {}
        }
    }

    /// The lock screen gets every key but those for sound and light, and the
    /// way to another console, which asks for a password of its own.
    fn press_key_locked(&mut self, code: Keycode, key_state: KeyState, time: u32) {
        self.watch_focus();
        let pressed = key_state == KeyState::Pressed;
        if !pressed {
            if let Some((_, key)) = self.media_key.take_if(|(held, _)| *held == code) {
                self.shell.media_key(key, false, false);
            }
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        let serial = SERIAL_COUNTER.next_serial();
        let shortcut = keyboard.input(self, code, key_state, serial, time, |data, mods, key| {
            if !pressed {
                return FilterResult::Forward;
            }
            if let n @ keysyms::KEY_XF86Switch_VT_1..=keysyms::KEY_XF86Switch_VT_12 = key.modified_sym().raw() {
                return FilterResult::Intercept(Shortcut::SwitchVt((n - keysyms::KEY_XF86Switch_VT_1 + 1) as i32));
            }
            if let Some(media) = key.raw_syms().iter().chain([&key.modified_sym()]).find_map(|s| media_key(s.raw())) {
                return FilterResult::Intercept(Shortcut::Media(media, mods.shift && mods.alt));
            }
            let press = Press::new(mods, kernel_code(key.raw_code()), letter(&key));
            if data.has_several_layouts() && data.shortcuts.system(&press).is_some_and(|(what, _)| what == System::Layout) {
                return FilterResult::Intercept(Shortcut::NextLayout);
            }
            FilterResult::Forward
        });
        match shortcut {
            Some(Shortcut::SwitchVt(vt)) => {
                if let Err(err) = self.backend.session.change_vt(vt) {
                    tracing::warn!("cannot switch to console {vt}: {err}");
                }
            }
            Some(Shortcut::Media(key, fine)) => {
                if let Some((_, old)) = self.media_key.replace((code, key)) {
                    self.shell.media_key(old, false, false);
                }
                self.shell.media_key(key, true, fine)
            }
            Some(Shortcut::NextLayout) => self.next_layout(),
            _ => {}
        }
    }

    pub fn pointer_moved(&mut self, pos: Point<f64, Logical>, time: u32) {
        self.point_at(self.keep_on_screen(pos), time);
        // What hangs on the mouse moves along.
        self.needs_redraw |= self.overview.dragged().is_some();
    }

    /// Control-click in an app that does not know that it opens a menu.
    fn counts_as_right_click(&mut self, button: u32, button_state: ButtonState, location: Point<f64, Logical>) -> bool {
        if button != BTN_LEFT {
            return false;
        }
        if button_state == ButtonState::Released {
            return std::mem::take(&mut self.right_click);
        }
        let mods = self.seat.get_keyboard().unwrap().modifier_state();
        let surface = self.window_under(location).and_then(|(_, under)| under).map(|(surface, _)| surface);
        let rules = surface.filter(|_| mods.ctrl && !mods.logo && !mods.alt && !mods.shift).and_then(|s| self.rules_for_keys(&s));
        self.right_click = rules.is_some_and(|rules| rules.control_is_mac());
        self.right_click
    }

    pub fn press_button(&mut self, button: u32, button_state: ButtonState, time: u32) {
        let pointer = self.seat.get_pointer().unwrap();
        let location = pointer.current_location();
        if button_state == ButtonState::Pressed {
            self.leave_menu_for_shell(location);
        }
        let button = if self.counts_as_right_click(button, button_state, location) { BTN_RIGHT } else { button };
        let left = button == BTN_LEFT;
        let serial = SERIAL_COUNTER.next_serial();
        if self.lock.is_locked() {
            // Only the lock screen is there. A grab of its own menus may go on.
            self.point_at(location, time);
            self.watch_focus();
        } else if button_state == ButtonState::Pressed && !pointer.is_grabbed() {
            // Something may have come below the mouse since it moved.
            self.point_at(location, time);
            if self.layer_under(location).is_some() {
                // The menu bar leaves the window in use as it is.
                self.title_click = None;
            } else if self.click_overview(location) {
                self.title_click = None;
            } else if let Some(window) = self.minimized_under(location) {
                self.pressed_thumbnail = left.then_some(window);
            } else if let Some((window, edge)) = self.edge_under(location) {
                self.focus_window(Some(window.clone()));
                if left {
                    let start = GrabStartData { focus: None, button, location };
                    if let Some(grab) = WindowGrab::new(self, window, start, Action::Resize(edge)) {
                        pointer.set_grab(self, grab, serial, Focus::Clear);
                    }
                }
            } else {
                let hit = self.window_under(location).map(|(window, under)| (window, under.map(|(surface, _)| surface)));
                if hit.is_some() || !self.press_desktop(location) {
                    self.focus_window(hit.as_ref().map(|(window, _)| window.clone()));
                }
                match hit {
                    Some((window, None)) if left => {
                        if self.blocker(&window).is_some() || !self.press_frame_button(&window, location) {
                            if self.on_title_bar(&window, location) {
                                self.press_title_bar(&window, button, location, serial, time)
                            }
                        }
                    }
                    Some((window, Some(surface))) if left && self.in_title_bar(&window, &surface, location) => {
                        self.press_title_bar(&window, button, location, serial, time)
                    }
                    _ => self.title_click = None,
                }
            }
        } else if button_state == ButtonState::Released && left {
            // Releasing somewhere else cancels, as for any button.
            self.release_frame_button(location);
            let pressed = self.pressed_thumbnail.take();
            if let Some(window) = pressed.filter(|w| self.minimized_under(location).as_ref() == Some(w)) {
                self.restore(&window);
            }
        }
        pointer.button(
            self,
            &ButtonEvent {
                button,
                state: button_state,
                serial,
                time,
            },
        );
        pointer.frame(self);
    }

    /// A press beside the menu or popover of an app only closes it. But the menu bar, the
    /// Dock and notifications answer at once, as they belong to no app.
    fn leave_menu_for_shell(&mut self, location: Point<f64, Logical>) {
        let Some(menu) = self.menu.as_ref().filter(|menu| self.seat.get_pointer().unwrap().has_grab(menu.serial())) else { return };
        let owner = menu.current_grab().and_then(|focus| focus.0.client());
        let below = self.layer_under(location).and_then(|(surface, _)| surface.client());
        if below.is_none() || below == owner {
            return;
        }
        let mut menu = self.menu.take().unwrap();
        menu.ungrab(PopupUngrabStrategy::All);
        self.release_menu(&menu);
    }

    /// Moves or zooms a window without its app, which may be busy.
    fn press_title_bar(&mut self, window: &Window, button: u32, location: Point<f64, Logical>, serial: Serial, time: u32) {
        let pointer = self.seat.get_pointer().unwrap();
        pointer.motion(self, None, &MotionEvent { location, serial, time });
        let near = |at: Point<f64, Logical>| (at.x - location.x).abs().max((at.y - location.y).abs()) < 4.0;
        let last = self.title_click.take();
        let window = self.base_of(window);
        if last.is_some_and(|(w, at, place)| w == window && time.wrapping_sub(at) < 400 && near(place)) {
            if rules(&window).allow(Buttons::Zoom) {
                self.toggle_zoom(&window);
            }
            return;
        }
        self.title_click = Some((window.clone(), time, location));
        let start = GrabStartData { focus: None, button, location };
        if let Some(mut grab) = WindowGrab::new(self, window, start, Action::Move) {
            grab.slack = 3.0;
            pointer.set_grab(self, grab, serial, Focus::Clear);
        }
    }

    pub fn toggle_fullscreen(&mut self, window: &Window) {
        if state(window).mode == Mode::Fullscreen {
            self.leave_fullscreen(window);
        } else {
            self.set_mode(window, Mode::Fullscreen);
        }
    }

    pub fn toggle_zoom(&mut self, window: &Window) {
        let mode = if state(window).mode == Mode::Zoomed { Mode::Normal } else { Mode::Zoomed };
        self.set_mode(window, mode);
    }

    fn scroll<I: InputBackend>(&mut self, event: I::PointerAxisEvent) {
        let mut frame = AxisFrame::new(event.time_msec()).source(event.source());
        // The fingers left the trackpad; apps start momentum from here. One axis
        // can also pause while the other goes on.
        let still = |axis| event.amount(axis).is_none_or(|amount| amount == 0.0);
        let ends = event.source() == AxisSource::Finger && still(Axis::Horizontal) && still(Axis::Vertical);
        for axis in [Axis::Horizontal, Axis::Vertical] {
            let v120 = event.amount_v120(axis);
            let amount = event.amount(axis).or(v120.map(|v| v * 15.0 / 120.0)).unwrap_or(0.0);
            if amount != 0.0 {
                frame = frame.value(axis, amount);
                if let Some(v120) = v120 {
                    frame = frame.v120(axis, v120 as i32);
                }
            } else if ends {
                frame = frame.stop(axis);
            }
        }
        self.scroll_by(frame);
    }

    /// Passes on what fingers do on a trackpad, apart from pointing and scrolling.
    fn gesture<I: InputBackend>(&mut self, event: InputEvent<I>) {
        let pointer = self.seat.get_pointer().unwrap();
        let serial = SERIAL_COUNTER.next_serial();
        match event {
            InputEvent::GestureSwipeBegin { event: e } => {
                pointer.gesture_swipe_begin(self, &GestureSwipeBeginEvent { serial, time: e.time_msec(), fingers: e.fingers() })
            }
            InputEvent::GestureSwipeUpdate { event: e } => {
                pointer.gesture_swipe_update(self, &GestureSwipeUpdateEvent { time: e.time_msec(), delta: e.delta() })
            }
            InputEvent::GestureSwipeEnd { event: e } => {
                pointer.gesture_swipe_end(self, &GestureSwipeEndEvent { serial, time: e.time_msec(), cancelled: e.cancelled() })
            }
            InputEvent::GesturePinchBegin { event: e } => {
                pointer.gesture_pinch_begin(self, &GesturePinchBeginEvent { serial, time: e.time_msec(), fingers: e.fingers() })
            }
            InputEvent::GesturePinchUpdate { event: e } => {
                let (delta, scale, rotation) = (e.delta(), e.scale(), e.rotation());
                pointer.gesture_pinch_update(self, &GesturePinchUpdateEvent { time: e.time_msec(), delta, scale, rotation })
            }
            InputEvent::GesturePinchEnd { event: e } => {
                pointer.gesture_pinch_end(self, &GesturePinchEndEvent { serial, time: e.time_msec(), cancelled: e.cancelled() })
            }
            InputEvent::GestureHoldBegin { event: e } => {
                pointer.gesture_hold_begin(self, &GestureHoldBeginEvent { serial, time: e.time_msec(), fingers: e.fingers() })
            }
            InputEvent::GestureHoldEnd { event: e } => {
                pointer.gesture_hold_end(self, &GestureHoldEndEvent { serial, time: e.time_msec(), cancelled: e.cancelled() })
            }
            _ => {}
        }
    }

    pub fn scroll_by(&mut self, frame: AxisFrame) {
        let pointer = self.seat.get_pointer().unwrap();
        pointer.axis(self, frame);
        pointer.frame(self);
    }
}
