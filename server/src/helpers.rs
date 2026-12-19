//! Runs the programs that help with the session: the input method, such as the
//! one for Chinese or Japanese, and the remote desktop.
//!
//! They see every key typed, or the whole screen, so only the programs started
//! here may do that. Each is recognised by its private connection, not its name.

use std::{
    os::{
        fd::{AsFd, AsRawFd, BorrowedFd, OwnedFd, RawFd},
        unix::{net::{UnixListener, UnixStream}, process::CommandExt},
    },
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};

use calloop::{
    generic::Generic,
    timer::{TimeoutAction, Timer},
    Interest, Mode, PostAction, RegistrationToken,
};
use smithay::reexports::rustix;

use crate::{
    session,
    state::{ClientState, Larkspur, Role},
};

/// A helper ends with this when it is done with its connection and wants the
/// program after it to have a new one at once, as the welcome on the stick does
/// before the shell, and Files with the desktop does when it is asked to quit.
const HANDS_OVER: i32 = 75;

impl Larkspur {
    pub fn start_helper(&mut self, role: Role, command: String) {
        self.keep_running(role, command, Duration::from_secs(1));
    }

    /// Starts it again after `pause` whenever it stops, and ever more slowly if
    /// it keeps failing at once.
    fn keep_running(&mut self, role: Role, command: String, pause: Duration) {
        let started = Instant::now();
        let again = command.clone();
        let ended = move |state: &mut Larkspur, status: String| {
            if status == format!("exit status: {HANDS_OVER}") {
                return state.keep_running(role, again, pause);
            }
            let lasted = started.elapsed() > Duration::from_secs(5);
            let pause = if lasted { Duration::from_secs(1) } else { pause };
            tracing::warn!("the {role} stopped ({status}); starting it again in {pause:?}");
            let next = if lasted { pause } else { (pause * 4).min(Duration::from_secs(60)) };
            let _ = state.loop_handle.insert_source(Timer::from_duration(pause), move |_, _, state| {
                state.keep_running(role, again.clone(), next);
                TimeoutAction::Drop
            });
        };
        if let Err(err) = self.run_helper(role, &command, Vec::new(), ended) {
            tracing::error!("cannot start the {role}: {err}");
        }
    }

    /// Runs a program with a connection of its own and these files, and says
    /// when it ended.
    pub fn run_helper(
        &mut self,
        role: Role,
        command: &str,
        files: Vec<OwnedFd>,
        ended: impl FnOnce(&mut Larkspur, String) + 'static,
    ) -> Result<(), Box<dyn std::error::Error>> {
        // The shell starts apps, and they inherit what it has: older apps need the X display. The
        // X helper itself makes that display, so it must not be told one.
        let x11 = self.x11.as_ref().filter(|_| role != Role::X11).map(|display| display.name());
        let mut process = session::command(&format!("exec {command}"), &self.socket_name, x11.as_deref());
        let mut keep: Vec<RawFd> = files.iter().map(|f| f.as_raw_fd()).collect();
        let (mut theirs, mut door) = (None, None);
        if role == Role::X11 {
            // It would pass a ready connection on to the X server, and both
            // would then talk over it. So it has to connect by itself.
            let opened = Door::open()?;
            process.env("WAYLAND_DISPLAY", &opened.path);
            door = Some(opened);
        } else {
            let (ours, end) = UnixStream::pair()?;
            let data = ClientState { role, ..Default::default() };
            self.display_handle.insert_client(ours, Arc::new(data))?;
            process.env("WAYLAND_SOCKET", end.as_raw_fd().to_string());
            keep.push(end.as_raw_fd());
            theirs = Some(end);
        }
        // SAFETY: only an async-signal-safe system call runs in the child.
        unsafe {
            process.pre_exec(move || {
                for fd in &keep {
                    let fd = std::os::fd::BorrowedFd::borrow_raw(*fd);
                    rustix::io::fcntl_setfd(fd, rustix::io::FdFlags::empty())?;
                }
                Ok(())
            });
        }
        let mut child = process.spawn()?;
        drop((theirs, files));
        let waiting = door.map(|door| self.admit(door, role, child.id() as i32)).transpose()?;

        let (sender, receiver) = calloop::channel::channel();
        std::thread::spawn(move || {
            let _ = sender.send(child.wait());
        });
        let mut ended = Some(ended);
        self.loop_handle.insert_source(receiver, move |event, _, state| {
            let calloop::channel::Event::Msg(status) = event else { return };
            let status = status.map_or_else(|err| err.to_string(), |status| status.to_string());
            if let Some(token) = waiting {
                state.loop_handle.remove(token);
            }
            if let Some(ended) = ended.take() {
                ended(state, status);
            }
        })?;
        Ok(())
    }

    /// Lets one process in, once.
    fn admit(&mut self, door: Door, role: Role, pid: i32) -> Result<RegistrationToken, Box<dyn std::error::Error>> {
        let source = Generic::new(door, Interest::READ, Mode::Level);
        let token = self.loop_handle.insert_source(source, move |_, door, state| {
            let Ok((stream, _)) = door.listener.accept() else { return Ok(PostAction::Continue) };
            if rustix::net::sockopt::socket_peercred(&stream).map_or(true, |peer| peer.pid.as_raw_nonzero().get() != pid) {
                tracing::warn!("another program tried to pass for the {role}");
                return Ok(PostAction::Continue);
            }
            let data = ClientState { role, ..Default::default() };
            if let Err(err) = state.display_handle.insert_client(stream, Arc::new(data)) {
                tracing::error!("cannot connect the {role}: {err}");
            }
            Ok(PostAction::Remove)
        })?;
        Ok(token)
    }
}

/// An address for one helper, gone once it has connected.
struct Door {
    path: PathBuf,
    listener: UnixListener,
}

impl Door {
    fn open() -> std::io::Result<Self> {
        let folder = std::env::var_os("XDG_RUNTIME_DIR").ok_or_else(|| std::io::Error::other("XDG_RUNTIME_DIR is not set"))?;
        let path = PathBuf::from(folder).join(format!("larkspur-helper-{}", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let listener = UnixListener::bind(&path)?;
        listener.set_nonblocking(true)?;
        Ok(Self { path, listener })
    }
}

impl AsFd for Door {
    fn as_fd(&self) -> BorrowedFd<'_> {
        self.listener.as_fd()
    }
}

impl Drop for Door {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}
