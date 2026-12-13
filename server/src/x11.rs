//! Old apps that only know X11. The X server and its window manager run in a
//! helper, xwayland-satellite, which turns their windows into ordinary Wayland
//! ones. It starts when the first such app does, and if it crashes, only those
//! apps are lost.

use std::{
    fs::{self, File, OpenOptions},
    io::{Read, Write},
    os::{
        fd::{AsRawFd, OwnedFd},
        linux::net::SocketAddrExt,
        unix::net::{SocketAddr, UnixListener},
    },
    path::{Path, PathBuf},
    time::{Duration, Instant},
};

use calloop::{
    generic::Generic,
    timer::{TimeoutAction, Timer},
    Interest, Mode, PostAction,
};

use crate::state::{Larkspur, Role};

const HELPER: &str = "xwayland-satellite";
const SOCKETS: &str = "/tmp/.X11-unix";

/// The X display that apps connect to, held for the whole session.
pub struct Display {
    pub number: u32,
    helper: PathBuf,
    lock: PathBuf,
    path: PathBuf,
    listeners: Vec<UnixListener>,
}

impl Drop for Display {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
        let _ = fs::remove_file(&self.lock);
    }
}

impl Display {
    /// Takes the first display number that is free.
    pub fn open() -> std::io::Result<Self> {
        // Without the helper, an app that found the display would wait forever.
        let helper = find_helper().ok_or_else(|| std::io::Error::other(format!("{HELPER} is not installed")))?;
        // Normally made at boot, with the sticky bit as many users share it.
        if !Path::new(SOCKETS).exists() {
            use std::os::unix::fs::DirBuilderExt;
            fs::DirBuilder::new().mode(0o1777).create(SOCKETS)?;
        }
        (0..64).find_map(|n| Self::take(n, &helper).ok()).ok_or_else(|| std::io::Error::other("no X display is free"))
    }

    fn take(number: u32, helper: &Path) -> std::io::Result<Self> {
        let lock = PathBuf::from(format!("/tmp/.X{number}-lock"));
        let mut file = match OpenOptions::new().write(true).create_new(true).open(&lock) {
            Ok(file) => file,
            Err(err) => {
                if !is_stale(&lock) {
                    return Err(err);
                }
                fs::remove_file(&lock)?;
                OpenOptions::new().write(true).create_new(true).open(&lock)?
            }
        };
        // The format is fixed: the process number in ten places.
        writeln!(file, "{:>10}", std::process::id())?;
        let path = PathBuf::from(format!("{SOCKETS}/X{number}"));
        let mut display = Self { number, helper: helper.into(), lock, path: path.clone(), listeners: Vec::new() };
        let _ = fs::remove_file(&path);
        display.listeners.push(UnixListener::bind(&path)?);
        // Some apps look here first, above all those in containers.
        let name = format!("{SOCKETS}/X{number}");
        if let Ok(listener) = SocketAddr::from_abstract_name(name).and_then(|a| UnixListener::bind_addr(&a)) {
            display.listeners.push(listener);
        }
        Ok(display)
    }

    pub fn name(&self) -> String {
        format!(":{}", self.number)
    }
}

/// It is kept beside the server, or wherever programs are.
fn find_helper() -> Option<PathBuf> {
    let beside = std::env::current_exe().ok().and_then(|exe| Some(exe.parent()?.to_owned()));
    let paths = std::env::var_os("PATH").unwrap_or_default();
    beside.into_iter().chain(std::env::split_paths(&paths)).map(|dir| dir.join(HELPER)).find(|path| path.is_file())
}

/// Left behind by a program that is gone.
fn is_stale(lock: &Path) -> bool {
    let mut text = String::new();
    let read = File::open(lock).and_then(|f| f.take(16).read_to_string(&mut text));
    match text.trim().parse::<u32>() {
        Ok(pid) if read.is_ok() => !Path::new(&format!("/proc/{pid}")).exists(),
        _ => false,
    }
}

impl Larkspur {
    /// Waits for an X11 app, and starts the helper when one comes.
    pub fn wait_for_x11(&mut self) {
        let Some(display) = &self.x11 else { return };
        let Some(listener) = display.listeners.iter().map(|l| l.try_clone()).collect::<Result<Vec<_>, _>>().ok() else { return };
        self.x11_waiting = listener
            .into_iter()
            .filter_map(|listener| {
                let source = Generic::new(listener, Interest::READ, Mode::Level);
                // It stays in the queue for the helper to accept.
                let ready = |_, _: &mut _, state: &mut Larkspur| {
                    state.start_x11();
                    Ok(PostAction::Continue)
                };
                self.loop_handle.insert_source(source, ready).ok()
            })
            .collect();
    }

    fn start_x11(&mut self) {
        for token in self.x11_waiting.drain(..) {
            self.loop_handle.remove(token);
        }
        let Some(display) = &self.x11 else { return };
        let files: Result<Vec<OwnedFd>, _> = display.listeners.iter().map(|l| l.try_clone().map(OwnedFd::from)).collect();
        let Ok(files) = files else { return };
        // The X server garbles text if it draws with a virtual graphics card.
        let drawing = if self.backend.is_virtual() { "env XWAYLAND_NO_GLAMOR=1 " } else { "" };
        let mut command = format!("{drawing}'{}' {}", display.helper.display(), display.name());
        for file in &files {
            command += &format!(" -listenfd {}", file.as_raw_fd());
        }
        tracing::info!("starting X11 for an app that needs it");
        let started = Instant::now();
        let ended = move |state: &mut Larkspur, status: String| {
            tracing::warn!("X11 stopped: {status}");
            // Do not try without pause if it cannot run at all.
            let pause = if started.elapsed() > Duration::from_secs(10) { Duration::ZERO } else { Duration::from_secs(5) };
            let _ = state.loop_handle.insert_source(Timer::from_duration(pause), |_, _, state: &mut Larkspur| {
                state.wait_for_x11();
                TimeoutAction::Drop
            });
        };
        if let Err(err) = self.run_helper(Role::X11, &command, files, ended) {
            tracing::error!("cannot start X11: {err}");
        }
    }
}
