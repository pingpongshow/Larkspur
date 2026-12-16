//! What systemd's login service says about this session: that it should be
//! locked, and that the computer is about to sleep. It waits with sleeping
//! until the desktop is gone from the screen, so that nobody sees it when the
//! computer wakes up.

use std::sync::{
    atomic::{AtomicBool, Ordering},
    mpsc::{channel, Sender},
    Arc,
};

use calloop::{channel as events, LoopHandle};
use zbus::{
    blocking::{Connection, MessageIterator, Proxy},
    message::Type,
    zvariant::{OwnedFd, OwnedObjectPath},
    MatchRule,
};

use crate::state::Larkspur;

const NAME: &str = "org.freedesktop.login1";
const PATH: &str = "/org/freedesktop/login1";
const MANAGER: &str = "org.freedesktop.login1.Manager";
const SESSION: &str = "org.freedesktop.login1.Session";

pub enum News {
    Lock,
    Sleeps,
    Wakes,
}

enum Order {
    Hold,
    LetSleep,
    Locked(bool),
    Sleep,
}

pub struct Logind {
    orders: Sender<Order>,
    /// A program asked not to be taken for idle.
    keeps_awake: Arc<AtomicBool>,
}

impl Logind {
    pub fn may_sleep(&self) {
        let _ = self.orders.send(Order::LetSleep);
    }

    /// Nobody has been there for long. It stays awake if something plays or works.
    pub fn sleep(&self) {
        let _ = self.orders.send(Order::Sleep);
    }

    /// For others who want to know.
    pub fn locked(&self, is_locked: bool) {
        let _ = self.orders.send(Order::Locked(is_locked));
    }

    pub fn keeps_awake(&self) -> bool {
        self.keeps_awake.load(Ordering::Relaxed)
    }
}

pub fn start(handle: &LoopHandle<'static, Larkspur>) -> Option<Logind> {
    let (tell, news) = events::channel();
    handle
        .insert_source(news, |event, _, state: &mut Larkspur| {
            if let events::Event::Msg(news) = event {
                state.heard_from_logind(news);
            }
        })
        .ok()?;
    let (orders, received) = channel();
    let keeps_awake = Arc::new(AtomicBool::new(false));
    let (again, awake) = (orders.clone(), keeps_awake.clone());
    std::thread::spawn(move || {
        let connection = match Connection::system() {
            Ok(connection) => connection,
            Err(err) => return tracing::warn!("nobody says when the computer sleeps: {err}"),
        };
        let Ok(manager) = Proxy::new(&connection, NAME, PATH, MANAGER) else { return };
        let session = own_session(&connection, &manager);
        if session.is_none() {
            tracing::info!("not in a login session");
        }
        let listener = connection.clone();
        let own = session.clone();
        std::thread::spawn(move || {
            if let Err(err) = listen(&listener, own, &tell, &again, &awake) {
                tracing::warn!("nobody says any more when the computer sleeps: {err}");
            }
        });
        let mut held: Option<OwnedFd> = None;
        let hold = || {
            // Others show why sleep waits.
            let why = crate::language::tr("The screen is locked first");
            let told: zbus::Result<OwnedFd> = manager.call("Inhibit", &("sleep", "Larkspur", why.as_str(), "delay"));
            told.inspect_err(|err| tracing::warn!("the computer sleeps without waiting: {err}")).ok()
        };
        held = held.or_else(hold);
        while let Ok(order) = received.recv() {
            match order {
                Order::Hold => held = held.or_else(hold),
                Order::LetSleep => held = None,
                Order::Sleep => {
                    let blocked: String = manager.get_property("BlockInhibited").unwrap_or_default();
                    if blocked.split(':').any(|what| what == "idle" || what == "sleep") || sounds() {
                        tracing::debug!("it stays awake: {blocked}");
                        continue;
                    }
                    if let Err(err) = manager.call::<_, _, ()>("Suspend", &(false,)) {
                        tracing::warn!("the computer does not sleep: {err}");
                    }
                }
                Order::Locked(is_locked) => {
                    let proxy = session.as_ref().and_then(|path| Proxy::new(&connection, NAME, path.clone(), SESSION).ok());
                    if let Some(Err(err)) = proxy.map(|proxy| proxy.call::<_, _, ()>("SetLockedHint", &(is_locked,))) {
                        tracing::debug!("cannot say that the screen is locked: {err}");
                    }
                }
            }
        }
    });
    Some(Logind { orders, keeps_awake })
}

