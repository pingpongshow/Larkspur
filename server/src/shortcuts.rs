//! Which keys do what: the rules for each app, and what the user changed.
//!
//! A shortcut is written as in the settings file, such as `cmd+shift+]` or
//! `ctrl+f3`: the modifiers, and then what the key types without them, or its
//! name. What an app gets may be several, one after the other.

use std::{cell::RefCell, collections::HashMap, path::PathBuf, rc::Rc};

use serde::Deserialize;
use smithay::input::keyboard::ModifiersState;

use crate::apps::Keys;
use crate::protocols::capture::larkspur_capture_v1::Kind as Wanted;
use crate::keys::{code, ALT, CTRL, SHIFT, SUPER};

/// A key, independent of the layout where it types something.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Name {
    Types(char),
    Code(u32),
}

/// A key with exactly these modifiers.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub struct Press {
    pub mods: u32,
    pub key: Name,
}

const NAMES: &[(&str, u32)] = &[
    ("left", code::LEFT), ("right", code::RIGHT), ("up", code::UP), ("down", code::DOWN), ("home", code::HOME),
    ("end", code::END), ("pageup", code::PAGE_UP), ("pagedown", code::PAGE_DOWN), ("return", code::ENTER),
    ("tab", code::TAB), ("escape", code::ESCAPE), ("space", code::SPACE), ("deletebackward", code::BACKSPACE),
    ("deleteforward", code::DELETE), ("f1", 59), ("f2", 60), ("f3", 61), ("f4", 62), ("f5", 63), ("f6", 64), ("f7", 65),
    ("f8", 66), ("f9", 67), ("f10", 68), ("f11", 87), ("f12", 88),
];

/// The kernel's number of a key with a name, such as `left` or `pageUp`.
pub fn code_with_name(name: &str) -> Option<u32> {
    let name = name.to_ascii_lowercase();
    NAMES.iter().find(|(known, _)| *known == name).map(|(_, code)| *code)
}

impl Press {
    pub fn parse(text: &str) -> Option<Self> {
        let text = text.trim();
        // The plus sign itself may be the key.
        let (before, key) = match text.strip_suffix('+') {
            Some(rest) => (rest.strip_suffix('+').unwrap_or(rest), "+"),
            None => text.rsplit_once('+').unwrap_or(("", text)),
        };
        let mut mods = 0;
        for part in before.split('+').filter(|part| !part.is_empty()) {
            mods |= match part.trim().to_ascii_lowercase().as_str() {
                "cmd" => SUPER,
                "ctrl" => CTRL,
                "option" => ALT,
                "shift" => SHIFT,
                _ => return None,
            };
        }
        let mut letters = key.chars();
        let key = match (letters.next(), letters.next()) {
            (Some(one), None) if one.is_ascii_graphic() => Name::Types(one.to_ascii_lowercase()),
            _ => Name::Code(code_with_name(key)?),
        };
        Some(Self { mods, key })
    }

    /// What the user pressed. `letter` is what the key types without modifiers.
    pub fn new(mods: &ModifiersState, number: u32, letter: Option<char>) -> Self {
        let held = [(mods.shift, SHIFT), (mods.ctrl, CTRL), (mods.alt, ALT), (mods.logo, SUPER)];
        let key = match letter {
            Some(letter) if !NAMES.iter().any(|(_, code)| *code == number) => Name::Types(letter.to_ascii_lowercase()),
            _ => Name::Code(number),
        };
        Self { mods: held.iter().filter(|(on, _)| *on).map(|(_, bit)| bit).sum(), key }
    }
}

type Rules = HashMap<Press, Vec<Press>>;

/// What the system does itself, whatever app is in use. The user may choose
/// other keys for it.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum System {
    SwitchApps,
    SwitchWindows,
    MenuBar,
    /// What is at the other end of the menu bar.
    StatusMenus,
    Notifications,
    ControlCenter,
    Focus,
    Dock,
    DockHiding,
    Search,
    Lock,
    LogOut,
    /// The next keyboard layout.
    Layout,
    /// A picture of the screen, into a file or only to be pasted.
    Picture(Wanted, bool),
    StopRecording,
    /// All windows side by side, those of one app, or none of them.
    Overview,
    AppWindows,
    ShowDesktop,
    PreviousSpace,
    NextSpace,
    /// Counted from 0.
    Desktop(u8),
}

