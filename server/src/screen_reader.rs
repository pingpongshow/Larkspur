//! Lets a screen reader hear the keyboard.
//!
//! A screen reader speaks keys as they are typed and has commands of its own,
//! which work in every app and must not reach the app. Wayland rightly hides
//! the keyboard from programs, so this D-Bus service, shared with other
//! desktops, opens it to the screen reader alone.

use std::{
    collections::HashMap,
    error::Error,
    sync::{
        mpsc::{channel, Receiver, Sender},
        Arc, Mutex,
    },
    time::Duration,
};

use smithay::{
    backend::input::{KeyState, Keycode},
    input::keyboard::{keysyms, xkb, Keysym},
};
use zbus::{blocking, fdo, interface, message::Header, names::OwnedUniqueName, Connection};

use crate::state::Larkspur;

const PATH: &str = "/org/freedesktop/a11y/Manager";
const NAME: &str = "org.freedesktop.a11y.Manager";
/// Only the program that owns this name may listen. Sandboxed apps cannot.
const READER: &str = "org.gnome.Orca.KeyboardMonitor";

/// Two presses of the reader's own key within this time (ms) do what the key
/// normally does. Caps Lock is often that key.
const DOUBLE_PRESS: u32 = 400;
/// Caps Lock and Num Lock, which do not change what a shortcut does.
const LOCKS: u32 = 0b1_0010;
const CONTROL_OPTION: u32 = 0b1100;

/// What one program asked to hear.
#[derive(Default)]
struct Listener {
    watches: bool,
    grabs_all: bool,
    modifiers: Vec<u32>,
    keystrokes: Vec<(u32, u32)>,
}

#[derive(Clone, Copy)]
struct Key {
    code: u32,
    /// With the modifiers applied, and without.
    sym: u32,
    plain_sym: u32,
    modifiers: u32,
}

#[derive(Default)]
struct Listeners {
    all: HashMap<OwnedUniqueName, Listener>,
    /// Keys that are down and that apps do not know of, with who does.
    held: HashMap<u32, (u32, Vec<OwnedUniqueName>)>,
    /// The reader's own key, pressed by itself, and when.
    last_press: Option<(u32, u32)>,
}

impl Listeners {
    /// Returns who hears of this key, and whether apps should not.
    fn key(&mut self, key: Key, pressed: bool, time: u32) -> (Vec<OwnedUniqueName>, bool) {
        let mut hear: Vec<_> = self.all.iter().filter(|(_, l)| l.watches).map(|(name, _)| name.clone()).collect();
        if !pressed {
            // Whoever took the press also gets the release, whatever changed since.
            let taken = self.held.remove(&key.code);
            let grabbed = taken.is_some();
            hear.extend(taken.into_iter().flat_map(|(_, names)| names).filter(|name| self.all.contains_key(name)));
            hear.sort();
            hear.dedup();
            return (hear, grabbed);
        }

        let last_press = self.last_press.take();
        let takers: Vec<_> = self.all.iter().filter(|(_, l)| self.takes(l, key)).map(|(name, _)| name.clone()).collect();
        hear.extend(takers.iter().cloned());
        hear.sort();
        hear.dedup();
        if self.all.values().any(|l| l.modifiers.contains(&key.sym)) && !self.all.values().any(|l| l.grabs_all) {
            if last_press.is_some_and(|(code, at)| code == key.code && time.wrapping_sub(at) < DOUBLE_PRESS) {
                return (hear, false);
            }
            self.last_press = Some((key.code, time));
        }
        let grabbed = !takers.is_empty();
        if grabbed {
            self.held.insert(key.code, (key.sym, takers));
        }
        (hear, grabbed)
    }

    fn takes(&self, listener: &Listener, key: Key) -> bool {
        let is_down = |sym: &u32| self.held.values().any(|(held, _)| held == sym);
        listener.grabs_all
            || listener.modifiers.contains(&key.sym)
            || listener.modifiers.iter().any(is_down)
            || listener.keystrokes.iter().any(|(sym, modifiers)| {
                // Orca marks shortcuts with its own key by a modifier no keyboard
                // has, so modifiers unknown to us must never match.
                (*sym == key.sym || *sym == key.plain_sym) && modifiers & !LOCKS == key.modifiers & !LOCKS
            })
    }
}

struct Report {
    to: Vec<OwnedUniqueName>,
    /// As the service defines it: released, modifiers, symbol, character, key code.
    event: (bool, u32, u32, u32, u16),
}

pub struct ScreenReader {
    listeners: Arc<Mutex<Listeners>>,
    reports: Sender<Report>,
}

impl ScreenReader {
    /// Talks to D-Bus on threads of its own, so that it can never hold up the screen.
    pub fn start() -> Self {
        let listeners = Arc::new(Mutex::new(Listeners::default()));
        let (reports, queue) = channel();
        let shared = listeners.clone();
        std::thread::spawn(move || {
            if let Err(err) = serve(shared, queue) {
                tracing::warn!("screen readers cannot use the keyboard: {err}");
            }
        });
        Self { listeners, reports }
    }

