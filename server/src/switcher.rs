//! Switching between apps with Command-Tab, and between the windows of one app.
//!
//! All of it happens here, so that it also works while the shell is busy or
//! starts again. The shell only draws the row of apps, if it is on show long
//! enough to be seen.

use std::time::Duration;

use smithay::{
    backend::input::Keycode,
    input::keyboard::ModifiersState,
    reexports::{
        calloop::{
            timer::{TimeoutAction, Timer},
            RegistrationToken,
        },
        wayland_server::Resource,
    },
};

use crate::{
    keys::{chord, SHIFT},
    rules::{app, is_panel, AppKey},
    state::Larkspur,
    window::Window,
    windows::state,
};

/// How long a key is held until it goes on by itself, and how fast.
const HOLD: Duration = Duration::from_millis(400);
const REPEAT: Duration = Duration::from_millis(90);

#[derive(Default)]
pub struct Switcher {
    /// The app used last comes first.
    recent: Vec<AppKey>,
    open: Option<Open>,
    repeat: Option<(Keycode, RegistrationToken)>,
}

struct Open {
    apps: Vec<AppKey>,
    chosen: usize,
    /// The modifiers of the shortcut. It closes once one of them is let go.
    held: u32,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Step {
    Next,
    Back,
    First,
    Last,
}

/// What a key does while the row of apps is open.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum SwitchKey {
    Go(Step),
    Choose,
    Cancel,
    Quit,
    Hide,
    Nothing,
}

/// The kernel's numbers of keys.
pub mod code {
    pub const ESCAPE: u32 = 1;
    pub const TAB: u32 = 15;
    pub const ENTER: u32 = 28;
    pub const GRAVE: u32 = 41;
    pub const KEYPAD_ENTER: u32 = 96;
    pub const HOME: u32 = 102;
    pub const LEFT: u32 = 105;
    pub const RIGHT: u32 = 106;
    pub const END: u32 = 107;
}

/// What the keys above the letters type on most keyboards.
pub fn digit(key: u32) -> Option<char> {
    char::from_digit(match key { 2..=10 => key - 1, 11 => 0, _ => return None }, 10)
}

/// The key left of 1, or wherever the layout has that character.
pub fn is_window_key(key: u32, letter: Option<char>) -> bool {
    key == code::GRAVE || letter == Some('`')
}

pub fn switch_key(key: u32, letter: Option<char>, shift: bool) -> SwitchKey {
    use SwitchKey::*;
    match key {
        code::TAB if shift => Go(Step::Back),
        code::TAB | code::RIGHT => Go(Step::Next),
        code::LEFT => Go(Step::Back),
        code::HOME => Go(Step::First),
        code::END => Go(Step::Last),
        code::ENTER | code::KEYPAD_ENTER => Choose,
        code::ESCAPE => Cancel,
        _ if is_window_key(key, letter) => Go(Step::Back),
        _ => match letter {
            Some('.') => Cancel,
            Some('q') => Quit,
            Some('h') => Hide,
            _ => Nothing,
        },
    }
}

/// Where a step leads in a row. One that repeats stops at the ends.
fn step(at: usize, count: usize, step: Step, repeats: bool) -> usize {
    let last = count.saturating_sub(1);
    match step {
        Step::First => 0,
        Step::Last => last,
        Step::Next if at < last => at + 1,
        Step::Back if at > 0 => at - 1,
        _ if repeats => at,
        Step::Next => 0,
        Step::Back => last,
    }
}

/// Those used lately, the latest first, and then the others as they are.
fn arrange(recent: &[AppKey], running: &[AppKey]) -> Vec<AppKey> {
    let mut out: Vec<_> = recent.iter().filter(|key| running.contains(key)).cloned().collect();
    out.extend(running.iter().filter(|key| !recent.contains(key)).cloned());
    out
}

impl Switcher {
    pub fn is_open(&self) -> bool {
        self.open.is_some()
    }

    pub fn is_held(&self, mods: &ModifiersState) -> bool {
        self.open.as_ref().is_some_and(|open| chord(mods, 0).0 & open.held == open.held)
    }

    /// The row and the one chosen in it.
    pub fn shown(&self) -> Option<(&[AppKey], &AppKey)> {
        let open = self.open.as_ref()?;
        Some((&open.apps, open.apps.get(open.chosen)?))
    }
}