const SYSTEM: &[(System, &str, &str)] = &[
    (System::SwitchApps, "switchApps", "cmd+tab"),
    (System::SwitchWindows, "switchWindows", "cmd+`"),
    (System::MenuBar, "menuBar", "ctrl+f2"),
    (System::StatusMenus, "statusMenus", "ctrl+f8"),
    (System::Notifications, "notifications", ""),
    (System::ControlCenter, "controlCenter", ""),
    (System::Focus, "focus", ""),
    (System::Dock, "dock", "ctrl+f3"),
    (System::DockHiding, "dockHiding", "cmd+option+d"),
    (System::Search, "search", "cmd+space"),
    (System::Lock, "lock", "ctrl+cmd+q"),
    (System::LogOut, "logOut", "cmd+shift+q"),
    (System::Layout, "layout", "ctrl+space"),
    (System::Picture(Wanted::Screen, false), "screenPicture", "cmd+shift+3"),
    (System::Picture(Wanted::Screen, true), "screenPictureToClipboard", "ctrl+cmd+shift+3"),
    (System::Picture(Wanted::Area, false), "areaPicture", "cmd+shift+4"),
    (System::Picture(Wanted::Area, true), "areaPictureToClipboard", "ctrl+cmd+shift+4"),
    (System::Picture(Wanted::Panel, false), "capturePanel", "cmd+shift+5"),
    (System::StopRecording, "stopRecording", "ctrl+cmd+escape"),
    (System::Overview, "overview", "ctrl+up"),
    (System::AppWindows, "appWindows", "ctrl+down"),
    (System::ShowDesktop, "showDesktop", "f11"),
    (System::PreviousSpace, "previousSpace", "ctrl+left"),
    (System::NextSpace, "nextSpace", "ctrl+right"),
    // These only exist once the user wants them.
    (System::Desktop(0), "desktop1", ""),
    (System::Desktop(1), "desktop2", ""),
    (System::Desktop(2), "desktop3", ""),
    (System::Desktop(3), "desktop4", ""),
    (System::Desktop(4), "desktop5", ""),
    (System::Desktop(5), "desktop6", ""),
    (System::Desktop(6), "desktop7", ""),
    (System::Desktop(7), "desktop8", ""),
    (System::Desktop(8), "desktop9", ""),
];

/// Programs that show another computer or a whole other world, which needs
/// every key as it is. A star stands for any ending.
const RAW: &[&str] = &[
    "remmina", "virt-viewer", "remote-viewer", "virt-manager", "qemu*", "connections", "gnome-boxes", "boxes",
    "virtualboxvm", "virtualbox machine", "vmware*", "moonlight", "xfreerdp*", "wlfreerdp*", "vncviewer", "tigervnc*",
    "krdc", "steam_app_*", "gamescope",
];
/// Editors that give Control a meaning of their own on every system.
const OWN_CONTROL: &[&str] = &["emacs", "gvim", "neovide", "goneovim"];

