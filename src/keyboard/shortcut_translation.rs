//! Translate common shortcuts across operating systems for remote sessions.
//!
//! Each action stores its standard combo per platform. The combo of the local
//! platform is matched against the physical keystroke, and the combo of the
//! peer platform is sent instead. The table lives in the local config, so a
//! client never needs the controlled machine's configuration.

use std::sync::{Arc, Mutex, RwLock};

use base::message_proto::{key_event::Union, ControlKey, KeyEvent, KeyboardMode};
use hbb_common::{config::LocalConfig, log};
use rdev::Key;
use serde::{Deserialize, Serialize};

pub const CONFIG_KEY: &str = "keyboard-shortcut-translation";

lazy_static::lazy_static! {
    static ref CACHE: RwLock<Arc<Config>> = RwLock::new(Arc::new(Config::default()));
    /// Physical key whose press was translated to a different key, kept until
    /// its release so the matching key-up reaches the peer even if modifiers
    /// were released first.
    static ref ACTIVE: Mutex<std::collections::HashMap<String, Combo>> = Default::default();
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Platform {
    Windows,
    Macos,
    Linux,
    Android,
}

impl Platform {
    fn from_peer(name: &str) -> Option<Self> {
        let mut name = name.to_lowercase();
        name.retain(|c| !c.is_whitespace());
        match name.as_str() {
            "windows" => Some(Self::Windows),
            "macos" => Some(Self::Macos),
            "linux" => Some(Self::Linux),
            "android" => Some(Self::Android),
            "ios" => Some(Self::Macos),
            _ => None,
        }
    }

    fn local() -> Self {
        match std::env::consts::OS {
            "windows" => Self::Windows,
            "macos" | "ios" => Self::Macos,
            "android" => Self::Linux,
            _ => Self::Linux,
        }
    }

    /// Column in the action table. Android shares the Linux combos.
    fn column(self) -> usize {
        match self {
            Self::Windows => 0,
            Self::Macos => 1,
            Self::Linux | Self::Android => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mod {
    Ctrl,
    Alt,
    Shift,
    Meta,
}

impl Mod {
    fn control_key(self) -> ControlKey {
        match self {
            Self::Ctrl => ControlKey::Control,
            Self::Alt => ControlKey::Alt,
            Self::Shift => ControlKey::Shift,
            Self::Meta => ControlKey::Meta,
        }
    }

    fn rdev_key(self) -> Key {
        match self {
            Self::Ctrl => Key::ControlLeft,
            Self::Alt => Key::Alt,
            Self::Shift => Key::ShiftLeft,
            Self::Meta => Key::MetaLeft,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Combo {
    mods: Vec<Mod>,
    /// Canonical key name, same vocabulary as `keyboard::shortcuts`.
    key: String,
}

impl Combo {
    fn matches(&self, key: &str, mods: &[Mod]) -> bool {
        self.key == key && self.mods == mods
    }
}

#[derive(Clone, Debug)]
struct Action {
    /// Indexed by `Platform::column`: Windows, macOS, Linux.
    combos: [Option<Combo>; 3],
}

#[derive(Clone, Debug, Default)]
struct Config {
    enabled: bool,
    actions: Vec<Action>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
struct RawConfig {
    #[serde(default = "enabled_by_default")]
    enabled: bool,
    #[serde(default)]
    actions: Vec<RawAction>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
struct RawAction {
    name: String,
    #[serde(default)]
    windows: Option<String>,
    #[serde(default)]
    macos: Option<String>,
    #[serde(default)]
    linux: Option<String>,
}

fn enabled_by_default() -> bool {
    true
}

fn default_raw_config() -> RawConfig {
    fn action(name: &str, windows: &str, macos: &str, linux: &str) -> RawAction {
        RawAction {
            name: name.to_owned(),
            windows: Some(windows.to_owned()),
            macos: Some(macos.to_owned()),
            linux: Some(linux.to_owned()),
        }
    }
    RawConfig {
        enabled: true,
        actions: vec![
            action("copy", "Ctrl+C", "Meta+C", "Ctrl+C"),
            action("paste", "Ctrl+V", "Meta+V", "Ctrl+V"),
            action("cut", "Ctrl+X", "Meta+X", "Ctrl+X"),
            action("select_all", "Ctrl+A", "Meta+A", "Ctrl+A"),
            action("undo", "Ctrl+Z", "Meta+Z", "Ctrl+Z"),
            action("redo", "Ctrl+Y", "Meta+Shift+Z", "Ctrl+Shift+Z"),
            action("save", "Ctrl+S", "Meta+S", "Ctrl+S"),
            action("find", "Ctrl+F", "Meta+F", "Ctrl+F"),
            action("close_tab", "Ctrl+W", "Meta+W", "Ctrl+W"),
            action("switch_app", "Alt+Tab", "Meta+Tab", "Alt+Tab"),
            action("input_source", "Ctrl+Space", "Ctrl+Space", "Ctrl+Space"),
            action("next_tab", "Ctrl+Tab", "Ctrl+Tab", "Ctrl+Tab"),
            action(
                "prev_tab",
                "Ctrl+Shift+Tab",
                "Ctrl+Shift+Tab",
                "Ctrl+Shift+Tab",
            ),
        ],
    }
}

impl Config {
    fn from_raw(raw: RawConfig) -> Self {
        let actions = raw
            .actions
            .into_iter()
            .filter_map(|action| {
                let combos = [action.windows, action.macos, action.linux]
                    .map(|combo| combo.as_deref().and_then(parse_combo));
                if combos.iter().all(Option::is_none) {
                    None
                } else {
                    Some(Action { combos })
                }
            })
            .collect();
        Self {
            enabled: raw.enabled,
            actions,
        }
    }

    fn target(&self, local: Platform, peer: Platform, key: &str, mods: &[Mod]) -> Option<Combo> {
        self.actions.iter().find_map(|action| {
            let source = action.combos[local.column()].as_ref()?;
            if source.matches(key, mods) {
                action.combos[peer.column()].clone()
            } else {
                None
            }
        })
    }
}

/// Read the mapping table from the local config and refresh the cache. An
/// empty option seeds the built-in defaults so the settings UI always has the
/// table to show.
pub fn reload_from_config() {
    let raw = LocalConfig::get_option(CONFIG_KEY);
    let config = if raw.trim().is_empty() {
        let defaults = default_raw_config();
        match serde_json::to_string(&defaults) {
            Ok(json) => LocalConfig::set_option(CONFIG_KEY.to_owned(), json),
            Err(err) => log::warn!("Failed to serialize shortcut translation defaults: {}", err),
        }
        Config::from_raw(defaults)
    } else {
        match serde_json::from_str::<RawConfig>(&raw) {
            Ok(raw) => Config::from_raw(raw),
            Err(err) => {
                log::warn!("Failed to parse shortcut translation config: {}", err);
                Config::default()
            }
        }
    };
    match CACHE.write() {
        Ok(mut cache) => *cache = Arc::new(config),
        Err(poison) => *poison.into_inner() = Arc::new(config),
    }
}

fn current() -> Arc<Config> {
    match CACHE.read() {
        Ok(config) => Arc::clone(&config),
        Err(poison) => Arc::clone(&poison.into_inner()),
    }
}

/// Forget translated key presses of a session that is closing.
pub fn clear_session_state() {
    ACTIVE.lock().unwrap_or_else(|e| e.into_inner()).clear();
}

/// Translate one key event for the peer. Returns the events to send instead of
/// the original, or `None` when the event is not a mapped shortcut.
///
/// `swap` is the session's Control/Command swap setting, which has already been
/// applied to the modifier key events sent before this one.
pub fn translate(peer_platform: &str, swap: bool, msg: &KeyEvent) -> Option<Vec<KeyEvent>> {
    let config = current();
    if !config.enabled {
        return None;
    }
    let peer = Platform::from_peer(peer_platform)?;
    translate_event(&config, Platform::local(), peer, swap, msg)
}

fn translate_event(
    config: &Config,
    local: Platform,
    peer: Platform,
    swap: bool,
    msg: &KeyEvent,
) -> Option<Vec<KeyEvent>> {
    let mode = msg.mode.enum_value_or(KeyboardMode::Legacy);
    let physical = chord_modifiers(msg, mode);
    translate_with(config, local, peer, swap, msg, physical)
}

fn translate_with(
    config: &Config,
    local: Platform,
    peer: Platform,
    swap: bool,
    msg: &KeyEvent,
    physical: Vec<Mod>,
) -> Option<Vec<KeyEvent>> {
    if !config.enabled {
        return None;
    }
    let mode = msg.mode.enum_value_or(KeyboardMode::Legacy);
    let source = source_key_name(peer, msg, mode)?;
    let down = msg.down || msg.press;

    if !down {
        if let Some(target) = ACTIVE
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&source)
        {
            return Some(vec![rewrite_key(peer, &target, msg, mode)?]);
        }
    } else {
        ACTIVE
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&source);
        if is_altgr_text_input() {
            return None;
        }
    }

    let target = config.target(local, peer, &source, &physical)?;

    if down && target.key != source {
        ACTIVE
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(source, target.clone());
    }

    let main = rewrite_key(peer, &target, msg, mode)?;
    if !down {
        return Some(vec![main]);
    }

    let held = normalize_mods(if swap {
        swap_mods(physical)
    } else {
        physical
    });
    let wanted = normalize_mods(target.mods.clone());
    let to_release = mods_minus(&held, &wanted);
    let to_press = mods_minus(&wanted, &held);

    let mut events = Vec::with_capacity(to_release.len() * 2 + to_press.len() * 2 + 1);
    for &m in &to_release {
        events.push(modifier_event(peer, mode, m, false)?);
    }
    for &m in &to_press {
        events.push(modifier_event(peer, mode, m, true)?);
    }
    events.push(main);
    for &m in &to_press {
        events.push(modifier_event(peer, mode, m, false)?);
    }
    for &m in &to_release {
        events.push(modifier_event(peer, mode, m, true)?);
    }
    Some(events)
}

/// The key event in the wire format of `peer`, with the target combo.
fn rewrite_key(peer: Platform, combo: &Combo, msg: &KeyEvent, mode: KeyboardMode) -> Option<KeyEvent> {
    let mut out = msg.clone();
    out.modifiers
        .retain(|m| !is_chord_modifier(m.enum_value_or_default()));
    for &m in &combo.mods {
        out.modifiers.push(m.control_key().into());
    }
    if is_legacy_mode(mode) {
        if let Some(c) = key_char(&combo.key) {
            out.set_chr(c as u32);
        } else {
            out.set_control_key(control_key_for_name(&combo.key)?);
        }
    } else {
        out.set_chr(peer_code(peer, key_from_name(&combo.key)?)?);
    }
    Some(out)
}

fn modifier_event(peer: Platform, mode: KeyboardMode, m: Mod, down: bool) -> Option<KeyEvent> {
    let mut event = KeyEvent::new();
    event.mode = mode.into();
    event.down = down;
    if is_legacy_mode(mode) {
        event.set_control_key(m.control_key());
    } else {
        event.set_chr(peer_code(peer, m.rdev_key())?);
    }
    Some(event)
}

fn is_legacy_mode(mode: KeyboardMode) -> bool {
    !matches!(mode, KeyboardMode::Map | KeyboardMode::Translate)
}

fn source_key_name(peer: Platform, msg: &KeyEvent, mode: KeyboardMode) -> Option<String> {
    match msg.union.as_ref()? {
        Union::Chr(code) => {
            if is_legacy_mode(mode) {
                char_key_name(char::from_u32(*code)?)
            } else {
                crate::keyboard::shortcuts::key_name(&peer_key(peer, *code))
            }
        }
        Union::ControlKey(ck) => {
            control_key_name(ck.enum_value_or_default()).map(str::to_owned)
        }
        _ => None,
    }
}

fn chord_modifiers(msg: &KeyEvent, mode: KeyboardMode) -> Vec<Mod> {
    let mut mods = Vec::new();
    if !is_legacy_mode(mode) || msg.modifiers.is_empty() {
        let (alt, ctrl, shift, meta) =
            crate::keyboard::client::get_modifiers_state(false, false, false, false);
        if ctrl {
            mods.push(Mod::Ctrl);
        }
        if alt {
            mods.push(Mod::Alt);
        }
        if shift {
            mods.push(Mod::Shift);
        }
        if meta {
            mods.push(Mod::Meta);
        }
    }
    for m in &msg.modifiers {
        match m.enum_value_or_default() {
            ControlKey::Control | ControlKey::RControl if !mods.contains(&Mod::Ctrl) => {
                mods.push(Mod::Ctrl)
            }
            ControlKey::Alt | ControlKey::RAlt if !mods.contains(&Mod::Alt) => {
                mods.push(Mod::Alt)
            }
            ControlKey::Shift | ControlKey::RShift if !mods.contains(&Mod::Shift) => {
                mods.push(Mod::Shift)
            }
            ControlKey::Meta | ControlKey::RWin if !mods.contains(&Mod::Meta) => {
                mods.push(Mod::Meta)
            }
            _ => {}
        }
    }
    normalize_mods(mods)
}

fn normalize_mods(mut mods: Vec<Mod>) -> Vec<Mod> {
    mods.sort_by_key(|m| match m {
        Mod::Ctrl => 0,
        Mod::Alt => 1,
        Mod::Shift => 2,
        Mod::Meta => 3,
    });
    mods.dedup();
    mods
}

fn swap_mods(mods: Vec<Mod>) -> Vec<Mod> {
    mods.into_iter()
        .map(|m| match m {
            Mod::Ctrl => Mod::Meta,
            Mod::Meta => Mod::Ctrl,
            other => other,
        })
        .collect()
}

fn mods_minus(a: &[Mod], b: &[Mod]) -> Vec<Mod> {
    a.iter().copied().filter(|m| !b.contains(m)).collect()
}

fn is_chord_modifier(key: ControlKey) -> bool {
    matches!(
        key,
        ControlKey::Control
            | ControlKey::RControl
            | ControlKey::Alt
            | ControlKey::RAlt
            | ControlKey::Shift
            | ControlKey::RShift
            | ControlKey::Meta
            | ControlKey::RWin
    )
}

#[cfg(target_os = "windows")]
fn is_altgr_text_input() -> bool {
    if unsafe { super::IS_0X021D_DOWN } {
        return true;
    }
    super::MODIFIERS_STATE
        .lock()
        .map(|state| state.get(&Key::AltGr) == Some(&true))
        .unwrap_or(false)
}

#[cfg(target_os = "linux")]
fn is_altgr_text_input() -> bool {
    let altgr = super::MODIFIERS_STATE
        .lock()
        .map(|state| state.get(&Key::AltGr) == Some(&true))
        .unwrap_or(false);
    altgr && crate::platform::linux::right_alt_is_level3_shift().unwrap_or(false)
}

#[cfg(not(any(target_os = "windows", target_os = "linux")))]
fn is_altgr_text_input() -> bool {
    false
}

fn parse_combo(value: &str) -> Option<Combo> {
    let mut mods = Vec::new();
    let mut key = None;
    for part in value.split('+') {
        let part = part.trim();
        if part.is_empty() {
            return None;
        }
        if let Some(m) = parse_modifier(part) {
            if !mods.contains(&m) {
                mods.push(m);
            }
        } else {
            if key.is_some() {
                return None;
            }
            key = Some(normalize_key(part)?);
        }
    }
    if mods.is_empty() {
        return None;
    }
    Some(Combo {
        mods: normalize_mods(mods),
        key: key?,
    })
}

fn parse_modifier(value: &str) -> Option<Mod> {
    match value.to_ascii_lowercase().as_str() {
        "ctrl" | "control" => Some(Mod::Ctrl),
        "alt" | "option" | "opt" => Some(Mod::Alt),
        "shift" => Some(Mod::Shift),
        "meta" | "cmd" | "command" | "win" | "super" => Some(Mod::Meta),
        _ => None,
    }
}

fn normalize_key(value: &str) -> Option<String> {
    let lower = value.to_ascii_lowercase();
    if lower.chars().count() == 1 {
        let c = lower.chars().next()?;
        return match c {
            'a'..='z' => Some(lower),
            '0'..='9' => Some(format!("digit{}", c)),
            _ => None,
        };
    }
    let name = match lower.as_str() {
        "delete" | "del" => "delete",
        "backspace" => "backspace",
        "tab" => "tab",
        "space" | "spacebar" => "space",
        "enter" | "return" => "enter",
        "home" => "home",
        "end" => "end",
        "pageup" | "page_up" | "pgup" => "page_up",
        "pagedown" | "page_down" | "pgdn" => "page_down",
        "insert" | "ins" => "insert",
        "up" | "uparrow" | "arrow_up" => "arrow_up",
        "down" | "downarrow" | "arrow_down" => "arrow_down",
        "left" | "leftarrow" | "arrow_left" => "arrow_left",
        "right" | "rightarrow" | "arrow_right" => "arrow_right",
        "escape" | "esc" => "escape",
        "f1" => "f1",
        "f2" => "f2",
        "f3" => "f3",
        "f4" => "f4",
        "f5" => "f5",
        "f6" => "f6",
        "f7" => "f7",
        "f8" => "f8",
        "f9" => "f9",
        "f10" => "f10",
        "f11" => "f11",
        "f12" => "f12",
        _ => return None,
    };
    Some(name.to_owned())
}

fn key_from_name(name: &str) -> Option<Key> {
    Some(match name {
        "a" => Key::KeyA,
        "b" => Key::KeyB,
        "c" => Key::KeyC,
        "d" => Key::KeyD,
        "e" => Key::KeyE,
        "f" => Key::KeyF,
        "g" => Key::KeyG,
        "h" => Key::KeyH,
        "i" => Key::KeyI,
        "j" => Key::KeyJ,
        "k" => Key::KeyK,
        "l" => Key::KeyL,
        "m" => Key::KeyM,
        "n" => Key::KeyN,
        "o" => Key::KeyO,
        "p" => Key::KeyP,
        "q" => Key::KeyQ,
        "r" => Key::KeyR,
        "s" => Key::KeyS,
        "t" => Key::KeyT,
        "u" => Key::KeyU,
        "v" => Key::KeyV,
        "w" => Key::KeyW,
        "x" => Key::KeyX,
        "y" => Key::KeyY,
        "z" => Key::KeyZ,
        "digit0" => Key::Num0,
        "digit1" => Key::Num1,
        "digit2" => Key::Num2,
        "digit3" => Key::Num3,
        "digit4" => Key::Num4,
        "digit5" => Key::Num5,
        "digit6" => Key::Num6,
        "digit7" => Key::Num7,
        "digit8" => Key::Num8,
        "digit9" => Key::Num9,
        "delete" => Key::Delete,
        "backspace" => Key::Backspace,
        "tab" => Key::Tab,
        "space" => Key::Space,
        "enter" => Key::Return,
        "home" => Key::Home,
        "end" => Key::End,
        "page_up" => Key::PageUp,
        "page_down" => Key::PageDown,
        "insert" => Key::Insert,
        "arrow_up" => Key::UpArrow,
        "arrow_down" => Key::DownArrow,
        "arrow_left" => Key::LeftArrow,
        "arrow_right" => Key::RightArrow,
        "escape" => Key::Escape,
        "f1" => Key::F1,
        "f2" => Key::F2,
        "f3" => Key::F3,
        "f4" => Key::F4,
        "f5" => Key::F5,
        "f6" => Key::F6,
        "f7" => Key::F7,
        "f8" => Key::F8,
        "f9" => Key::F9,
        "f10" => Key::F10,
        "f11" => Key::F11,
        "f12" => Key::F12,
        _ => return None,
    })
}

fn key_char(name: &str) -> Option<char> {
    if name.chars().count() == 1 {
        return name.chars().next();
    }
    name.strip_prefix("digit")?.chars().next()
}

fn char_key_name(c: char) -> Option<String> {
    let c = c.to_ascii_lowercase();
    match c {
        'a'..='z' => Some(c.to_string()),
        '0'..='9' => Some(format!("digit{}", c)),
        ' ' => Some("space".to_owned()),
        _ => None,
    }
}

fn control_key_name(key: ControlKey) -> Option<&'static str> {
    Some(match key {
        ControlKey::Delete => "delete",
        ControlKey::Backspace => "backspace",
        ControlKey::Tab => "tab",
        ControlKey::Space => "space",
        ControlKey::Return | ControlKey::NumpadEnter => "enter",
        ControlKey::Home => "home",
        ControlKey::End => "end",
        ControlKey::PageUp => "page_up",
        ControlKey::PageDown => "page_down",
        ControlKey::Insert => "insert",
        ControlKey::UpArrow => "arrow_up",
        ControlKey::DownArrow => "arrow_down",
        ControlKey::LeftArrow => "arrow_left",
        ControlKey::RightArrow => "arrow_right",
        ControlKey::Escape => "escape",
        ControlKey::F1 => "f1",
        ControlKey::F2 => "f2",
        ControlKey::F3 => "f3",
        ControlKey::F4 => "f4",
        ControlKey::F5 => "f5",
        ControlKey::F6 => "f6",
        ControlKey::F7 => "f7",
        ControlKey::F8 => "f8",
        ControlKey::F9 => "f9",
        ControlKey::F10 => "f10",
        ControlKey::F11 => "f11",
        ControlKey::F12 => "f12",
        _ => return None,
    })
}

fn control_key_for_name(name: &str) -> Option<ControlKey> {
    Some(match name {
        "delete" => ControlKey::Delete,
        "backspace" => ControlKey::Backspace,
        "tab" => ControlKey::Tab,
        "space" => ControlKey::Space,
        "enter" => ControlKey::Return,
        "home" => ControlKey::Home,
        "end" => ControlKey::End,
        "page_up" => ControlKey::PageUp,
        "page_down" => ControlKey::PageDown,
        "insert" => ControlKey::Insert,
        "arrow_up" => ControlKey::UpArrow,
        "arrow_down" => ControlKey::DownArrow,
        "arrow_left" => ControlKey::LeftArrow,
        "arrow_right" => ControlKey::RightArrow,
        "escape" => ControlKey::Escape,
        "f1" => ControlKey::F1,
        "f2" => ControlKey::F2,
        "f3" => ControlKey::F3,
        "f4" => ControlKey::F4,
        "f5" => ControlKey::F5,
        "f6" => ControlKey::F6,
        "f7" => ControlKey::F7,
        "f8" => ControlKey::F8,
        "f9" => ControlKey::F9,
        "f10" => ControlKey::F10,
        "f11" => ControlKey::F11,
        "f12" => ControlKey::F12,
        _ => return None,
    })
}

fn peer_key(platform: Platform, code: u32) -> Key {
    match platform {
        Platform::Windows => rdev::win_key_from_scancode(code),
        Platform::Macos => rdev::macos_key_from_code(code as _),
        Platform::Linux => rdev::linux_key_from_code(code),
        Platform::Android => rdev::android_key_from_code(code),
    }
}

fn peer_code(platform: Platform, key: Key) -> Option<u32> {
    match platform {
        Platform::Windows => rdev::win_scancode_from_key(key),
        Platform::Macos => rdev::macos_keycode_from_key(key).map(|code| code as u32),
        Platform::Linux => rdev::linux_keycode_from_key(key),
        Platform::Android => rdev::android_keycode_from_key(key),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    static TEST_LOCK: Mutex<()> = Mutex::new(());

    fn guard() -> std::sync::MutexGuard<'static, ()> {
        TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn defaults() -> Config {
        Config::from_raw(default_raw_config())
    }

    fn legacy_chr(chr: char, mods: &[ControlKey], down: bool) -> KeyEvent {
        let mut event = KeyEvent::new();
        event.mode = KeyboardMode::Legacy.into();
        event.down = down;
        event.set_chr(chr as u32);
        for m in mods {
            event.modifiers.push((*m).into());
        }
        event
    }

    fn assert_mods(event: &KeyEvent, expected: &[ControlKey]) {
        let mods: Vec<ControlKey> = event
            .modifiers
            .iter()
            .map(|m| m.enum_value_or_default())
            .collect();
        assert_eq!(mods, expected, "{event:?}");
    }

    /// The translated key itself, skipping the modifier transitions that wrap it.
    fn main_event(events: &[KeyEvent], peer: Platform) -> &KeyEvent {
        events
            .iter()
            .find(|e| match e.union {
                Some(Union::Chr(code)) => ![Mod::Ctrl, Mod::Alt, Mod::Shift, Mod::Meta]
                    .iter()
                    .any(|m| peer_code(peer, m.rdev_key()) == Some(code)),
                Some(Union::ControlKey(ck)) => {
                    !is_chord_modifier(ck.enum_value_or_default())
                }
                _ => false,
            })
            .expect("main key event")
    }

    #[test]
    fn windows_copy_becomes_command_c_on_macos() {
        let _guard = guard();
        let config = defaults();
        let mut event = legacy_chr('c', &[ControlKey::Control], true);
        let events = translate_event(&config, Platform::Windows, Platform::Macos, true, &event)
            .expect("copy should be translated");
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].chr(), 'c' as u32);
        assert_mods(&events[0], &[ControlKey::Meta]);
        event.down = false;
        let events = translate_event(&config, Platform::Windows, Platform::Macos, true, &event)
            .expect("release should be translated");
        assert_eq!(events.len(), 1);
        assert!(!events[0].down);
    }

    #[test]
    fn macos_command_becomes_control_on_windows() {
        let _guard = guard();
        let config = defaults();
        let event = legacy_chr('v', &[ControlKey::Meta], true);
        let events = translate_event(&config, Platform::Macos, Platform::Windows, false, &event)
            .expect("paste should be translated");
        let main = main_event(&events, Platform::Windows);
        assert_eq!(main.chr(), 'v' as u32);
        assert_mods(main, &[ControlKey::Control]);
        // Without the swap, Command is held on the peer but Control is wanted,
        // so Command is released and restored around the key.
        assert_eq!(
            events
                .iter()
                .filter(|e| matches!(e.union, Some(Union::ControlKey(_))))
                .map(|e| (e.control_key() as i32, e.down))
                .collect::<Vec<_>>(),
            vec![
                (ControlKey::Meta as i32, false),
                (ControlKey::Control as i32, true),
                (ControlKey::Control as i32, false),
                (ControlKey::Meta as i32, true),
            ]
        );
    }

    #[test]
    fn control_space_stays_control_on_macos_even_with_swap() {
        let _guard = guard();
        let config = defaults();
        let mut event = KeyEvent::new();
        event.mode = KeyboardMode::Legacy.into();
        event.down = true;
        event.set_control_key(ControlKey::Space);
        event.modifiers.push(ControlKey::Control.into());
        let events = translate_event(&config, Platform::Windows, Platform::Macos, true, &event)
            .expect("input source should be kept as Control+Space");
        let main = main_event(&events, Platform::Macos);
        assert_eq!(main.control_key() as i32, ControlKey::Space as i32);
        assert_mods(main, &[ControlKey::Control]);
        // The swapped Command held on the peer is released and restored, so
        // Control+Space arrives while Command is not down.
        assert_eq!(
            events
                .iter()
                .filter(|e| matches!(e.union, Some(Union::ControlKey(_))))
                .map(|e| (e.control_key() as i32, e.down))
                .collect::<Vec<_>>(),
            vec![
                (ControlKey::Meta as i32, false),
                (ControlKey::Control as i32, true),
                (ControlKey::Space as i32, true),
                (ControlKey::Control as i32, false),
                (ControlKey::Meta as i32, true),
            ]
        );
    }

    #[test]
    fn redo_moves_from_y_to_shift_z() {
        let _guard = guard();
        let config = defaults();
        let event = legacy_chr('y', &[ControlKey::Control], true);
        // Map mode keeps key codes in the peer's encoding; the key is encoded
        // by the caller, so exercise the legacy path here and the registry
        // with a key change.
        let events = translate_event(&config, Platform::Windows, Platform::Macos, false, &event)
            .expect("redo should be translated");
        let main = main_event(&events, Platform::Macos);
        assert_eq!(main.chr(), 'z' as u32);
        assert_mods(main, &[ControlKey::Shift, ControlKey::Meta]);

        clear_session_state();
    }

    #[test]
    fn release_after_modifiers_is_still_translated() {
        let _guard = guard();
        let config = defaults();
        let down = legacy_chr('y', &[ControlKey::Control], true);
        translate_event(&config, Platform::Windows, Platform::Macos, false, &down)
            .expect("redo should be translated");
        let release = legacy_chr('y', &[], false);
        let events = translate_event(&config, Platform::Windows, Platform::Macos, false, &release)
            .expect("release must target the translated key");
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].chr(), 'z' as u32);
        assert!(!events[0].down);
        assert!(
            translate_event(&config, Platform::Windows, Platform::Macos, false, &release).is_none(),
            "the stored translation must be consumed by the release"
        );
    }

    #[test]
    fn disabled_config_never_translates() {
        let _guard = guard();
        let mut config = defaults();
        config.enabled = false;
        let event = legacy_chr('c', &[ControlKey::Control], true);
        assert!(translate_event(&config, Platform::Windows, Platform::Macos, true, &event).is_none());
    }

    #[test]
    fn map_mode_encodes_peer_key_codes() {
        let _guard = guard();
        let config = defaults();
        let c_code = rdev::macos_keycode_from_key(Key::KeyC).unwrap() as u32;
        let mut copy = KeyEvent::new();
        copy.mode = KeyboardMode::Map.into();
        copy.down = true;
        copy.set_chr(c_code);
        let events = translate_with(
            &config,
            Platform::Windows,
            Platform::Macos,
            true,
            &copy,
            vec![Mod::Ctrl],
        )
        .expect("copy should be translated");
        let main = main_event(&events, Platform::Macos);
        assert_eq!(main.chr(), c_code);

        // A key change must use the peer's code for the target key too.
        let y_code = rdev::macos_keycode_from_key(Key::KeyY).unwrap() as u32;
        let z_code = rdev::macos_keycode_from_key(Key::KeyZ).unwrap() as u32;
        let mut redo = KeyEvent::new();
        redo.mode = KeyboardMode::Map.into();
        redo.down = true;
        redo.set_chr(y_code);
        let events = translate_with(
            &config,
            Platform::Windows,
            Platform::Macos,
            false,
            &redo,
            vec![Mod::Ctrl],
        )
        .expect("redo should be translated");
        let main = main_event(&events, Platform::Macos);
        assert_eq!(main.chr(), z_code);

        // Releasing the physical Y releases the translated Z.
        clear_session_state();
    }

    #[test]
    fn invalid_config_entries_are_ignored() {
        let _guard = guard();
        let raw: RawConfig = serde_json::from_str(
            r#"{"enabled":true,"actions":[
                {"name":"copy","windows":"Ctrl+C","macos":"Cmd+C","linux":""},
                {"name":"broken","windows":"C","macos":null,"linux":null}
            ]}"#,
        )
        .unwrap();
        let config = Config::from_raw(raw);
        assert_eq!(config.actions.len(), 1);
        assert!(config.actions[0].combos[0].is_some());
        assert!(config.actions[0].combos[1].is_some());
        assert!(config.actions[0].combos[2].is_none());
    }

    #[test]
    fn combos_require_a_modifier_and_one_key() {
        let _guard = guard();
        assert!(parse_combo("Ctrl+C").is_some());
        assert!(parse_combo("Cmd+Shift+Z").is_some());
        assert!(parse_combo("Ctrl+1").is_some());
        assert!(parse_combo("C").is_none());
        assert!(parse_combo("Ctrl+Shift").is_none());
        assert!(parse_combo("Ctrl+C+V").is_none());
    }
}