impl Larkspur {
    /// What an app calls itself. All processes with the same name are one app.
    fn id_of(&self, key: &AppKey) -> String {
        if let Some(native) = self.app_object(key) {
            return native.id.clone();
        }
        self.all_windows().find(|w| app(w).as_ref() == Some(key)).map_or(String::new(), |w| w.app_id())
    }

    /// All processes of the same app, with this one at the end. Terminals,
    /// for example, often start one for every window.
    pub fn kin(&self, key: &AppKey) -> Vec<AppKey> {
        let id = self.id_of(key);
        let mut out = Vec::new();
        if !id.is_empty() {
            let natives = self.apps.iter().filter_map(|app| Some((app.object.client()?.id(), None)));
            for other in natives.chain(self.all_windows().filter_map(app)) {
                if other != *key && !out.contains(&other) && self.id_of(&other) == id {
                    out.push(other);
                }
            }
        }
        out.push(key.clone());
        out
    }

    /// Keeps track of which app was used when. Runs after everything that may
    /// have changed it.
    pub fn note_app_in_use(&mut self) {
        let running = self.switchable_apps();
        let front = self.front_app.clone().filter(|key| running.contains(key));
        let switcher = &mut self.switcher;
        switcher.recent.retain(|key| running.contains(key));
        if let Some(front) = front.filter(|front| switcher.recent.first() != Some(front)) {
            switcher.recent.retain(|key| *key != front);
            switcher.recent.insert(0, front);
        }
        self.refresh_switcher();
    }

    /// One process for each app, the one used last.
    fn switcher_row(&self) -> Vec<AppKey> {
        let mut ids = Vec::new();
        arrange(&self.switcher.recent, &self.switchable_apps())
            .into_iter()
            .filter(|key| {
                let id = self.id_of(key);
                let is_new = id.is_empty() || !ids.contains(&id);
                ids.push(id);
                is_new
            })
            .collect()
    }

    /// Apps came or went while the row is open. The others keep their places.
    fn refresh_switcher(&mut self) {
        if !self.switcher.is_open() {
            return;
        }
        let row = self.switcher_row();
        let open = self.switcher.open.as_mut().unwrap();
        let before = open.apps[..open.chosen].iter().filter(|key| row.contains(key)).count();
        open.apps.retain(|key| row.contains(key));
        for key in row {
            if !open.apps.contains(&key) {
                open.apps.push(key);
            }
        }
        open.chosen = before.min(open.apps.len().saturating_sub(1));
        if open.apps.is_empty() {
            self.cancel_switching();
        }
    }

    /// Command-Tab was pressed for the first time.
    pub fn start_switching(&mut self, direction: Step, pressed: Keycode) {
        self.note_app_in_use();
        let apps = self.switcher_row();
        if apps.is_empty() {
            return;
        }
        self.close_menu();
        let is_in_use = self.front_app.as_ref().is_some_and(|front| self.kin(front).contains(&apps[0]));
        let chosen = match direction {
            Step::Back => apps.len() - 1,
            _ => (is_in_use as usize).min(apps.len() - 1),
        };
        let mods = self.seat.get_keyboard().unwrap().modifier_state();
        let held = chord(&mods, 0).0 & !SHIFT;
        self.switcher.open = Some(Open { apps, chosen, held });
        self.repeat_while_held(pressed, direction);
    }

    fn move_choice(&mut self, direction: Step, repeats: bool) {
        if let Some(open) = &mut self.switcher.open {
            open.chosen = step(open.chosen, open.apps.len(), direction, repeats);
        }
    }

    fn repeat_while_held(&mut self, pressed: Keycode, direction: Step) {
        self.stop_repeating(None);
        let timer = Timer::from_duration(HOLD);
        let token = self.loop_handle.insert_source(timer, move |_, _, state| {
            state.move_choice(direction, true);
            TimeoutAction::ToDuration(REPEAT)
        });
        self.switcher.repeat = token.ok().map(|token| (pressed, token));
    }

    /// The key was let go, or `None` for any key.
    pub fn stop_repeating(&mut self, released: Option<Keycode>) {
        let ends = |held: &mut (Keycode, RegistrationToken)| released.is_none_or(|key| key == held.0);
        if let Some((_, token)) = self.switcher.repeat.take_if(ends) {
            self.loop_handle.remove(token);
        }
    }