/// Where an app differs from what `keys::translate` does for all: first the
/// shortcut in Larkspur, then in the same app on Linux.
const APPS: &[(&[&str], &[(&str, &str)])] = &[
    (&["firefox", "firefox-esr", "librewolf", "waterfox", "zen"], &[
        ("cmd+1", "option+1"), ("cmd+2", "option+2"), ("cmd+3", "option+3"), ("cmd+4", "option+4"), ("cmd+5", "option+5"),
        ("cmd+6", "option+6"), ("cmd+7", "option+7"), ("cmd+8", "option+8"), ("cmd+9", "option+9"),
        ("cmd+y", "ctrl+h"), ("cmd+j", "ctrl+shift+y"), ("cmd+shift+h", "option+home"),
        ("cmd+option+left", "ctrl+pageUp"), ("cmd+option+right", "ctrl+pageDown"),
        ("cmd+option+i", "ctrl+shift+i"), ("cmd+option+k", "ctrl+shift+k"), ("cmd+option+c", "ctrl+shift+c"),
        ("cmd+option+e", "ctrl+shift+e"), ("cmd+option+m", "ctrl+shift+m"), ("cmd+shift+deleteBackward", "ctrl+shift+deleteForward"),
        // It remembers all of its windows only if it quits by itself.
        ("cmd+q", "ctrl+q"),
    ]),
    (&["epiphany", "falkon"], &[("cmd+q", "ctrl+q")]),
    (&["chromium", "chromium-browser", "google-chrome*", "chrome", "brave-browser*", "microsoft-edge*", "vivaldi*"], &[
        ("cmd+y", "ctrl+h"), ("cmd+shift+j", "ctrl+j"), ("cmd+shift+h", "option+home"), ("cmd+option+b", "ctrl+shift+o"),
        ("cmd+option+left", "ctrl+pageUp"), ("cmd+option+right", "ctrl+pageDown"),
        ("cmd+option+i", "ctrl+shift+i"), ("cmd+option+j", "ctrl+shift+j"), ("cmd+option+c", "ctrl+shift+c"),
        ("cmd+option+u", "ctrl+u"), ("cmd+shift+deleteBackward", "ctrl+shift+deleteForward"),
    ]),
    (&["nautilus", "nemo", "caja", "thunar", "dolphin", "pcmanfm*"], &[
        ("cmd+[", "option+left"), ("cmd+]", "option+right"), ("cmd+up", "option+up"), ("cmd+down", "return"),
        ("cmd+o", "return"), ("cmd+deleteBackward", "deleteForward"), ("cmd+i", "option+return"),
        ("cmd+shift+g", "ctrl+l"), ("cmd+shift+.", "ctrl+h"), ("cmd+shift+h", "option+home"),
    ]),
    (&["code", "code-oss", "code-url-handler", "codium", "vscodium", "cursor"], &[
        ("cmd+g", "f3"), ("cmd+shift+g", "shift+f3"), ("cmd+option+f", "ctrl+h"),
        ("cmd+option+left", "ctrl+pageUp"), ("cmd+option+right", "ctrl+pageDown"),
        ("cmd+option+up", "shift+option+up"), ("cmd+option+down", "shift+option+down"),
        ("cmd+option+[", "ctrl+shift+["), ("cmd+option+]", "ctrl+shift+]"), ("ctrl+-", "ctrl+option+-"),
    ]),
    (&["soffice*", "libreoffice*"], &[("cmd+shift+z", "ctrl+y"), ("cmd+option+f", "ctrl+h")]),
    (&["gimp*"], &[("cmd+shift+z", "ctrl+y")]),
    (&["texteditor", "gedit", "xed", "pluma", "mousepad", "kate", "kwrite"], &[("cmd+option+f", "ctrl+h")]),
];

/// Editing with Control (Emacs style), in every text field.
const CONTROL: &[(&str, &str)] = &[
    ("ctrl+a", "home"), ("ctrl+e", "end"), ("ctrl+f", "right"), ("ctrl+b", "left"), ("ctrl+n", "down"), ("ctrl+p", "up"),
    ("ctrl+shift+a", "shift+home"), ("ctrl+shift+e", "shift+end"), ("ctrl+shift+f", "shift+right"),
    ("ctrl+shift+b", "shift+left"), ("ctrl+shift+n", "shift+down"), ("ctrl+shift+p", "shift+up"),
    ("ctrl+d", "deleteForward"), ("ctrl+h", "deleteBackward"), ("ctrl+k", "shift+end deleteForward"),
];

/// The settings file, `keyboard.json`. Whatever it lacks or gets wrong keeps
/// its usual meaning.
#[derive(Deserialize, Default, Clone, PartialEq, Debug)]
#[serde(default, rename_all = "camelCase")]
struct File {
    /// What a key acts as: control, option, command, capsLock, escape or none.
    modifiers: HashMap<String, String>,
    control_edits: Option<bool>,
    /// Empty for none.
    system: HashMap<String, String>,
    apps: Vec<FileApp>,
}

