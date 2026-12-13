//! Keeps the index like the disk. Names are up to date within a second or
//! so; documents are read when the computer has nothing better to do.

use std::{
    collections::{BTreeSet, HashMap, VecDeque},
    fs,
    os::unix::{ffi::OsStrExt, fs::MetadataExt},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        mpsc::{self, Receiver, RecvTimeoutError},
        Arc,
    },
    time::{Duration, Instant, SystemTime},
};

use serde::Deserialize;

use crate::{
    index::{Index, Known, Seen},
    kinds,
    power::{self, Power},
    reader,
    watch::{Event, Watch},
};

/// What the user chose, in `~/.config/larkspur/search.json`.
#[derive(Deserialize, Clone, PartialEq, Debug)]
#[serde(default)]
pub struct Choices {
    /// Folders that are never looked into.
    pub excluded: Vec<PathBuf>,
    pub contents: bool,
}
impl Default for Choices {
    fn default() -> Self { Self { excluded: Vec::new(), contents: true } }
}

/// What others may know while work goes on.
#[derive(Default)]
pub struct State {
    pub files: AtomicU64,
    pub waiting: AtomicU64,
    pub is_scanning: AtomicBool,
    /// Documents wait until there is power.
    pub is_saving: AtomicBool,
}

pub struct Crawler {
    index: Index,
    home: PathBuf,
    device: u64,
    watch: Watch,
    events: Receiver<Event>,
    choices: Choices,
    choices_file: PathBuf,
    choices_date: Option<SystemTime>,
    pub state: Arc<State>,
    on_change: Box<dyn Fn() + Send>,
}

/// Folders that programs fill, by their names.
const SKIPPED: &[&str] = &["node_modules", "__pycache__", "lost+found", "venv"];

fn look(path: &Path, name: &str) -> Option<(Seen, u64)> {
    let facts = fs::symlink_metadata(path).ok()?;
    let nanos = |seconds: i64, rest: i64| seconds.saturating_mul(1_000_000_000).saturating_add(rest);
    Some((Seen {
        name: name.to_string(), is_folder: facts.is_dir(), inode: facts.ino() as i64, size: if facts.is_dir() { 0 } else { facts.size() as i64 },
        modified: nanos(facts.mtime(), facts.mtime_nsec()), changed: nanos(facts.ctime(), facts.ctime_nsec()),
    }, facts.dev()))
}

/// The tags of a file, between commas.
fn tags(path: &Path) -> String {
    let Ok(path) = std::ffi::CString::new(path.as_os_str().as_bytes()) else { return String::new() };
    let mut buffer = [0u8; 1024];
    let length = unsafe { libc::lgetxattr(path.as_ptr(), c"user.xdg.tags".as_ptr(), buffer.as_mut_ptr().cast(), buffer.len()) };
    if length <= 0 { String::new() } else { String::from_utf8_lossy(&buffer[..length as usize]).split(',').map(str::trim).filter(|t| !t.is_empty()).collect::<Vec<_>>().join(",") }
}

impl Crawler {
    pub fn new(index: Index, home: PathBuf, choices_file: PathBuf, on_change: Box<dyn Fn() + Send>) -> std::io::Result<Self> {
        let (sender, events) = mpsc::channel();
        let mut out = Self {
            device: fs::metadata(&home)?.dev(), watch: Watch::new(sender)?, index, home, events, choices: Choices::default(), choices_file, choices_date: None,
            state: Arc::default(), on_change,
        };
        out.choices_changed();
        Ok(out)
    }

    /// Reads them if they are new.
    fn choices_changed(&mut self) -> bool {
        let date = fs::metadata(&self.choices_file).and_then(|facts| facts.modified()).ok();
        if date == self.choices_date {
            return false;
        }
        self.choices_date = date;
        let new = match fs::read(&self.choices_file) {
            Ok(text) => match serde_json::from_slice(&text) {
                Ok(new) => new,
                // Perhaps only half written yet.
                Err(_) => return false,
            },
            Err(_) => Choices::default(),
        };
        std::mem::replace(&mut self.choices, new) != self.choices
    }

