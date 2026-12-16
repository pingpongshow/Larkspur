//! Gives Linux apps Larkspur's Command-key shortcuts.
//!
//! Linux apps expect Control where Larkspur uses Command, and have other keys for
//! moving through text. The Command key of such an app arrives as Control, and
//! combinations that differ in more than that are sent as what the app expects.
//! Native apps get the keyboard unchanged.

use smithay::{
    backend::input::{KeyState, Keycode},
    desktop::PopupKind,
    input::{
        keyboard::{KeyboardTarget, KeysymHandle, ModifiersState},
        Seat,
    },
    reexports::wayland_server::{
        protocol::{wl_keyboard::KeyState as WlKeyState, wl_surface::WlSurface},
        Resource,
    },
    utils::{IsAlive, Serial, SERIAL_COUNTER},
    wayland::seat::WaylandFocus,
};
use std::borrow::Cow;

use crate::{
    apps::Keys,
    shortcuts::{code_with_name, Name, Press},
    state::Larkspur,
};

// Bits of the modifiers as xkb numbers them, the same in every layout.
pub const SHIFT: u32 = 1 << 0;
pub const CTRL: u32 = 1 << 2;
pub const ALT: u32 = 1 << 3;
pub const SUPER: u32 = 1 << 6;

/// The kernel's numbers of keys.
pub mod code {
    pub const ESCAPE: u32 = 1;
    pub const BACKSPACE: u32 = 14;
    pub const TAB: u32 = 15;
    pub const ENTER: u32 = 28;
    pub const SPACE: u32 = 57;
    pub const HOME: u32 = 102;
    pub const UP: u32 = 103;
    pub const PAGE_UP: u32 = 104;
    pub const LEFT: u32 = 105;
    pub const RIGHT: u32 = 106;
    pub const END: u32 = 107;
    pub const DOWN: u32 = 108;
    pub const PAGE_DOWN: u32 = 109;
    pub const DELETE: u32 = 111;
}

/// A key with exactly these modifiers.
pub type Chord = (u32, u32);

#[derive(Debug, PartialEq)]
pub enum Translation {
    /// Nothing special: deliver the key as usual.
    Same,
    /// Press these one after the other; the last stays down with the real key.
    Chords(Vec<Chord>),
    /// Has no equivalent, and the app would misunderstand it.
    Nothing,
    CloseWindow,
    QuitApp,
}

/// `letter` is what the key types without modifiers, in Latin script.
pub fn translate(keys: Keys, mods: &ModifiersState, code: u32, letter: Option<char>) -> Translation {
    use code::*;
    use Translation::*;
    if keys.is_raw() {
        return Same;
    }
    let shift = if mods.shift { SHIFT } else { 0 };
    let one = |mods: u32, key: u32| Chords(vec![(mods, key)]);

    if !mods.logo {
        // Option moves by words. A terminal passes it on to the shell instead.
        return match code {
            LEFT | RIGHT | BACKSPACE | DELETE if mods.alt && !mods.ctrl && keys != Keys::Terminal => {
                one(CTRL | shift, code)
            }
            _ => Same,
        };
    }
    let is_ours = letter.is_some() || matches!(code, BACKSPACE..=ENTER | SPACE | HOME..=DELETE);
    if !is_ours {
        return Same; // Other modifiers, function and media keys.
    }
    if mods.ctrl || matches!(code, TAB | SPACE) || letter == Some('`') {
        return Nothing; // Kept for the system.
    }
    if letter == Some('q') {
        return QuitApp;
    }
    if keys == Keys::Terminal {
        return match (code, letter) {
            (LEFT, _) => one(0, HOME),
            (RIGHT, _) => one(0, END),
            (_, Some('c' | 'v' | 'f' | 'n' | 't')) => one(CTRL | SHIFT, code),
            (_, Some('+' | '=' | '-' | '0')) => one(CTRL | shift, code),
            (_, Some('w')) => CloseWindow,
            _ => Nothing,
        };
    }
    let alt = if mods.alt { ALT } else { 0 };
    match (code, letter) {
        (LEFT, _) if !mods.alt => one(shift, HOME),
        (RIGHT, _) if !mods.alt => one(shift, END),
        (UP, _) if !mods.alt => one(CTRL | shift, HOME),
        (DOWN, _) if !mods.alt => one(CTRL | shift, END),
        (BACKSPACE, _) if !mods.alt && !mods.shift => Chords(vec![(SHIFT, HOME), (0, BACKSPACE)]),
        (_, Some('[')) if mods.shift => one(CTRL, PAGE_UP),
        (_, Some(']')) if mods.shift => one(CTRL, PAGE_DOWN),
        (_, Some('[')) if keys == Keys::Browser => one(ALT, LEFT),
        (_, Some(']')) if keys == Keys::Browser => one(ALT, RIGHT),
        _ => one(CTRL | shift | alt, code),
    }
}