#[derive(Deserialize, Default, Clone, PartialEq, Debug)]
#[serde(default)]
struct FileApp {
    /// A desktop entry, or `*` for all Linux apps.
    id: String,
    /// `raw` leaves its keys as they are, `translated` never does.
    style: String,
    keys: HashMap<String, String>,
}

/// What one app gets.
#[derive(Default, Debug)]
pub struct AppRules {
    /// The keyboard belongs to it unchanged.
    pub is_raw: bool,
    own: Rules,
    built_in: Rules,
    general: Rules,
    control: bool,
}

impl AppRules {
    /// What the user wants, which counts more than anything built in.
    pub fn chosen(&self, press: &Press) -> Option<&[Press]> {
        self.own.get(press).or_else(|| self.general.get(press)).map(Vec::as_slice)
    }
    /// What this app is known to need.
    pub fn known(&self, press: &Press) -> Option<&[Press]> {
        self.built_in.get(press).map(Vec::as_slice)
    }
    /// Whether Control edits text and clicks with the right button.
    pub fn control_is_mac(&self) -> bool {
        self.control && !self.is_raw
    }
}

pub struct Shortcuts {
    file: File,
    system: HashMap<Press, System>,
    modifiers: HashMap<u32, Option<u32>>,
    control: Rules,
    /// By the app's own name for itself.
    apps: RefCell<HashMap<String, Rc<AppRules>>>,
    /// Keys that are down, and as what.
    held: HashMap<u32, Option<u32>>,
}

/// The same app may call itself org.mozilla.firefox or Firefox.
fn short(id: &str) -> String {
    let id = id.strip_suffix(".desktop").unwrap_or(id);
    id.rsplit('.').next().unwrap_or_default().to_lowercase()
}

fn is_one_of(id: &str, list: &[&str]) -> bool {
    list.iter().any(|name| match name.strip_suffix('*') {
        Some(start) => id.starts_with(start),
        None => id == *name,
    })
}

fn rules<'a>(pairs: impl Iterator<Item = (&'a str, &'a str)>) -> Rules {
    pairs
        .filter_map(|(from, to)| {
            // An empty one does nothing; one that cannot be read is left out.
            let to = to.split_whitespace().map(Press::parse).collect::<Option<Vec<_>>>()?;
            Some((Press::parse(from)?, to))
        })
        .collect()
}

/// The keys on the left and the right for a role.
fn modifier_keys(role: &str) -> Option<[u32; 2]> {
    Some(match role {
        "control" => [29, 97],
        "option" => [56, 100],
        "command" => [125, 126],
        "capsLock" => [58, 58],
        "escape" => [1, 1],
        _ => return None,
    })
}

/// Where the choices of the user are kept.
pub fn settings_folder() -> Option<PathBuf> {
    let set = |name: &str| std::env::var_os(name).filter(|v| !v.is_empty()).map(PathBuf::from);
    set("LARKSPUR_CONFIG")
        .or_else(|| Some(set("XDG_CONFIG_HOME").or_else(|| Some(set("HOME")?.join(".config")))?.join("larkspur")))
}

fn settings_file(name: &str) -> Option<PathBuf> {
    Some(settings_folder()?.join(name).with_extension("json"))
}

/// Reads such choices. None if there are none, or they make no sense.
pub fn read_settings<T: serde::de::DeserializeOwned>(name: &str) -> Option<T> {
    let path = settings_file(name)?;
    let text = std::fs::read_to_string(&path).ok()?;
    serde_json::from_str(&text).inspect_err(|err| tracing::warn!("{}: {err}", path.display())).ok()
}

/// Keeps such choices. Whoever reads them meanwhile finds the old ones.
pub fn write_settings<T: serde::Serialize>(name: &str, value: &T) {
    let Some(path) = settings_file(name) else { return };
    let write = || -> std::io::Result<()> {
        std::fs::create_dir_all(path.parent().unwrap_or(&path))?;
        let new = path.with_extension("new");
        std::fs::write(&new, serde_json::to_vec_pretty(value)?)?;
        std::fs::rename(new, &path)
    };
    if let Err(err) = write() {
        tracing::warn!("cannot keep {}: {err}", path.display());
    }
}

impl Shortcuts {
    pub fn load() -> Self {
        Self::new(read_settings::<File>("keyboard").unwrap_or_default())
    }