    fn is_wanted(&self, folder: &Path, device: u64) -> bool {
        let name = folder.file_name().unwrap_or_default();
        device == self.device && name.as_bytes().first() != Some(&b'.') && !kinds::is_app(&name.to_string_lossy()) && !SKIPPED.iter().any(|skipped| name == *skipped) && !self.choices.excluded.iter().any(|e| e == folder)
            // What programs can make again, they mark with this.
            && !folder.join("CACHEDIR.TAG").exists()
    }

    // MARK: Names

    /// Compares folders with the index, and what is new in them all the way down.
    /// A file that is gone in one place and new in another was moved.
    pub fn sync(&mut self, folders: impl IntoIterator<Item = PathBuf>, goes_down: bool) -> rusqlite::Result<bool> {
        let mut queue: VecDeque<(PathBuf, bool)> = folders.into_iter().map(|folder| (folder, goes_down)).collect();
        let mut gone: HashMap<i64, Known> = HashMap::new();
        let mut new: Vec<(PathBuf, Seen)> = Vec::new();
        let mut has_changed = false;
        while !queue.is_empty() || !new.is_empty() {
            // Others can ask in between.
            let start = Instant::now();
            let (mut folders, mut added) = (Vec::new(), Vec::new());
            while let Some((folder, goes_down)) = queue.pop_front() {
                let found = self.compare(&folder, goes_down)?;
                folders.extend(found.folders);
                gone.extend(found.gone.into_iter().map(|known| (known.seen.inode, known)));
                added.extend(found.new.into_iter().map(|seen| (folder.clone(), seen)));
                has_changed |= !found.changed.is_empty();
                let changed = found.changed;
                self.index.in_one_go(|index| changed.iter().try_for_each(|(known, seen)| index.update(known, seen, &tags(&folder.join(&seen.name)))))?;
                if start.elapsed() > Duration::from_millis(200) {
                    break;
                }
            }
            new.extend(added);
            queue.extend(folders.into_iter().map(|folder| (folder, true)));
            // Where something went is only certain once all places were looked at,
            // but new folders must be known before one can look into them.
            let is_last = queue.is_empty();
            if new.is_empty() || !is_last && new.len() < 2000 {
                continue;
            }
            has_changed = true;
            let mut moved = Vec::new();
            let batch = std::mem::take(&mut new);
            let mut found = Vec::new();
            self.index.in_one_go(|index| {
                for (folder, seen) in &batch {
                    let (parent, path) = (folder.to_string_lossy(), folder.join(&seen.name));
                    let known = gone.get(&seen.inode).filter(|known| {
                        let old = &known.seen;
                        old.is_folder == seen.is_folder && (seen.is_folder || old.size == seen.size && old.modified == seen.modified)
                    });
                    if let Some(known) = known {
                        index.rename(known.id, &parent, seen, &tags(&path))?;
                        gone.remove(&seen.inode);
                        if seen.is_folder {
                            moved.push(path);
                        }
                    } else {
                        // Two events may have told of the same file.
                        if index.add(&parent, seen, &tags(&path)).is_ok() && seen.is_folder {
                            found.push(path);
                        }
                    }
                }
                Ok(())
            })?;
            for path in moved {
                self.watch.add(&path);
                for below in self.index.folders_below(&path.to_string_lossy())? {
                    self.watch.add(Path::new(&below));
                }
                // Something may have changed in it at the same time.
                queue.push_back((path, true));
            }
            for path in found {
                if fs::symlink_metadata(&path).is_ok_and(|facts| self.is_wanted(&path, facts.dev())) {
                    queue.push_back((path, true));
                }
            }
        }
        if !gone.is_empty() {
            has_changed = true;
            for known in gone.values().filter(|known| known.seen.is_folder) {
                if let Some(path) = self.index.path(known.id)? {
                    self.watch.remove(Path::new(&path));
                }
            }
            self.index.in_one_go(|index| gone.values().try_for_each(|known| index.remove(known.id)))?;
        }
        Ok(has_changed)
    }

