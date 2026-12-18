//! Larkspur window server (phase 0).
//!
//! Drives the display and input devices directly; it does not run inside
//! another desktop. Quit with Ctrl+Alt+Backspace or SIGTERM.

mod alive;
mod apps;
mod backend;
mod capture;
mod cursor;
mod debug;
mod desktop;
mod desks;
mod devices;
mod displays;
mod dock;
mod drag;
mod edid;
mod elements;
mod frame;
mod gestures;
mod grabs;
mod graphics;
mod handlers;
mod helpers;
mod input;
mod keys;
mod language;
mod layers;
mod lock;
mod logind;
mod material;
mod menus;
mod motion;
mod night_light;
mod overview;
mod protocols;
mod remote;
mod render;
mod rules;
mod screen_reader;
mod screens;
mod session;
mod settings;
mod shell;
mod shortcuts;
mod spaces;
mod spring;
mod state;
mod switcher;
mod text_input;
mod touch;
mod film;
mod wallpaper;
mod window;
mod windows;
mod x11;

use calloop::{
    signals::{Signal, Signals},
    timer::{TimeoutAction, Timer},
    EventLoop,
};
use smithay::reexports::wayland_server::Display;
use state::{Larkspur, Role};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "info,smithay=warn".into()),
        )
        .init();

    film::decode_if_asked();
    if wallpaper::read_if_asked() {
        return Ok(());
    }
    // Used when Larkspur is installed: the pointers for programs that draw their own.
    let mut words = std::env::args_os().skip(1);
    if words.next().is_some_and(|word| word == "--write-pointers") {
        return Ok(cursor::write_theme(words.next().ok_or("where to?")?.as_ref())?);
    }

    session::raise_file_limit();
    // Tells parts of the desktop whether what they kept is from this session.
    let began = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |t| t.as_millis());
    std::env::set_var("LARKSPUR_SESSION", format!("{}-{began}", std::process::id()));
    // Must happen before any thread starts, so every thread blocks the signals.
    let signals = Signals::new(&[Signal::SIGTERM, Signal::SIGINT])?;

    let mut event_loop: EventLoop<Larkspur> = EventLoop::try_new()?;
    let display: Display<Larkspur> = Display::new()?;
    let backend = backend::init(&mut event_loop)?;
    let mut state = Larkspur::new(&mut event_loop, display, backend)?;
    state.displays.load();
    state.update_screens();
    settings::follow(&event_loop.handle(), &mut state);

    event_loop
        .handle()
        .insert_source(signals, |_, _, state: &mut Larkspur| state.loop_signal.stop())?;
    if std::env::var_os("LARKSPUR_DEBUG").is_some() {
        debug::init(&event_loop.handle())?;
    }

    tracing::info!("ready on {}", state.socket_name.to_string_lossy());
    let x11 = state.x11.as_ref().map(|display| display.name());
    // Nobody is there yet whose session it could be.
    if !state.lock.is_login {
        session::begin(&state.socket_name, x11.as_deref());
    }
    state.wait_for_x11();
    state.watch_for_rest();
    state.run_lock(std::time::Duration::from_millis(200));
    for (role, setting) in [
        (Role::InputMethod, "LARKSPUR_INPUT_METHOD"),
        (Role::RemoteDesktop, "LARKSPUR_REMOTE_DESKTOP"),
        (Role::Shell, "LARKSPUR_SHELL"),
        (Role::Desktop, "LARKSPUR_DESKTOP"),
    ] {
        if let Some(command) = std::env::var(setting).ok().filter(|c| !c.is_empty()) {
            state.start_helper(role, command);
        }
    }
    if let Some(command) = std::env::args().nth(1) {
        let mut child = session::command(&command, &state.socket_name, x11.as_deref()).spawn()?;
        // Collect the exit status, or the finished app would linger as a zombie.
        std::thread::spawn(move || child.wait());
    }

    let timer = Timer::from_duration(render::OPENING);
    event_loop.handle().insert_source(timer, |_, _, _: &mut Larkspur| TimeoutAction::Drop)?;
    event_loop.run(None, &mut state, |state| {
        state.space.refresh();
        state.forget_dead_windows();
        state.forget_dead_apps();
        state.popups.cleanup();
        state.forget_closed_menu();
        state.check_desks();
        state.refresh_pointer();
        state.update_scales();
        state.update_wallpapers();
        state.note_app_in_use();
        state.tell_shell();
        state.tell_layout();
        state.tell_displays();
        state.watch_focus();
        state.tell_lock();
        state.render_if_needed();
        state.darken();
        let _ = state.display_handle.flush_clients();
    })?;
    if !state.lock.is_login {
        session::end();
    }
    tracing::info!("clean exit");
    Ok(())
}