/// What a US keyboard has on this key. Shortcuts fall back to it when the
/// user's layouts have no Latin letters at all, as with Russian alone.
fn us_letter(code: u32) -> Option<char> {
    [(2, "1234567890-="), (16, "qwertyuiop[]"), (30, "asdfghjkl;'`"), (43, "\\zxcvbnm,./")]
        .into_iter()
        .find_map(|(first, row)| row.chars().nth(code.checked_sub(first)? as usize))
}

/// The modifiers as bits, with a key.
pub fn chord(mods: &ModifiersState, code: u32) -> Chord {
    let held = [(mods.shift, SHIFT), (mods.ctrl, CTRL), (mods.alt, ALT), (mods.logo, SUPER)];
    (held.iter().filter(|(on, _)| *on).map(|(_, bit)| bit).sum(), code)
}

/// The key for a shortcut in the user's layout: a character, or a name from
/// `larkspur_app_v1.set_menu`.
pub fn code_named(data: &mut Larkspur, name: &str) -> Option<(u32, Option<char>)> {
    if let Some(code) = code_with_name(name) {
        return Some((code, None));
    }
    let wanted = name.chars().next().filter(|c| c.is_ascii_graphic() && name.len() == 1)?.to_ascii_lowercase();
    // The number block has digits and signs as well, and comes later.
    let keyboard = data.seat.get_keyboard().unwrap();
    let found = keyboard.with_xkb_state(data, |context| {
        let xkb = context.xkb().lock().unwrap();
        let active = xkb.active_layout();
        let others = xkb.layouts().filter(|l| *l != active).collect::<Vec<_>>();
        std::iter::once(active).chain(others).find_map(|layout| {
            (1..120u32).find(|code| {
                let symbols = xkb.raw_syms_for_key_in_layout((code + 8).into(), layout);
                symbols.first().and_then(|s| s.key_char()) == Some(wanted)
            })
        })
    });
    found.or_else(|| (1..60).find(|code| us_letter(*code) == Some(wanted))).map(|code| (code, Some(wanted)))
}

/// The Latin letter, digit or sign on a key, in any layout.
pub fn letter(key: &KeysymHandle<'_>) -> Option<char> {
    key.raw_latin_sym_or_raw_current_sym()
        .and_then(|sym| sym.key_char())
        .filter(char::is_ascii_graphic)
        .or_else(|| us_letter(kernel_code(key.raw_code())))
}

pub fn kernel_code(key: Keycode) -> u32 {
    key.raw().saturating_sub(8)
}

/// Keys held down in an app in place of the one really pressed.
pub struct HeldChord {
    /// The key really pressed.
    pub pressed: Keycode,
    key: u32,
    surface: WlSurface,
}

impl Larkspur {
    /// The same for keys by name, wherever they are in the user's layout.
    pub fn press_named(&mut self, pressed: Keycode, keys: &[Press], time: u32) {
        let find = |data: &mut Self, press: &Press| match press.key {
            Name::Code(code) => Some((press.mods, code)),
            Name::Types(letter) => code_named(data, &letter.to_string()).map(|(code, _)| (press.mods, code)),
        };
        let chords: Option<Vec<_>> = keys.iter().map(|press| find(self, press)).collect();
        match chords {
            Some(chords) => self.press_chords(pressed, &chords, time),
            None => tracing::debug!("no key types one of {keys:?}"),
        }
    }