    fn compare(&mut self, folder: &Path, goes_down: bool) -> rusqlite::Result<Difference> {
        let mut out = Difference::default();
        // First, so that nothing is missed that comes while it is read.
        self.watch.add(folder);
        let mut known: HashMap<String, Known> = self.index.children(&folder.to_string_lossy())?.into_iter().map(|known| (known.seen.name.clone(), known)).collect();
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            // Names that are no text cannot be typed either.
            let Ok(name) = entry.file_name().into_string() else { continue };
            if name.starts_with('.') {
                continue;
            }
            let path = folder.join(&name);
            let Some((seen, device)) = look(&path, &name) else { continue };
            let is_wanted = seen.is_folder && self.is_wanted(&path, device);
            match known.remove(&name) {
                Some(old) if old.seen.is_folder == seen.is_folder && (!seen.is_folder || old.seen.inode == seen.inode) => {
                    if old.seen != seen {
                        out.changed.push((old, seen));
                    }
                    if is_wanted && goes_down {
                        out.folders.push(path);
                    } else if seen_folder_is_unwanted(is_wanted, &path) && !self.index.children(&path.to_string_lossy())?.is_empty() {
                        // Excluded since.
                        self.watch.remove(&path);
                        self.index.in_one_go(|index| index.remove_below(&path.to_string_lossy()))?;
                    }
                }
                Some(old) => {
                    out.gone.push(old);
                    out.new.push(seen);
                }
                None => out.new.push(seen),
            }
        }
        out.gone.extend(known.into_values());
        Ok(out)
    }

    pub fn scan(&mut self) -> rusqlite::Result<()> {
        let start = Instant::now();
        self.state.is_scanning.store(true, Ordering::Relaxed);
        self.sync([self.home.clone()], true)?;
        self.state.is_scanning.store(false, Ordering::Relaxed);
        self.tell()?;
        tracing::info!("looked through {} files in {:.1} s, watching {} folders", self.state.files.load(Ordering::Relaxed), start.elapsed().as_secs_f64(), self.watch.count());
        Ok(())
    }
    fn tell(&self) -> rusqlite::Result<()> {
        let (files, waiting) = self.index.count()?;
        self.state.files.store(files, Ordering::Relaxed);
        self.state.waiting.store(waiting, Ordering::Relaxed);
        (self.on_change)();
        Ok(())
    }

    // MARK: Going on for ever

    pub fn run(mut self) -> rusqlite::Result<()> {
        power::stay_in_the_background();
        self.scan()?;
        let (texts, read) = mpsc::channel::<(i64, i64, Option<String>)>();
        let (orders, work) = mpsc::channel::<(i64, i64, PathBuf)>();
        std::thread::Builder::new().name("reader".into()).spawn(move || {
            power::stay_in_the_background();
            for (id, modified, path) in work {
                if texts.send((id, modified, reader::read(&path))).is_err() {
                    return;
                }
            }
        }).expect("a thread for reading");

        let mut dirty: BTreeSet<PathBuf> = BTreeSet::new();
        let (mut first, mut last) = (Instant::now(), Instant::now());
        let (mut is_reading, mut began, mut next_read) = (false, Instant::now(), Instant::now());
        let (mut looked, mut told, mut unsaid) = (Instant::now(), Instant::now(), false);
        let mut untidy = 0;
        loop {
            // Asleep for long if there is nothing to do.
            let pause = if !dirty.is_empty() || is_reading { 50 } else if self.may_read() && self.state.waiting.load(Ordering::Relaxed) > 0 {
                next_read.saturating_duration_since(Instant::now()).as_millis().clamp(1, 5000) as u64
            } else { 5000 };
            match self.events.recv_timeout(Duration::from_millis(pause)) {
                Ok(Event::Changed(folder)) => {
                    if dirty.is_empty() {
                        first = Instant::now();
                    }
                    last = Instant::now();
                    dirty.insert(folder);
                }
                Ok(Event::Lost) => self.scan()?,
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return Ok(()),
            }
            // Changes come in crowds. Wait for a pause, but not for ever.
            if !dirty.is_empty() && (last.elapsed() > Duration::from_millis(200) || first.elapsed() > Duration::from_secs(2)) {
                let folders: Vec<PathBuf> = std::mem::take(&mut dirty).into_iter().filter(|folder| folder.exists()).collect();
                unsaid |= self.sync(folders, false)?;
            }
            if let Ok((id, modified, text)) = read.try_recv() {
                (is_reading, unsaid) = (false, true);
                self.index.in_one_go(|index| index.set_text(id, modified, text.as_deref()))?;
                untidy += 1;
                next_read = Instant::now() + match power::now() {
                    Power::Plugged => Duration::ZERO,
                    // One part work to twenty parts rest, so that the battery hardly notices.
                    Power::Battery(_) => (began.elapsed() * 20).max(Duration::from_secs(1)),
                };
            }
            if !is_reading && dirty.is_empty() && next_read <= Instant::now() && self.may_read() {
                if let Some((id, path, modified)) = self.index.next_waiting()? {
                    (is_reading, began) = (true, Instant::now());
                    let _ = orders.send((id, modified, path.into()));
                } else if untidy > 0 {
                    untidy = 0;
                    self.index.tidy()?;
                }
            }
            if unsaid && told.elapsed() > Duration::from_secs(1) {
                (told, unsaid) = (Instant::now(), false);
                self.tell()?;
            }
            if looked.elapsed() > Duration::from_secs(5) {
                looked = Instant::now();
                let had_contents = self.choices.contents;
                if self.choices_changed() {
                    if had_contents && !self.choices.contents {
                        self.index.forget_texts()?;
                    } else if !had_contents && self.choices.contents {
                        self.index.read_all_again()?;
                    }
                    self.scan()?;
                }
            }
            if self.watch.is_full && told.elapsed() > Duration::from_secs(if power::now() == Power::Plugged { 900 } else { 3600 }) {
                told = Instant::now();
                self.scan()?;
            }
        }
    }
    fn may_read(&self) -> bool {
        let has_power = !matches!(power::now(), Power::Battery(full) if full < 30);
        self.state.is_saving.store(!has_power, Ordering::Relaxed);
        self.choices.contents && has_power
    }
}

