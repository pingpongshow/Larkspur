//! Mice, trackpads and keyboards as the user wants them.

use serde::Deserialize;
use smithay::{
    input::keyboard::{Layout, XkbConfig},
    reexports::input::{AccelProfile, ClickMethod, Device, DeviceCapability},
};

use crate::{shortcuts::read_settings, state::Larkspur};

/// The file `pointer.json`.
#[derive(Deserialize, Default, Clone, PartialEq, Debug)]
#[serde(default)]
pub struct Pointing {
    mouse: Mouse,
    trackpad: Trackpad,
}

#[derive(Deserialize, Clone, PartialEq, Debug)]
#[serde(default, rename_all = "camelCase")]
struct Mouse {
    /// From -1 to 1.
    speed: f64,
    /// Fast movements go further than slow ones.
    accelerates: bool,
    /// What is on the screen follows the finger.
    natural_scrolling: bool,
    /// The second button is the left one.
    left_handed: bool,
}

impl Default for Mouse {
    fn default() -> Self {
        Self { speed: 0.0, accelerates: true, natural_scrolling: true, left_handed: false }
    }
}

#[derive(Deserialize, Clone, PartialEq, Debug)]
#[serde(default, rename_all = "camelCase")]
struct Trackpad {
    speed: f64,
    natural_scrolling: bool,
    tap_to_click: bool,
    /// Tap, then tap and move.
    tap_to_drag: bool,
    /// The second button: `fingers` for two of them, or `corner` for the one at
    /// the bottom right.
    secondary_click: String,
    ignored_while_typing: bool,
    /// Not used while a mouse is plugged in.
    ignored_with_mouse: bool,
}

impl Default for Trackpad {
    fn default() -> Self {
        Self {
            speed: 0.0,
            natural_scrolling: true,
            tap_to_click: true,
            tap_to_drag: true,
            secondary_click: "fingers".into(),
            ignored_while_typing: true,
            ignored_with_mouse: false,
        }
    }
}

fn is_trackpad(device: &Device) -> bool {
    device.config_tap_finger_count() > 0
}

/// What is refused is something the device does not have.
fn set_up(device: &mut Device, wanted: &Pointing) {
    use smithay::reexports::input::SendEventsMode as Send;
    let limit = |speed: f64| if speed.is_finite() { speed.clamp(-1.0, 1.0) } else { 0.0 };
    if is_trackpad(device) {
        let wanted = &wanted.trackpad;
        let _ = device.config_accel_set_speed(limit(wanted.speed));
        let _ = device.config_scroll_set_natural_scroll_enabled(wanted.natural_scrolling);
        let _ = device.config_tap_set_enabled(wanted.tap_to_click);
        let _ = device.config_tap_set_drag_enabled(wanted.tap_to_drag);
        let _ = device.config_dwt_set_enabled(wanted.ignored_while_typing);
        let method = if wanted.secondary_click == "corner" { ClickMethod::ButtonAreas } else { ClickMethod::Clickfinger };
        if device.config_click_methods().contains(&method) {
            let _ = device.config_click_set_method(method);
        }
        let mode = if wanted.ignored_with_mouse { Send::DISABLED_ON_EXTERNAL_MOUSE } else { Send::ENABLED };
        let _ = device.config_send_events_set_mode(mode);
    } else if device.has_capability(DeviceCapability::Pointer) {
        let wanted = &wanted.mouse;
        let _ = device.config_accel_set_speed(limit(wanted.speed));
        let profile = if wanted.accelerates { AccelProfile::Adaptive } else { AccelProfile::Flat };
        if device.config_accel_profiles().contains(&profile) {
            let _ = device.config_accel_set_profile(profile);
        }
        let _ = device.config_scroll_set_natural_scroll_enabled(wanted.natural_scrolling);
        let _ = device.config_left_handed_set(wanted.left_handed);
    }
}