    pub fn press_chords(&mut self, pressed: Keycode, chords: &[Chord], time: u32) {
        self.release_chord(time);
        let Some(surface) = self.seat.get_keyboard().and_then(|k| k.current_focus()) else { return };
        let surface = surface.0;
        let Some((last, before)) = chords.split_last() else { return };
        for (mods, key) in before {
            self.send_modifiers(&surface, *mods);
            self.send_key(&surface, *key, WlKeyState::Pressed, time);
            self.send_key(&surface, *key, WlKeyState::Released, time);
        }
        self.send_modifiers(&surface, last.0);
        self.send_key(&surface, last.1, WlKeyState::Pressed, time);
        self.held_chord = Some(HeldChord { pressed, key: last.1, surface });
    }

    /// Lets go of the replacement keys and shows the app the real modifiers.
    pub fn release_chord(&mut self, time: u32) {
        let Some(held) = self.held_chord.take() else { return };
        self.send_key(&held.surface, held.key, WlKeyState::Released, time);
        let mods = self.seat.get_keyboard().unwrap().modifier_state();
        let keys = self.keys_of(&held.surface);
        self.send_modifiers(&held.surface, as_seen_by(keys, mods).serialized.depressed);
    }

    /// Straight to the app, past an input method, which has no use for shortcuts.
    fn send_key(&self, surface: &WlSurface, key: u32, state: WlKeyState, time: u32) {
        let Some(client) = surface.client() else { return };
        for keyboard in self.seat.get_keyboard().unwrap().client_keyboards(&client) {
            keyboard.key(SERIAL_COUNTER.next_serial().into(), time, key, state);
        }
    }

    fn send_modifiers(&self, surface: &WlSurface, depressed: u32) {
        let Some(client) = surface.client() else { return };
        let handle = self.seat.get_keyboard().unwrap();
        let now = handle.modifier_state().serialized;
        for keyboard in handle.client_keyboards(&client) {
            let serial = SERIAL_COUNTER.next_serial().into();
            keyboard.modifiers(serial, depressed, now.latched, now.locked, now.layout_effective);
        }
    }
}

/// Command arrives as Control, so that Command-clicking a link works as well.
fn as_seen_by(keys: Keys, mut mods: ModifiersState) -> ModifiersState {
    if !keys.is_raw() && mods.serialized.depressed & SUPER != 0 {
        mods.serialized.depressed &= !SUPER;
        if keys != Keys::Terminal {
            mods.serialized.depressed |= CTRL;
        }
    }
    mods
}

/// A surface that has the keyboard.
#[derive(Clone, Debug, PartialEq)]
pub struct KeyFocus(pub WlSurface);

impl IsAlive for KeyFocus {
    fn alive(&self) -> bool {
        self.0.alive()
    }
}

impl WaylandFocus for KeyFocus {
    fn wl_surface(&self) -> Option<Cow<'_, WlSurface>> {
        Some(Cow::Borrowed(&self.0))
    }
}

impl From<PopupKind> for KeyFocus {
    fn from(popup: PopupKind) -> Self {
        Self(popup.wl_surface().clone())
    }
}

impl From<KeyFocus> for WlSurface {
    fn from(focus: KeyFocus) -> Self {
        focus.0
    }
}

impl KeyboardTarget<Larkspur> for KeyFocus {
    fn enter(&self, seat: &Seat<Larkspur>, data: &mut Larkspur, keys: Vec<KeysymHandle<'_>>, serial: Serial) {
        KeyboardTarget::enter(&self.0, seat, data, keys, serial);
    }

    fn leave(&self, seat: &Seat<Larkspur>, data: &mut Larkspur, serial: Serial) {
        // The app releases everything by itself when it loses the keyboard.
        data.held_chord = None;
        KeyboardTarget::leave(&self.0, seat, data, serial);
    }