fn seen_folder_is_unwanted(is_wanted: bool, path: &Path) -> bool { !is_wanted && path.is_dir() && !path.is_symlink() }

#[derive(Default)]
struct Difference {
    changed: Vec<(Known, Seen)>,
    new: Vec<Seen>,
    gone: Vec<Known>,
    /// To look into next.
    folders: Vec<PathBuf>,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::index::{self, Question};

    struct Bench { folder: PathBuf, crawler: Crawler }
    impl Bench {
        fn new(name: &str) -> Self {
            let folder = std::env::temp_dir().join(format!("larkspur-search-{name}-{}", std::process::id()));
            let _ = fs::remove_dir_all(&folder);
            fs::create_dir_all(folder.join("home/Documents/Letters")).unwrap();
            fs::write(folder.join("home/Documents/Letters/To Anna.txt"), "Dear Anna, the parcel came.").unwrap();
            fs::write(folder.join("home/Documents/taxReport2026.csv"), "income,outgo").unwrap();
            fs::create_dir_all(folder.join("home/.hidden")).unwrap();
            fs::write(folder.join("home/.hidden/secret.txt"), "x").unwrap();
            let index = index::open(&folder.join("index.db")).unwrap();
            let crawler = Crawler::new(index, folder.join("home"), folder.join("search.json"), Box::new(|| {})).unwrap();
            let mut out = Self { folder, crawler };
            out.scan();
            out
        }
        fn scan(&mut self) { self.crawler.scan().unwrap() }
        fn home(&self, path: &str) -> PathBuf { self.folder.join("home").join(path) }
        fn read(&mut self) {
            while let Some((id, path, modified)) = self.crawler.index.next_waiting().unwrap() {
                let text = reader::read(Path::new(&path));
                self.crawler.index.set_text(id, modified, text.as_deref()).unwrap();
            }
        }
        fn ask(&self, question: Question) -> Vec<String> {
            let home = self.folder.join("home").display().to_string() + "/";
            self.crawler.index.find(&Question { limit: 100, ..question }, 1_800_000_000).unwrap().into_iter().map(|f| f.path.replace(&home, "")).collect()
        }
        fn names(&self, text: &str) -> Vec<String> { self.ask(Question { text: text.into(), ..Default::default() }) }
        fn texts(&self, text: &str) -> Vec<String> { self.ask(Question { text: text.into(), contents: true, ..Default::default() }) }
    }
    impl Drop for Bench { fn drop(&mut self) { let _ = fs::remove_dir_all(&self.folder); } }