/// Whether any app plays or records, also through headphones without a wire.
fn sounds() -> bool {
    match std::process::Command::new("pw-dump").arg("--no-colors").stderr(std::process::Stdio::null()).output() {
        Ok(out) => is_running(&out.stdout),
        Err(err) => {
            tracing::warn!("nobody says whether something plays: {err}");
            false
        }
    }
}

fn is_running(dump: &[u8]) -> bool {
    let Ok(serde_json::Value::Array(all)) = serde_json::from_slice(dump) else { return false };
    all.iter().any(|object| {
        let info = &object["info"];
        let class = info["props"]["media.class"].as_str().unwrap_or_default();
        info["state"] == "running" && matches!(class, "Stream/Output/Audio" | "Stream/Input/Audio")
    })
}

#[cfg(test)]
mod tests {
    use super::is_running;

    #[test]
    fn only_what_runs_keeps_it_awake() {
        let node = |class: &str, state: &str| format!(r#"[{{"id":1}},{{"info":{{"state":"{state}","props":{{"media.class":"{class}"}}}}}}]"#);
        assert!(is_running(node("Stream/Output/Audio", "running").as_bytes()));
        assert!(is_running(node("Stream/Input/Audio", "running").as_bytes()));
        assert!(!is_running(node("Stream/Output/Audio", "idle").as_bytes()));
        assert!(!is_running(node("Audio/Sink", "running").as_bytes()));
        assert!(!is_running(b"nothing"));
    }
}

fn own_session(connection: &Connection, manager: &Proxy) -> Option<OwnedObjectPath> {
    if let Ok(id) = std::env::var("XDG_SESSION_ID") {
        return manager.call("GetSession", &(id,)).ok();
    }
    if let Ok(path) = manager.call("GetSessionByPID", &(std::process::id(),)) {
        return Some(path);
    }
    // Started by the user's own systemd, which belongs to no session.
    let user: OwnedObjectPath = manager.call("GetUserByPID", &(std::process::id(),)).ok()?;
    let user = Proxy::new(connection, NAME, user, "org.freedesktop.login1.User").ok()?;
    let (id, path): (String, OwnedObjectPath) = user.get_property("Display").ok()?;
    (!id.is_empty()).then_some(path)
}

fn listen(
    connection: &Connection, session: Option<OwnedObjectPath>, tell: &events::Sender<News>, orders: &Sender<Order>, awake: &AtomicBool,
) -> zbus::Result<()> {
    let manager = Proxy::new(connection, NAME, PATH, MANAGER)?;
    let look = || {
        let what: zbus::Result<String> = manager.get_property("BlockInhibited");
        awake.store(what.is_ok_and(|what| what.split(':').any(|what| what == "idle")), Ordering::Relaxed);
    };
    let rule = MatchRule::builder().msg_type(Type::Signal).sender(NAME)?.build();
    let messages = MessageIterator::for_match_rule(rule, connection, Some(64))?;
    look();
    for message in messages {
        let message = message?;
        let header = message.header();
        let Some(member) = header.member() else { continue };
        let is_ours = session.as_ref().is_some_and(|own| header.path().is_some_and(|path| path.as_str() == own.as_str()));
        match member.as_str() {
            // Anything that runs as the user could send "Unlock", so nobody listens to it.
            "Lock" if is_ours => {
                let _ = tell.send(News::Lock);
            }
            "PrepareForSleep" => {
                let begins: bool = message.body().deserialize()?;
                let _ = tell.send(if begins { News::Sleeps } else { News::Wakes });
                if !begins {
                    let _ = orders.send(Order::Hold);
                }
            }
            "PropertiesChanged" => look(),
            _ => {}
        }
    }
    Ok(())
}