    /// The file may have changed. One that cannot be read changes nothing.
    pub fn reload(&mut self) {
        let Some(file) = read_settings::<File>("keyboard").filter(|file| *file != self.file) else { return };
        let held = std::mem::take(&mut self.held);
        *self = Self { held, ..Self::new(file) };
    }

    fn new(file: File) -> Self {
        let chosen = |name: &str, usual: &str| file.system.get(name).cloned().unwrap_or(usual.into());
        let system = SYSTEM.iter().filter_map(|(what, name, usual)| Some((Press::parse(&chosen(name, usual))?, *what)));
        let mut modifiers = HashMap::new();
        for (from, to) in &file.modifiers {
            let Some(keys) = modifier_keys(from) else { continue };
            let new = modifier_keys(to);
            if new.is_none() && to != "none" {
                continue;
            }
            for side in [1, 0] {
                modifiers.insert(keys[side], new.map(|new| new[side]));
            }
        }
        Self {
            system: system.collect(),
            modifiers,
            control: rules(CONTROL.iter().copied()),
            apps: RefCell::default(),
            held: HashMap::new(),
            file,
        }
    }

    /// The key that one counts as. `None` for one that is switched off.
    pub fn stands_for(&mut self, key: u32, pressed: bool) -> Option<u32> {
        if !pressed {
            // As it was pressed, even if the settings changed since.
            return self.held.remove(&key).unwrap_or_else(|| self.modifiers.get(&key).copied().unwrap_or(Some(key)));
        }
        let new = self.modifiers.get(&key).copied().unwrap_or(Some(key));
        self.held.insert(key, new);
        new
    }

    /// What the system does for a press, and whether Shift turned it around.
    pub fn system(&self, press: &Press) -> Option<(System, bool)> {
        if let Some(what) = self.system.get(press) {
            return Some((*what, false));
        }
        let what = self.system.get(&Press { mods: press.mods & !SHIFT, ..*press }).filter(|_| press.mods & SHIFT != 0)?;
        matches!(what, System::SwitchApps | System::SwitchWindows).then_some((*what, true))
    }

    /// What an app gets in place of a press, unless `keys::translate` knows.
    pub fn known<'a>(&'a self, rules: &'a AppRules, keys: Keys, press: &Press) -> Option<&'a [Press]> {
        let edits = || rules.control_is_mac() && keys != Keys::Terminal;
        rules.known(press).or_else(|| self.control.get(press).filter(|_| edits()).map(Vec::as_slice))
    }