/// What of `keyboard.json` concerns typing.
#[derive(Deserialize, Clone, PartialEq, Debug)]
#[serde(default, rename_all = "camelCase")]
pub struct Typing {
    /// Such as `us` or `de(nodeadkeys)`, at most four.
    layouts: Vec<String>,
    /// In milliseconds before a key repeats.
    repeat_delay: i32,
    /// Times a second; 0 for never.
    repeat_rate: i32,
}

impl Default for Typing {
    fn default() -> Self {
        Self { layouts: Vec::new(), repeat_delay: 400, repeat_rate: 30 }
    }
}

/// The layouts chosen for the whole computer, as Debian keeps them, unless the
/// surroundings name some, as all programs with xkb understand it.
fn system_layouts() -> Vec<String> {
    let given = |name: &str| std::env::var(name).unwrap_or_default();
    let layouts = given("XKB_DEFAULT_LAYOUT");
    if !layouts.is_empty() {
        return paired(&layouts, &given("XKB_DEFAULT_VARIANT"));
    }
    let file = std::fs::read_to_string("/etc/default/keyboard").unwrap_or_default();
    let value = |key: &str| {
        let line = file.lines().find_map(|line| line.trim().strip_prefix(key)?.strip_prefix('='));
        line.unwrap_or_default().trim_matches(['"', '\'']).to_owned()
    };
    paired(&value("XKBLAYOUT"), &value("XKBVARIANT"))
}

fn paired(layouts: &str, variants: &str) -> Vec<String> {
    let mut variants = variants.split(',');
    let layouts = layouts.split(',').filter(|layout| !layout.is_empty());
    layouts.map(|layout| match variants.next().filter(|v| !v.is_empty()) {
        Some(variant) => format!("{layout}({variant})"),
        None => layout.to_owned(),
    }).collect()
}

/// Into a layout and its variant. None if it cannot be one.
fn split(layout: &str) -> Option<(&str, &str)> {
    let (name, variant) = layout.strip_suffix(')').and_then(|l| l.split_once('(')).unwrap_or((layout, ""));
    let is_word = |word: &str| word.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-');
    (!name.is_empty() && is_word(name) && is_word(variant)).then_some((name, variant))
}

#[derive(Default)]
pub struct Devices {
    all: Vec<Device>,
    pointing: Pointing,
    typing: Option<Typing>,
    /// Those in the keymap now.
    layouts: Vec<String>,
    /// Which one is in use, as the shell was told.
    told: Option<(Vec<String>, u32)>,
}

impl Devices {
    pub fn added(&mut self, device: &mut Device) {
        set_up(device, &self.pointing);
        self.all.push(device.clone());
    }
    pub fn removed(&mut self, device: &Device) {
        self.all.retain(|other| other != device);
    }
    /// Whether a keyboard with letters is there to type on. Power buttons and
    /// the like count as keyboards too.
    pub fn has_letters(&self) -> bool {
        const KEY_A: u32 = 30;
        self.all.iter().any(|d| d.has_capability(DeviceCapability::Keyboard) && d.keyboard_has_key(KEY_A) == Ok(true))
    }
    /// For tests.
    pub fn describe(&self) -> String {
        self.all
            .iter()
            .filter(|device| device.has_capability(DeviceCapability::Pointer))
            .map(|d| format!(
                "{}: trackpad={} speed={:.2} natural={} left={} tap={:?} profile={:?}\n",
                d.name(), is_trackpad(d), d.config_accel_speed(), d.config_scroll_natural_scroll_enabled(),
                d.config_left_handed(), d.config_tap_enabled(), d.config_accel_profile(),
            ))
            .collect()
    }
    pub fn forget_told(&mut self) {
        self.told = None;
    }
}