    pub fn use_switcher(&mut self, key: SwitchKey, pressed: Keycode) {
        self.stop_repeating(None);
        let chosen = self.switcher.shown().map(|(_, key)| key.clone());
        match key {
            SwitchKey::Go(direction) => {
                self.move_choice(direction, false);
                if matches!(direction, Step::Next | Step::Back) {
                    self.repeat_while_held(pressed, direction);
                }
            }
            SwitchKey::Choose => self.finish_switching(false),
            SwitchKey::Cancel => self.cancel_switching(),
            SwitchKey::Quit => {
                if let Some(key) = chosen {
                    self.quit_app(&key);
                }
            }
            SwitchKey::Hide => {
                if let Some(key) = chosen {
                    if self.hidden_apps.contains(&key) {
                        self.unhide_app(&key);
                    } else {
                        self.hide_app(&key);
                    }
                }
            }
            SwitchKey::Nothing => {}
        }
    }

    pub fn cancel_switching(&mut self) {
        self.stop_repeating(None);
        self.switcher.open = None;
    }

    /// Goes to the chosen app. As on the Mac, windows in the Dock stay there
    /// unless Option is held.
    pub fn finish_switching(&mut self, with_minimized: bool) {
        let chosen = self.switcher.shown().map(|(_, key)| key.clone());
        self.cancel_switching();
        if let Some(key) = chosen {
            self.finish_shell_menu();
            self.bring_app_forward(&key, with_minimized);
        }
    }

    /// The mouse is at an app in the row, or clicked it.
    pub fn point_switcher_at(&mut self, key: &AppKey, clicked: bool) {
        let Some(open) = &mut self.switcher.open else { return };
        let Some(index) = open.apps.iter().position(|app| app == key) else { return };
        open.chosen = index;
        if clicked {
            let option = self.seat.get_keyboard().is_some_and(|keyboard| keyboard.modifier_state().alt);
            self.finish_switching(option);
        }
    }

    /// Command-`: the next window of the app in use, in the order they were
    /// opened, so that pressing it again and again visits all of them.
    pub fn switch_window(&mut self, back: bool) {
        let Some(front) = self.front_app.clone() else { return };
        self.close_menu();
        let family = self.kin(&front);
        let mut windows: Vec<Window> = self
            .space
            .elements()
            .filter(|w| app(w).is_some_and(|key| family.contains(&key)) && !is_panel(w) && self.parent_of(w).is_none())
            .cloned()
            .collect();
        windows.sort_by_key(|w| state(w).order);
        let base = self.main_window.as_ref().and_then(|w| self.line_of(w).pop());
        let at = windows.iter().position(|w| Some(w) == base.as_ref());
        let next = match at {
            Some(_) if windows.len() < 2 => return,
            Some(at) => step(at, windows.len(), if back { Step::Back } else { Step::Next }, false),
            None => 0,
        };
        if let Some(window) = windows.get(next).cloned() {
            self.focus_window(Some(window));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steps_go_around_but_held_keys_stop() {
        assert_eq!(step(2, 3, Step::Next, false), 0);
        assert_eq!(step(2, 3, Step::Next, true), 2);
        assert_eq!(step(0, 3, Step::Back, false), 2);
        assert_eq!(step(0, 3, Step::Back, true), 0);
        assert_eq!(step(1, 3, Step::First, false), 0);
        assert_eq!(step(1, 3, Step::Last, false), 2);
        for way in [Step::Next, Step::Back, Step::First, Step::Last] {
            assert_eq!(step(0, 1, way, false), 0);
            assert_eq!(step(0, 0, way, false), 0);
        }
    }

    #[test]
    fn keys_in_the_row() {
        assert_eq!(switch_key(code::TAB, None, false), SwitchKey::Go(Step::Next));
        assert_eq!(switch_key(code::TAB, None, true), SwitchKey::Go(Step::Back));
        assert_eq!(switch_key(code::GRAVE, Some('`'), false), SwitchKey::Go(Step::Back));
        // A layout that has the character on another key.
        assert_eq!(switch_key(86, Some('`'), false), SwitchKey::Go(Step::Back));
        assert_eq!(switch_key(16, Some('q'), false), SwitchKey::Quit);
        assert_eq!(switch_key(30, Some('a'), false), SwitchKey::Nothing);
    }
}
