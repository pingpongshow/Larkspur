//! Larkspur's search service: knows the names and the words of all files in
//! the home folder, and answers over D-Bus as `org.larkspur.Search`.

mod crawl;
mod index;
mod kinds;
mod power;
mod reader;
mod watch;
mod words;

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::{SystemTime, UNIX_EPOCH},
};

use index::{Index, Question};
use zbus::{fdo, interface, object_server::SignalEmitter, zvariant::{OwnedValue, Value}};

struct Search {
    /// Two, so that a slow question does not hold up the next one.
    readers: Vec<Arc<Reader>>,
    next: AtomicU64,
    state: Arc<crawl::State>,
}
struct Reader {
    index: Mutex<Index>,
    stop: rusqlite::InterruptHandle,
    /// The question that counts for each asker; older ones need no answer.
    turn: AtomicU64,
}

/// Path, name, kind, size, time of change, how well it fits, and whether it was found by its text.
type Answer = Vec<(String, String, String, i64, i64, f64, bool)>;

fn now() -> i64 { SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64) }
fn failed(error: impl std::fmt::Display) -> fdo::Error { fdo::Error::Failed(error.to_string()) }

#[interface(name = "org.larkspur.Search")]
impl Search {
    /// Options: `folder` (s), `kinds` (as), `tag` (s), `contents` (b), `limit` (u),
    /// and `live` (b) for typing, where a newer question takes the place of an older one.
    async fn find(&self, text: String, options: HashMap<String, OwnedValue>) -> fdo::Result<Answer> {
        let get = |name: &str| options.get(name);
        let word = |name: &str| get(name).and_then(|v| <&str>::try_from(v).ok()).map(String::from);
        let flag = |name: &str| get(name).and_then(|v| bool::try_from(v).ok()).unwrap_or(false);
        let kinds = match get("kinds").map(|v| &**v) {
            Some(Value::Array(list)) => list.iter().filter_map(|v| <&str>::try_from(v).ok()).filter_map(kinds::Kind::named).collect(),
            _ => Vec::new(),
        };
        let question = Question {
            text, kinds, folder: word("folder"), tag: word("tag"), contents: flag("contents"),
            limit: get("limit").and_then(|v| u32::try_from(v).ok()).unwrap_or(200) as usize,
        };
        let is_live = flag("live");
        let reader = self.readers[usize::from(is_live)].clone();
        let turn = self.next.fetch_add(1, Ordering::SeqCst) + 1;
        if is_live {
            reader.turn.store(turn, Ordering::SeqCst);
            reader.stop.interrupt();
        }
        blocking::unblock(move || {
            let index = reader.index.lock().unwrap_or_else(|e| e.into_inner());
            if is_live && reader.turn.load(Ordering::SeqCst) != turn {
                return Err(fdo::Error::Failed("overtaken".into()));
            }
            let found = index.find(&question, now()).map_err(failed)?;
            Ok(found.into_iter().map(|f| (f.path, f.name, f.kind.name().to_string(), f.size, f.modified, f.score, f.in_text)).collect())
        }).await
    }

    /// Someone opened a file that was found. It comes sooner from then on.
    async fn used(&self, path: String) -> fdo::Result<()> {
        let reader = self.readers[0].clone();
        blocking::unblock(move || reader.index.lock().unwrap_or_else(|e| e.into_inner()).was_used(&path, now()).map_err(failed)).await
    }

    /// How many files are known, how many documents still wait to be read, and
    /// whether names are being gathered or documents wait for power.
    fn status(&self) -> (u64, u64, bool, bool) {
        let s = &self.state;
        (s.files.load(Ordering::Relaxed), s.waiting.load(Ordering::Relaxed), s.is_scanning.load(Ordering::Relaxed), s.is_saving.load(Ordering::Relaxed))
    }

    /// Files came, went or were read. At most once a second.
    #[zbus(signal)]
    async fn changed(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;
}

fn folder(variable: &str, usual: &str) -> PathBuf {
    let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_else(|| "/".into()));
    std::env::var_os(variable).filter(|v| !v.is_empty()).map_or_else(|| home.join(usual), PathBuf::from)
}

/// Two would spoil each other's index. One that is just ending gets a moment.
/// The lock goes with the file, also after a crash.
fn only_one(cache: &std::path::Path) -> std::io::Result<Option<std::fs::File>> {
    use std::os::fd::AsRawFd;
    let file = std::fs::OpenOptions::new().create(true).truncate(false).write(true).open(cache.join("lock"))?;
    for _ in 0..30 {
        if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0 {
            return Ok(Some(file));
        }
        std::thread::sleep(std::time::Duration::from_millis(100));
    }
    Ok(None)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    if reader::run_if_asked() {
        return Ok(());
    }
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .with_writer(std::io::stderr)
        .init();
    // What is in here tells a lot about the user.
    unsafe { libc::umask(0o077) };
    let cache = folder("XDG_CACHE_HOME", ".cache").join("larkspur/search");
    std::fs::create_dir_all(&cache)?;
    let Some(_alone) = only_one(&cache)? else {
        tracing::info!("another one is already at work");
        return Ok(());
    };
    let file = cache.join("index.db");
    let index = index::open(&file)?;
    let readers = (0..2).map(|_| -> rusqlite::Result<_> {
        let index = index::attach(&file)?;
        Ok(Arc::new(Reader { stop: index.interrupt(), index: Mutex::new(index), turn: AtomicU64::new(0) }))
    }).collect::<Result<Vec<_>, _>>()?;

    let (said, changes) = std::sync::mpsc::channel();
    let home = std::fs::canonicalize(folder("HOME", ""))?;
    let crawler = crawl::Crawler::new(index, home, folder("XDG_CONFIG_HOME", ".config").join("larkspur/search.json"), Box::new(move || { let _ = said.send(()); }))?;
    let search = Search { readers, next: AtomicU64::new(0), state: crawler.state.clone() };
    let connection = zbus::blocking::connection::Builder::session()?
        .serve_at("/org/larkspur/Search", search)?
        .name("org.larkspur.Search")?
        .allow_name_replacements(false)
        .replace_existing_names(false)
        .build()?;
    let service = connection.object_server().interface::<_, Search>("/org/larkspur/Search")?;
    std::thread::spawn(move || {
        for () in changes {
            let _ = zbus::block_on(Search::changed(service.signal_emitter()));
        }
    });
    crawler.run()?;
    Ok(())
}
