// Reads and writes the `keyboard-shortcut-translation` LocalConfig value:
// {enabled, actions:[{name,windows,macos,linux}]}. The Rust side
// (src/keyboard/shortcut_translation.rs) matches the local platform column of
// each action and sends the peer platform column instead, so this table is all
// the configuration a client needs. An empty option is seeded with the built-in
// defaults by Rust at startup; resetting here clears the option to trigger that
// seeding again.

import 'dart:convert';

import 'platform_model.dart' show bind;

const kShortcutTranslationLocalConfigKey = 'keyboard-shortcut-translation';

const _kModifierNames = {
  'ctrl',
  'control',
  'alt',
  'option',
  'opt',
  'shift',
  'meta',
  'cmd',
  'command',
  'win',
  'super',
};

/// Named keys accepted by `normalize_key` in src/keyboard/shortcut_translation.rs.
const _kNamedKeyNames = {
  'delete',
  'del',
  'backspace',
  'tab',
  'space',
  'spacebar',
  'enter',
  'return',
  'home',
  'end',
  'pageup',
  'page_up',
  'pgup',
  'pagedown',
  'page_down',
  'pgdn',
  'insert',
  'ins',
  'up',
  'uparrow',
  'arrow_up',
  'down',
  'downarrow',
  'arrow_down',
  'left',
  'leftarrow',
  'arrow_left',
  'right',
  'rightarrow',
  'arrow_right',
  'escape',
  'esc',
  'f1',
  'f2',
  'f3',
  'f4',
  'f5',
  'f6',
  'f7',
  'f8',
  'f9',
  'f10',
  'f11',
  'f12',
};

bool _isKeyName(String token) {
  if (token.length == 1) {
    final c = token.codeUnitAt(0);
    return (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39);
  }
  return _kNamedKeyNames.contains(token);
}

/// True when [value] is a combo the Rust matcher accepts: one or more modifiers
/// and exactly one key, in the `Ctrl+Shift+Z` form.
bool isValidShortcutTranslationCombo(String value) {
  var modifiers = 0;
  var keys = 0;
  for (final part in value.split('+')) {
    final token = part.trim().toLowerCase();
    if (token.isEmpty) return false;
    if (_kModifierNames.contains(token)) {
      modifiers++;
    } else if (_isKeyName(token)) {
      keys++;
    } else {
      return false;
    }
  }
  return modifiers > 0 && keys == 1;
}

class ShortcutTranslationModel {
  static String _raw = '';
  static bool _enabled = false;
  static List<Map<String, dynamic>> _actions = const [];

  static void _refresh() {
    final raw =
        bind.mainGetLocalOption(key: kShortcutTranslationLocalConfigKey);
    if (raw == _raw) return;
    _raw = raw;
    _enabled = false;
    _actions = const [];
    if (raw.isEmpty) return;
    try {
      final parsed = jsonDecode(raw) as Map<String, dynamic>;
      _enabled = parsed['enabled'] == true;
      final actions = parsed['actions'];
      if (actions is List) {
        _actions = [
          for (final action in actions)
            if (action is Map<String, dynamic>) Map<String, dynamic>.of(action)
        ];
      }
    } catch (_) {
      _enabled = false;
      _actions = const [];
    }
  }

  static bool isEnabled() {
    _refresh();
    return _enabled;
  }

  /// A copy of the action table the caller may edit.
  static List<Map<String, dynamic>> readActions() {
    _refresh();
    return [for (final action in _actions) Map<String, dynamic>.of(action)];
  }

  static Map<String, dynamic> _readJson() {
    final raw =
        bind.mainGetLocalOption(key: kShortcutTranslationLocalConfigKey);
    if (raw.isNotEmpty) {
      try {
        final parsed = jsonDecode(raw) as Map<String, dynamic>;
        parsed['actions'] ??= <dynamic>[];
        parsed['enabled'] ??= false;
        return parsed;
      } catch (_) {}
    }
    return {'enabled': false, 'actions': <dynamic>[]};
  }

  static Future<void> _writeJson(Map<String, dynamic> json) async {
    await bind.mainSetLocalOption(
        key: kShortcutTranslationLocalConfigKey, value: jsonEncode(json));
    // Refreshes the Rust matcher cache; an empty option is seeded with the
    // defaults synchronously here.
    bind.mainReloadKeyboardShortcuts();
  }

  static Future<void> setEnabled(bool value) async {
    final json = _readJson();
    json['enabled'] = value;
    await _writeJson(json);
  }

  static Future<void> saveActions(List<Map<String, dynamic>> actions) async {
    final json = _readJson();
    json['actions'] = actions;
    await _writeJson(json);
  }

  static Future<void> resetToDefaults() async {
    await bind.mainSetLocalOption(
        key: kShortcutTranslationLocalConfigKey, value: '');
    _raw = '';
    _enabled = false;
    _actions = const [];
    bind.mainReloadKeyboardShortcuts();
  }
}
