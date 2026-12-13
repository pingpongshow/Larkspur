//! Tells which folders have changed (inotify).

use std::{
    collections::HashMap,
    ffi::{CString, OsString},
    io,
    os::unix::ffi::{OsStrExt, OsStringExt},
    path::{Path, PathBuf},
    sync::{mpsc::Sender, Arc, Mutex},
};

pub enum Event {
    /// Something in this folder came, went or changed.
    Changed(PathBuf),
    /// So much happened that some of it was lost.
    Lost,
}

#[derive(Default)]
struct Names {
    by_number: HashMap<i32, PathBuf>,
    by_path: HashMap<PathBuf, i32>,
}

pub struct Watch {
    file: i32,
    names: Arc<Mutex<Names>>,
    /// The system has no room for more; then one must look again now and then.
    pub is_full: bool,
}

impl Watch {
    pub fn new(events: Sender<Event>) -> io::Result<Self> {
        let file = unsafe { libc::inotify_init1(libc::IN_CLOEXEC) };
        if file < 0 {
            return Err(io::Error::last_os_error());
        }
        let names = Arc::new(Mutex::new(Names::default()));
        let known = names.clone();
        std::thread::Builder::new().name("watch".into()).spawn(move || listen(file, &known, &events))?;
        Ok(Self { file, names, is_full: false })
    }

    /// Also tells the new path of a folder that was moved.
    pub fn add(&mut self, folder: &Path) {
        let Ok(path) = CString::new(folder.as_os_str().as_bytes()) else { return };
        let mask = libc::IN_CREATE | libc::IN_DELETE | libc::IN_MOVED_FROM | libc::IN_MOVED_TO | libc::IN_CLOSE_WRITE | libc::IN_ATTRIB | libc::IN_ONLYDIR
            | libc::IN_DONT_FOLLOW | libc::IN_EXCL_UNLINK;
        let number = unsafe { libc::inotify_add_watch(self.file, path.as_ptr(), mask) };
        if number < 0 {
            self.is_full |= io::Error::last_os_error().raw_os_error() == Some(libc::ENOSPC);
            return;
        }
        let mut names = self.names.lock().unwrap();
        if let Some(old) = names.by_number.insert(number, folder.to_path_buf()) {
            if old != folder && names.by_path.get(&old) == Some(&number) {
                names.by_path.remove(&old);
            }
        }
        names.by_path.insert(folder.to_path_buf(), number);
    }

    /// For a folder that is not wanted any more, with all in it.
    pub fn remove(&mut self, folder: &Path) {
        let mut names = self.names.lock().unwrap();
        let gone: Vec<(PathBuf, i32)> = names.by_path.iter().filter(|(path, _)| path.starts_with(folder)).map(|(path, number)| (path.clone(), *number)).collect();
        for (path, number) in gone {
            unsafe { libc::inotify_rm_watch(self.file, number) };
            names.by_path.remove(&path);
            names.by_number.remove(&number);
        }
    }
    pub fn count(&self) -> usize {
        self.names.lock().unwrap().by_path.len()
    }
}

fn listen(file: i32, names: &Mutex<Names>, events: &Sender<Event>) {
    let mut buffer = vec![0u64; 8192];
    loop {
        let length = unsafe { libc::read(file, buffer.as_mut_ptr().cast(), buffer.len() * 8) };
        if length <= 0 {
            if io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return;
        }
        let bytes = unsafe { std::slice::from_raw_parts(buffer.as_ptr().cast::<u8>(), length as usize) };
        let (mut at, mut last) = (0, None);
        while at + 16 <= bytes.len() {
            let number = |i: usize| u32::from_ne_bytes(bytes[at + i..at + i + 4].try_into().unwrap());
            let (folder, mask, length) = (number(0) as i32, number(4), number(12) as usize);
            let name = OsString::from_vec(bytes[at + 16..(at + 16 + length).min(bytes.len())].iter().copied().take_while(|b| *b != 0).collect());
            at += 16 + length;
            if mask & libc::IN_Q_OVERFLOW != 0 {
                if events.send(Event::Lost).is_err() {
                    return;
                }
                continue;
            }
            let mut names = names.lock().unwrap();
            if mask & libc::IN_IGNORED != 0 {
                if let Some(path) = names.by_number.remove(&folder) {
                    if names.by_path.get(&path) == Some(&folder) {
                        names.by_path.remove(&path);
                    }
                }
                continue;
            }
            // Hidden files come and go all the time. Nobody looks for them.
            if name.is_empty() || name.as_bytes()[0] == b'.' || last == Some(folder) {
                continue;
            }
            let Some(path) = names.by_number.get(&folder).cloned() else { continue };
            last = Some(folder);
            if events.send(Event::Changed(path)).is_err() {
                return;
            }
        }
    }
}