    fn key(
        &self, seat: &Seat<Larkspur>, data: &mut Larkspur, key: KeysymHandle<'_>, state: KeyState,
        serial: Serial, time: u32,
    ) {
        // Pressed alone, the Windows key opens menus in some apps.
        let is_super = matches!(kernel_code(key.raw_code()), 125 | 126);
        if !is_super || data.keys_of(&self.0).is_raw() {
            KeyboardTarget::key(&self.0, seat, data, key, state, serial, time);
        }
    }

    fn modifiers(&self, seat: &Seat<Larkspur>, data: &mut Larkspur, mods: ModifiersState, serial: Serial) {
        let mods = as_seen_by(data.keys_of(&self.0), mods);
        KeyboardTarget::modifiers(&self.0, seat, data, mods, serial);
    }
}

#[cfg(test)]
mod tests {
    use super::{code::*, Translation::*, *};

    fn mods(names: &str) -> ModifiersState {
        ModifiersState {
            logo: names.contains("cmd"),
            shift: names.contains("shift"),
            alt: names.contains("option"),
            ctrl: names.contains("ctrl"),
            ..Default::default()
        }
    }
    const C: u32 = 46;

    #[test]
    fn letters() {
        let copy = |keys, held| translate(keys, &mods(held), C, Some('c'));
        assert_eq!(copy(Keys::Linux, "cmd"), Chords(vec![(CTRL, C)]));
        assert_eq!(copy(Keys::Linux, "cmd shift"), Chords(vec![(CTRL | SHIFT, C)]));
        assert_eq!(copy(Keys::Terminal, "cmd"), Chords(vec![(CTRL | SHIFT, C)]));
        assert_eq!(copy(Keys::Native, "cmd"), Same);
        assert_eq!(copy(Keys::Linux, ""), Same);
        // Control itself keeps its meaning, above all in a terminal.
        assert_eq!(copy(Keys::Terminal, "ctrl"), Same);
    }

    #[test]
    fn a_terminal_never_gets_a_control_character() {
        for (i, letter) in ('a'..='z').enumerate() {
            match translate(Keys::Terminal, &mods("cmd"), 200 + i as u32, Some(letter)) {
                Chords(chords) => assert!(chords.iter().all(|(m, _)| *m == CTRL | SHIFT), "{letter}"),
                other => assert_ne!(other, Same, "{letter}"),
            }
        }
    }

    #[test]
    fn moving_through_text() {
        let press = |held, code| translate(Keys::Linux, &mods(held), code, None);
        assert_eq!(press("cmd", LEFT), Chords(vec![(0, HOME)]));
        assert_eq!(press("cmd shift", RIGHT), Chords(vec![(SHIFT, END)]));
        assert_eq!(press("cmd", UP), Chords(vec![(CTRL, HOME)]));
        assert_eq!(press("option shift", LEFT), Chords(vec![(CTRL | SHIFT, LEFT)]));
        assert_eq!(press("cmd", BACKSPACE), Chords(vec![(SHIFT, HOME), (0, BACKSPACE)]));
        assert_eq!(press("", LEFT), Same);
    }

    #[test]
    fn modifiers_and_system_keys() {
        assert_eq!(translate(Keys::Linux, &mods("cmd shift"), 42, None), Same); // Shift itself
        assert_eq!(translate(Keys::Linux, &mods("cmd"), TAB, None), Nothing);
        assert_eq!(translate(Keys::Linux, &mods("cmd"), SPACE, None), Nothing);
        assert_eq!(translate(Keys::Linux, &mods("cmd"), 16, Some('q')), QuitApp);
    }

    #[test]
    fn us_rows() {
        for (code, letter) in [(16, 'q'), (44, 'z'), (46, 'c'), (12, '-'), (41, '`'), (26, '[')] {
            assert_eq!(us_letter(code), Some(letter));
        }
        assert_eq!(us_letter(LEFT), None);
    }
}