    /// Key releases are not seen while another console is in front.
    pub fn forget_held_keys(&self) {
        let mut listeners = self.listeners.lock().unwrap();
        listeners.held.clear();
        listeners.last_press = None;
    }
}

impl Larkspur {
    /// Tells the screen reader of a key. Returns true if it was meant for the
    /// screen reader, and so should do nothing else.
    pub fn screen_reader_takes(&mut self, code: Keycode, key_state: KeyState, time: u32) -> bool {
        if self.screen_reader.listeners.lock().unwrap().is_idle() {
            return false;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        // The state from before the key, so that Caps Lock does not act when grabbed.
        let key = keyboard.with_xkb_state(self, |context| {
            let xkb = context.xkb().lock().unwrap();
            // SAFETY: neither reference outlives the lock.
            let (keymap, state) = unsafe { (xkb.keymap(), xkb.state()) };
            let plain = keymap.key_get_syms_by_level(code, state.key_get_layout(code), 0).first();
            Key {
                code: code.raw(),
                sym: state.key_get_one_sym(code).raw(),
                plain_sym: plain.map_or(0, |sym| sym.raw()),
                modifiers: state.serialize_mods(xkb::STATE_MODS_EFFECTIVE),
            }
        });
        // These must work even if the screen reader hangs.
        let is_way_out = matches!(key.sym, keysyms::KEY_XF86Switch_VT_1..=keysyms::KEY_XF86Switch_VT_12 | keysyms::KEY_Terminate_Server)
            || key.sym == keysyms::KEY_BackSpace && key.modifiers & CONTROL_OPTION == CONTROL_OPTION;
        let pressed = key_state == KeyState::Pressed;
        if pressed && is_way_out {
            return false;
        }
        let (to, grabbed) = self.screen_reader.listeners.lock().unwrap().key(key, pressed, time);
        if !to.is_empty() {
            let character = Keysym::new(key.sym).key_char().map_or(0, u32::from);
            let event = (!pressed, key.modifiers, key.sym, character, key.code as u16);
            let _ = self.screen_reader.reports.send(Report { to, event });
        }
        grabbed
    }
}

impl Listeners {
    fn is_idle(&self) -> bool {
        self.all.is_empty() && self.held.is_empty()
    }
}

struct KeyboardMonitor(Arc<Mutex<Listeners>>);

impl KeyboardMonitor {
    async fn change(&self, connection: &Connection, header: &Header<'_>, change: impl FnOnce(&mut Listener)) -> fdo::Result<()> {
        let denied = || fdo::Error::AccessDenied("only the screen reader may listen to the keyboard".into());
        let sender = OwnedUniqueName::from(header.sender().ok_or_else(denied)?.to_owned());
        let bus = fdo::DBusProxy::new(connection).await?;
        let reader = bus.get_name_owner(READER.try_into().unwrap()).await;
        if reader.ok().as_ref() != Some(&sender) {
            tracing::warn!("{sender} tried to listen to the keyboard and was refused");
            return Err(denied());
        }
        let mut listeners = self.0.lock().unwrap();
        if !listeners.all.contains_key(&sender) {
            tracing::info!("the screen reader {sender} listens to the keyboard");
        }
        change(listeners.all.entry(sender).or_default());
        Ok(())
    }
}

#[interface(name = "org.freedesktop.a11y.KeyboardMonitor")]
impl KeyboardMonitor {
    async fn grab_keyboard(&self, #[zbus(connection)] connection: &Connection, #[zbus(header)] header: Header<'_>) -> fdo::Result<()> {
        self.change(connection, &header, |l| l.grabs_all = true).await
    }

    async fn ungrab_keyboard(&self, #[zbus(connection)] connection: &Connection, #[zbus(header)] header: Header<'_>) -> fdo::Result<()> {
        self.change(connection, &header, |l| l.grabs_all = false).await
    }

    async fn watch_keyboard(&self, #[zbus(connection)] connection: &Connection, #[zbus(header)] header: Header<'_>) -> fdo::Result<()> {
        self.change(connection, &header, |l| l.watches = true).await
    }

    async fn unwatch_keyboard(&self, #[zbus(connection)] connection: &Connection, #[zbus(header)] header: Header<'_>) -> fdo::Result<()> {
        self.change(connection, &header, |l| l.watches = false).await
    }

    async fn set_key_grabs(
        &self,
        modifiers: Vec<u32>,
        keystrokes: Vec<(u32, u32)>,
        #[zbus(connection)] connection: &Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<()> {
        self.change(connection, &header, |l| (l.modifiers, l.keystrokes) = (modifiers, keystrokes)).await
    }