    #[test]
    fn finding() {
        let mut b = Bench::new("finding");
        assert_eq!(b.names("anna"), ["Documents/Letters/To Anna.txt"]);
        assert_eq!(b.names("an to"), ["Documents/Letters/To Anna.txt"]);
        assert_eq!(b.names("report"), ["Documents/taxReport2026.csv"]);
        assert!(b.names("secret").is_empty() && b.names("").is_empty() && b.names("\"").is_empty());
        assert!(b.texts("parcel").is_empty());
        b.read();
        assert_eq!(b.texts("parcel"), ["Documents/Letters/To Anna.txt"]);
        assert_eq!(b.texts("anna came"), ["Documents/Letters/To Anna.txt"]);
        assert_eq!(b.names("parcel"), [] as [&str; 0]);
        assert_eq!(b.ask(Question { kinds: vec![Kind::Folder], ..Default::default() }).len(), 2);
        assert_eq!(b.ask(Question { text: "a".into(), folder: Some(b.home("Documents/Letters").display().to_string()), ..Default::default() }), ["Documents/Letters/To Anna.txt"]);
    }
    use crate::kinds::Kind;

    #[test]
    fn changes() {
        let mut b = Bench::new("changes");
        b.read();
        // Moved and renamed with its folder: the text is still known.
        fs::rename(b.home("Documents/Letters"), b.home("Post")).unwrap();
        b.scan();
        assert_eq!(b.texts("parcel"), ["Post/To Anna.txt"]);
        assert_eq!(b.names("letters"), [] as [&str; 0]);
        fs::rename(b.home("Post/To Anna.txt"), b.home("Documents/To Ben.txt")).unwrap();
        b.scan();
        assert_eq!(b.texts("parcel"), ["Documents/To Ben.txt"]);
        assert!(b.crawler.index.next_waiting().unwrap().is_none());
        // Written anew in the way editors do it.
        fs::write(b.home("Documents/.new"), "Nothing came after all.").unwrap();
        fs::rename(b.home("Documents/.new"), b.home("Documents/To Ben.txt")).unwrap();
        b.scan();
        b.read();
        assert!(b.texts("parcel").is_empty());
        assert_eq!(b.texts("nothing"), ["Documents/To Ben.txt"]);
        fs::remove_dir_all(b.home("Documents")).unwrap();
        b.scan();
        assert!(b.texts("nothing").is_empty() && b.names("report").is_empty());
        assert_eq!(b.crawler.index.count().unwrap(), (1, 0));
    }

    #[test]
    fn what_is_left_out() {
        let mut b = Bench::new("left-out");
        fs::create_dir_all(b.home("code/node_modules/thing")).unwrap();
        fs::create_dir_all(b.home("code/target/debug")).unwrap();
        fs::write(b.home("code/target/CACHEDIR.TAG"), "").unwrap();
        b.scan();
        assert!(b.names("thing").is_empty() && b.names("debug").is_empty());
        assert_eq!(b.names("code"), ["code"]);
        fs::write(b.folder.join("search.json"), format!("{{\"excluded\": [\"{}\"]}}", b.home("Documents").display())).unwrap();
        assert!(b.crawler.choices_changed());
        b.scan();
        assert_eq!(b.names("anna"), [] as [&str; 0]);
        assert_eq!(b.names("documents"), ["Documents"]);
        fs::remove_file(b.folder.join("search.json")).unwrap();
        assert!(b.crawler.choices_changed());
        b.scan();
        assert_eq!(b.names("anna"), ["Documents/Letters/To Anna.txt"]);
    }

    #[test]
    fn swapped_and_used() {
        let mut b = Bench::new("swapped");
        fs::write(b.home("one.txt"), "first").unwrap();
        fs::write(b.home("two.txt"), "second").unwrap();
        b.scan();
        b.read();
        fs::rename(b.home("one.txt"), b.home("three")).unwrap();
        fs::rename(b.home("two.txt"), b.home("one.txt")).unwrap();
        fs::rename(b.home("three"), b.home("two.txt")).unwrap();
        b.scan();
        b.read();
        assert_eq!(b.texts("second"), ["one.txt"]);
        assert_eq!(b.texts("first"), ["two.txt"]);
        b.crawler.index.was_used(&b.home("two.txt").display().to_string(), 1_800_000_000).unwrap();
        assert_eq!(b.names("t")[0], "two.txt");
    }
}
