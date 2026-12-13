//! The program at the other end: usually a shell.

use std::{
    collections::VecDeque,
    ffi::{CStr, CString},
    io,
    os::fd::{AsRawFd, FromRawFd, OwnedFd},
    ptr,
};

use alacritty_terminal::event::WindowSize;

pub struct Program {
    line: OwnedFd,
    pub process: i32,
    waiting: VecDeque<u8>,
    ended: Option<i32>,
}

/// Nobody types this much. A program that does not read gets no more.
const PATIENCE: usize = 64 << 20;

fn size_of(size: WindowSize) -> libc::winsize {
    libc::winsize {
        ws_row: size.num_lines,
        ws_col: size.num_cols,
        ws_xpixel: size.num_cols.saturating_mul(size.cell_width),
        ws_ypixel: size.num_lines.saturating_mul(size.cell_height),
    }
}

impl Program {
    pub fn start(path: &CStr, arguments: &[CString], environment: &[CString], folder: &CStr, size: WindowSize) -> io::Result<Self> {
        // Everything is made before the fork: afterwards only simple system
        // calls are safe, as other threads may have held locks.
        let list = |texts: &[CString]| texts.iter().map(|t| t.as_ptr()).chain([ptr::null()]).collect::<Vec<_>>();
        let (argv, env) = (list(arguments), list(environment));
        let mut pipe = [0; 2];
        let mut line = -1;
        // SAFETY: plain system calls with valid pointers; the child runs only
        // async-signal-safe ones until it becomes another program.
        unsafe {
            if libc::pipe2(pipe.as_mut_ptr(), libc::O_CLOEXEC) < 0 {
                return Err(io::Error::last_os_error());
            }
            let (said, tell) = (OwnedFd::from_raw_fd(pipe[0]), OwnedFd::from_raw_fd(pipe[1]));
            let mut modes: libc::termios = std::mem::zeroed();
            modes.c_iflag = libc::ICRNL | libc::IXON | libc::IXANY | libc::IMAXBEL | libc::BRKINT | libc::IUTF8;
            modes.c_oflag = libc::OPOST | libc::ONLCR;
            modes.c_cflag = libc::CREAD | libc::CS8 | libc::HUPCL;
            modes.c_lflag = libc::ICANON | libc::ISIG | libc::IEXTEN | libc::ECHO | libc::ECHOE | libc::ECHOK | libc::ECHOKE | libc::ECHOCTL;
            for (key, code) in [
                (libc::VEOF, 4), (libc::VERASE, 0x7f), (libc::VWERASE, 23), (libc::VKILL, 21), (libc::VREPRINT, 18), (libc::VINTR, 3),
                (libc::VQUIT, 0x1c), (libc::VSUSP, 26), (libc::VSTART, 17), (libc::VSTOP, 19), (libc::VLNEXT, 22), (libc::VDISCARD, 15),
                (libc::VMIN, 1), (libc::VTIME, 0),
            ] {
                modes.c_cc[key] = code;
            }
            libc::cfsetspeed(&mut modes, libc::B38400);
            let size = size_of(size);
            let process = libc::forkpty(&mut line, ptr::null_mut(), &modes, &size);
            if process < 0 {
                return Err(io::Error::last_os_error());
            }
            if process == 0 {
                let mut none: libc::sigset_t = std::mem::zeroed();
                libc::sigemptyset(&mut none);
                libc::sigprocmask(libc::SIG_SETMASK, &none, ptr::null_mut());
                for signal in 1..32 {
                    libc::signal(signal, libc::SIG_DFL);
                }
                libc::close_range(3, u32::MAX, libc::CLOSE_RANGE_CLOEXEC as i32);
                if libc::chdir(folder.as_ptr()) < 0 {
                    libc::chdir(c"/".as_ptr());
                }
                libc::execve(path.as_ptr(), argv.as_ptr(), env.as_ptr());
                let error = *libc::__errno_location();
                libc::write(tell.as_raw_fd(), (&raw const error).cast(), 4);
                libc::_exit(127);
            }
            let line = OwnedFd::from_raw_fd(line);
            drop(tell);
            let mut error = 0i32;
            // Nothing comes if it became the other program.
            if libc::read(said.as_raw_fd(), (&raw mut error).cast(), 4) == 4 {
                libc::waitpid(process, ptr::null_mut(), 0);
                return Err(io::Error::from_raw_os_error(error));
            }
            libc::fcntl(line.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC);
            let flags = libc::fcntl(line.as_raw_fd(), libc::F_GETFL);
            libc::fcntl(line.as_raw_fd(), libc::F_SETFL, flags | libc::O_NONBLOCK);
            Ok(Self { line, process, waiting: VecDeque::new(), ended: None })
        }
    }

    pub fn handle(&self) -> i32 {
        self.line.as_raw_fd()
    }

    pub fn resize(&self, size: WindowSize) {
        let size = size_of(size);
        // SAFETY: the request takes a winsize.
        unsafe { libc::ioctl(self.handle(), libc::TIOCSWINSZ, &size) };
    }

    /// 0 for nothing at the moment, and an error once the other side is closed.
    pub fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        loop {
            // SAFETY: the buffer is as long as it says.
            let n = unsafe { libc::read(self.handle(), buffer.as_mut_ptr().cast(), buffer.len()) };
            if n > 0 {
                return Ok(n as usize);
            }
            let err = io::Error::last_os_error();
            match err.kind() {
                _ if n == 0 => return Err(io::ErrorKind::UnexpectedEof.into()),
                io::ErrorKind::Interrupted => {}
                io::ErrorKind::WouldBlock => return Ok(0),
                _ => return Err(err),
            }
        }
    }

    pub fn write(&mut self, bytes: &[u8]) {
        if self.waiting.len() + bytes.len() <= PATIENCE {
            self.waiting.extend(bytes);
        }
        self.flush();
    }

    /// Returns whether some of it still waits.
    pub fn flush(&mut self) -> bool {
        while !self.waiting.is_empty() {
            let part = self.waiting.as_slices().0;
            // SAFETY: as above.
            let n = unsafe { libc::write(self.handle(), part.as_ptr().cast(), part.len()) };
            if n > 0 {
                self.waiting.drain(..n as usize);
                continue;
            }
            match io::Error::last_os_error().kind() {
                io::ErrorKind::Interrupted => {}
                io::ErrorKind::WouldBlock => return true,
                _ => self.waiting.clear(),
            }
        }
        false
    }

    pub fn wait(&mut self) -> i32 {
        if let Some(status) = self.ended {
            return status;
        }
        let mut status = 0;
        // SAFETY: it is our child, and nobody else waits for it.
        if unsafe { libc::waitpid(self.process, &mut status, libc::WNOHANG) } != self.process {
            return -1;
        }
        self.ended = Some(status);
        status
    }

    pub fn foreground(&self) -> i32 {
        // SAFETY: a plain system call.
        unsafe { libc::tcgetpgrp(self.handle()) }.max(0)
    }
}

impl Drop for Program {
    /// As when the line of an old terminal is cut. The shell tells its children.
    fn drop(&mut self) {
        if self.ended.is_some() {
            return;
        }
        let process = self.process;
        // SAFETY: it is our child.
        unsafe { libc::kill(process, libc::SIGHUP) };
        if self.wait() == -1 {
            std::thread::spawn(move || unsafe { libc::waitpid(process, ptr::null_mut(), 0) });
        }
    }
}