    #[zbus(signal)]
    async fn key_event(
        emitter: &zbus::object_server::SignalEmitter<'_>,
        released: bool,
        state: u32,
        keysym: u32,
        unichar: u32,
        keycode: u16,
    ) -> zbus::Result<()>;
}

fn serve(listeners: Arc<Mutex<Listeners>>, reports: Receiver<Report>) -> Result<(), Box<dyn Error>> {
    let connection = blocking::connection::Builder::session()?
        .serve_at(PATH, KeyboardMonitor(listeners.clone()))?
        .name(NAME)?
        .method_timeout(Duration::from_secs(5))
        .build()?;

    let departures = blocking::fdo::DBusProxy::new(&connection)?.receive_name_owner_changed()?;
    std::thread::spawn(move || {
        for change in departures {
            let Ok(change) = change.args() else { continue };
            if change.new_owner.is_none() {
                listeners.lock().unwrap().all.retain(|name, _| name.as_str() != change.name.as_str());
            }
        }
    });

    for Report { to, event } in reports {
        for name in to {
            connection.emit_signal(Some(name), PATH, "org.freedesktop.a11y.KeyboardMonitor", "KeyEvent", &event)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const CAPS: Key = Key { code: 66, sym: 0xffe5, plain_sym: 0xffe5, modifiers: 0 };
    const H: Key = Key { code: 43, sym: 0x68, plain_sym: 0x68, modifiers: 0 };
    const CONTROL: u32 = 4;
    const NUM_LOCK: u32 = 16;

    fn listeners(listener: Listener) -> Listeners {
        let name = OwnedUniqueName::try_from(":1.5").unwrap();
        Listeners { all: HashMap::from([(name, listener)]), ..Default::default() }
    }

    /// Whether the reader hears of the key, and whether apps do.
    fn press(l: &mut Listeners, key: Key, time: u32) -> (bool, bool) {
        let (hear, grabbed) = l.key(key, true, time);
        (!hear.is_empty(), !grabbed)
    }
    fn release(l: &mut Listeners, key: Key) -> (bool, bool) {
        let (hear, grabbed) = l.key(key, false, 0);
        (!hear.is_empty(), !grabbed)
    }

    #[test]
    fn watching_changes_nothing_for_apps() {
        let mut l = listeners(Listener { watches: true, ..Default::default() });
        assert_eq!(press(&mut l, H, 0), (true, true));
        assert_eq!(release(&mut l, H), (true, true));
    }

    #[test]
    fn keys_pressed_with_the_readers_key_are_commands() {
        let mut l = listeners(Listener { modifiers: vec![CAPS.sym], ..Default::default() });
        assert_eq!(press(&mut l, H, 0), (false, true));
        release(&mut l, H);
        assert_eq!(press(&mut l, CAPS, 1000), (true, false));
        assert_eq!(press(&mut l, H, 1100), (true, false));
        // Let go in either order, the app never sees half a key press.
        assert_eq!(release(&mut l, CAPS), (true, false));
        assert_eq!(release(&mut l, H), (true, false));
        assert_eq!(press(&mut l, H, 1300), (false, true));
    }

    #[test]
    fn a_double_press_works_as_the_key_itself() {
        let mut l = listeners(Listener { modifiers: vec![CAPS.sym], ..Default::default() });
        assert_eq!(press(&mut l, CAPS, 0), (true, false));
        release(&mut l, CAPS);
        assert_eq!(press(&mut l, CAPS, 200), (true, true));
        assert_eq!(release(&mut l, CAPS), (false, true));
        assert_eq!(press(&mut l, CAPS, 300), (true, false), "a third press starts again");
        release(&mut l, CAPS);
        assert_eq!(press(&mut l, CAPS, 2000), (true, false), "too late");
        press(&mut l, H, 2050);
        release(&mut l, H);
        release(&mut l, CAPS);
        assert_eq!(press(&mut l, CAPS, 2100), (true, false), "a command came between");
    }

    #[test]
    fn grabbed_keystrokes_ignore_the_locks() {
        let mut l = listeners(Listener { keystrokes: vec![(H.sym, CONTROL)], ..Default::default() });
        assert_eq!(press(&mut l, H, 0), (false, true));
        release(&mut l, H);
        assert_eq!(press(&mut l, Key { modifiers: CONTROL | NUM_LOCK, ..H }, 0), (true, false));
        assert_eq!(release(&mut l, H), (true, false));
    }

    #[test]
    fn shortcuts_with_the_readers_own_key_leave_the_plain_key_alone() {
        const ORCA: u32 = 1 << 8;
        let mut l = listeners(Listener { keystrokes: vec![(H.sym, ORCA)], ..Default::default() });
        assert_eq!(press(&mut l, H, 0), (false, true));
    }

    #[test]
    fn a_reader_that_goes_away_leaves_no_half_presses() {
        let mut l = listeners(Listener { grabs_all: true, ..Default::default() });
        assert_eq!(press(&mut l, H, 0), (true, false));
        l.all.clear();
        assert_eq!(release(&mut l, H), (false, false));
        assert!(l.is_idle());
        assert_eq!(press(&mut l, H, 1), (false, true));
    }
}