impl Larkspur {
    pub fn reload_devices(&mut self) {
        let pointing: Pointing = read_settings("pointer").unwrap_or_default();
        if pointing != self.devices.pointing {
            self.devices.all.iter_mut().for_each(|device| set_up(device, &pointing));
            self.devices.pointing = pointing;
        }
        let typing: Typing = read_settings("keyboard").unwrap_or_default();
        if self.devices.typing.as_ref() == Some(&typing) {
            return;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        keyboard.change_repeat_info(typing.repeat_rate.clamp(0, 100), typing.repeat_delay.clamp(100, 5000));
        self.use_layouts(&typing);
        self.devices.typing = Some(typing);
    }

    fn use_layouts(&mut self, typing: &Typing) {
        let mut wanted: Vec<String> = typing.layouts.iter().filter(|l| split(l).is_some()).take(4).cloned().collect();
        if wanted.is_empty() {
            wanted = system_layouts().into_iter().filter(|l| split(l).is_some()).take(4).collect();
        }
        if wanted.is_empty() {
            wanted.push("us".into());
        }
        if wanted == self.devices.layouts {
            return;
        }
        let index = self.layout() as usize;
        let now = self.devices.layouts.get(index).cloned();
        let parts: Vec<_> = wanted.iter().filter_map(|l| split(l)).collect();
        let join = |part: fn(&(&str, &str)) -> String| parts.iter().map(part).collect::<Vec<_>>().join(",");
        let (layout, variant) = (join(|p| p.0.into()), join(|p| p.1.into()));
        let config = XkbConfig { layout: &layout, variant: &variant, ..Default::default() };
        let keyboard = self.seat.get_keyboard().unwrap();
        if let Err(err) = keyboard.set_xkb_config(self, config) {
            return tracing::warn!("cannot use the keyboard layouts {layout} {variant}: {err}");
        }
        // The one in use stays.
        let index = wanted.iter().position(|l| Some(l) == now.as_ref()).unwrap_or(0);
        self.devices.layouts = wanted;
        self.use_layout(index as u32);
    }

    fn layout(&mut self) -> u32 {
        let keyboard = self.seat.get_keyboard().unwrap();
        keyboard.with_xkb_state(self, |context| context.xkb().lock().unwrap().active_layout().0)
    }

    pub fn use_layout(&mut self, index: u32) {
        if (index as usize) < self.devices.layouts.len() {
            let keyboard = self.seat.get_keyboard().unwrap();
            keyboard.with_xkb_state(self, |mut context| context.set_layout(Layout(index)));
        }
    }

    pub fn layout_name(&mut self) -> String {
        let index = self.layout() as usize;
        self.devices.layouts.get(index).cloned().unwrap_or_default()
    }

    pub fn has_several_layouts(&self) -> bool {
        self.devices.layouts.len() > 1
    }

    pub fn next_layout(&mut self) {
        let next = (self.layout() + 1) % self.devices.layouts.len().max(1) as u32;
        self.use_layout(next);
    }

    /// Tells the shell, which shows it in the menu bar.
    pub fn tell_layout(&mut self) {
        let now = (self.devices.layouts.clone(), self.layout());
        if self.devices.told.as_ref() != Some(&now) && self.shell.layouts(&now.0, now.1) {
            self.devices.told = Some(now);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn layouts_can_have_variants() {
        assert_eq!(split("de(nodeadkeys)"), Some(("de", "nodeadkeys")));
        assert_eq!(split("us"), Some(("us", "")));
        for wrong in ["", "(x)", "us;rm", "a/b", "de(../x)"] {
            assert_eq!(split(wrong), None, "{wrong}");
        }
    }

    #[test]
    fn what_a_file_lacks_is_as_usual() {
        let read: Pointing = serde_json::from_str(r#"{"trackpad": {"tapToClick": false}}"#).unwrap();
        assert!(!read.trackpad.tap_to_click && read.trackpad.natural_scrolling && read.mouse == Mouse::default());
        let read: Typing = serde_json::from_str(r#"{"layouts": ["fr"], "system": {}}"#).unwrap();
        assert_eq!((read.layouts.len(), read.repeat_delay), (1, 400));
    }
}