    pub fn app(&self, id: &str) -> Rc<AppRules> {
        if let Some(known) = self.apps.borrow().get(id) {
            return known.clone();
        }
        let name = short(id);
        let chosen = |wanted: &dyn Fn(&FileApp) -> bool| self.file.apps.iter().find(|app| wanted(app));
        let own = chosen(&|app| !app.id.is_empty() && app.id != "*" && short(&app.id) == name);
        let general = chosen(&|app| app.id == "*");
        let user = |app: Option<&FileApp>| {
            app.map(|app| rules(app.keys.iter().map(|(from, to)| (from.as_str(), to.as_str())))).unwrap_or_default()
        };
        let style = own.map_or("", |app| app.style.as_str());
        let built_in = APPS.iter().filter(|(ids, _)| is_one_of(&name, ids)).flat_map(|(_, pairs)| pairs.iter().copied());
        let made = Rc::new(AppRules {
            is_raw: style == "raw" || style != "translated" && is_one_of(&name, RAW),
            own: user(own),
            general: user(general),
            built_in: rules(built_in),
            control: self.file.control_edits.unwrap_or(true) && !is_one_of(&name, OWN_CONTROL),
        });
        // Apps choose their names, so there is no end to them.
        let mut apps = self.apps.borrow_mut();
        if apps.len() > 500 {
            apps.clear();
        }
        apps.insert(id.into(), made.clone());
        made
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn with(json: &str) -> Shortcuts {
        Shortcuts::new(serde_json::from_str(json).unwrap())
    }
    fn press(text: &str) -> Press {
        Press::parse(text).unwrap()
    }

    #[test]
    fn reads_shortcuts() {
        assert_eq!(press("cmd+Shift+]"), Press { mods: SUPER | SHIFT, key: Name::Types(']') });
        assert_eq!(press("cmd++"), Press { mods: SUPER, key: Name::Types('+') });
        assert_eq!(press("+"), Press { mods: 0, key: Name::Types('+') });
        assert_eq!(press("ctrl+f3"), Press { mods: CTRL, key: Name::Code(61) });
        assert_eq!(press("option+pageUp"), Press { mods: ALT, key: Name::Code(code::PAGE_UP) });
        for bad in ["", "cmd+", "hyper+a", "cmd+é", "cmd+nokey"] {
            assert!(Press::parse(bad).is_none_or(|p| bad == "cmd+" && p.key == Name::Types('+')), "{bad}");
        }
    }

    #[test]
    fn every_built_in_rule_can_be_read() {
        let count = |pairs: &[(&str, &str)]| assert_eq!(rules(pairs.iter().copied()).len(), pairs.len());
        APPS.iter().for_each(|(_, pairs)| count(pairs));
        count(CONTROL);
        // Those without keys wait for the user to choose some.
        assert_eq!(with("{}").system.len(), SYSTEM.iter().filter(|(.., keys)| !keys.is_empty()).count());
        assert_eq!(with(r#"{"system": {"desktop2": "ctrl+2"}}"#).system.len(), with("{}").system.len() + 1);
    }

    #[test]
    fn apps_under_any_name() {
        let s = with("{}");
        for id in ["firefox-esr", "org.mozilla.firefox"] {
            assert_eq!(s.app(id).known(&press("cmd+3")), Some(&[press("option+3")][..]), "{id}");
        }
        assert!(s.app("libreoffice-writer").known(&press("cmd+shift+z")).is_some());
        assert!(s.app("org.remmina.Remmina").is_raw && s.app("steam_app_620").is_raw && !s.app("foot").is_raw);
        assert!(!s.app("emacs").control_is_mac() && s.app("code").control_is_mac());
    }

    #[test]
    fn the_user_has_the_last_word() {
        let s = with(
            r#"{"controlEdits": false, "system": {"dock": "", "switchApps": "option+tab"}, "new": 1, "apps": [
                {"id": "firefox-esr.desktop", "keys": {"cmd+3": "f5", "cmd+e": "nonsense", "cmd+u": ""}},
                {"id": "*", "keys": {"cmd+3": "f6", "cmd+i": "f7"}}, {"id": "remmina", "style": "translated"}, {"id": "foot", "style": "raw"}]}"#,
        );
        let app = s.app("firefox-esr");
        assert_eq!(app.chosen(&press("cmd+3")), Some(&[press("f5")][..]));
        assert_eq!(app.chosen(&press("cmd+i")), Some(&[press("f7")][..]));
        assert_eq!(app.chosen(&press("cmd+u")), Some(&[][..]));
        assert_eq!(app.chosen(&press("cmd+e")), None);
        assert!(!app.control_is_mac() && !s.app("remmina").is_raw && s.app("foot").is_raw);
        assert_eq!(s.system(&press("ctrl+f3")), None);
        assert_eq!(s.system(&press("option+shift+tab")), Some((System::SwitchApps, true)));
        assert_eq!(s.system(&press("cmd+tab")), None);
        assert_eq!(s.system(&press("cmd+option+d")), Some((System::DockHiding, false)));
        assert_eq!(s.system(&press("cmd+option+shift+d")), None);
    }

    #[test]
    fn modifier_keys_change_places() {
        let mut s = with(r#"{"modifiers": {"option": "command", "command": "option", "capsLock": "none", "control": "what"}}"#);
        assert_eq!((s.stands_for(56, true), s.stands_for(126, true), s.stands_for(58, true)), (Some(125), Some(100), None));
        assert_eq!(s.stands_for(29, true), Some(29));
        // Let go of after the settings changed back.
        s.modifiers.clear();
        assert_eq!((s.stands_for(56, false), s.stands_for(58, false), s.stands_for(56, true)), (Some(125), None, Some(56)));
    }
}
