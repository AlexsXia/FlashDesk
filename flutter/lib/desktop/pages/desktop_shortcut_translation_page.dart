// Editor for the cross-system shortcut translation table. Each action stores
// the standard combo of Windows, macOS and Linux; the Rust matcher
// (src/keyboard/shortcut_translation.rs) matches the local platform column and
// sends the peer platform column instead. An empty combo means the action is
// not translated for that system.

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../models/shortcut_translation_model.dart';

const _kActionLabelKeys = {
  'copy': 'Copy',
  'paste': 'Paste',
  'cut': 'Cut',
  'select_all': 'Select All',
  'undo': 'Undo',
  'redo': 'Redo',
  'save': 'Save',
  'find': 'Find',
  'close_tab': 'Close tab',
  'switch_app': 'Switch app',
  'input_source': 'Switch input source',
  'next_tab': 'Switch to next tab',
  'prev_tab': 'Switch to previous tab',
};

const _kPlatforms = ['windows', 'macos', 'linux'];

String _labelFor(String name) {
  final key = _kActionLabelKeys[name];
  return key == null ? name : translate(key);
}

class DesktopShortcutTranslationPage extends StatefulWidget {
  const DesktopShortcutTranslationPage({Key? key}) : super(key: key);

  @override
  State<DesktopShortcutTranslationPage> createState() =>
      _DesktopShortcutTranslationPageState();
}

class _DesktopShortcutTranslationPageState
    extends State<DesktopShortcutTranslationPage> {
  List<Map<String, dynamic>> _actions = ShortcutTranslationModel.readActions();

  Future<void> _toggleEnabled(bool value) async {
    await ShortcutTranslationModel.setEnabled(value);
    if (mounted) setState(() {});
  }

  Future<void> _editAction(Map<String, dynamic> action) async {
    final name = action['name']?.toString() ?? '';
    final controllers = {
      for (final platform in _kPlatforms)
        platform:
            TextEditingController(text: action[platform]?.toString() ?? ''),
    };
    String? error;
    final values = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(_labelFor(name)),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(translate('shortcut-translation-empty-tip')),
                const SizedBox(height: 8),
                for (final platform in _kPlatforms)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                      controller: controllers[platform],
                      decoration: InputDecoration(
                        labelText: platform == 'macos'
                            ? 'macOS'
                            : '${platform[0].toUpperCase()}${platform.substring(1)}',
                        hintText: platform == 'macos' ? 'Cmd+C' : 'Ctrl+C',
                        isDense: true,
                      ),
                    ),
                  ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error!,
                      style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            dialogButton('Cancel',
                onPressed: () => Navigator.of(ctx).pop(), isOutline: true),
            dialogButton('OK', onPressed: () {
              final values = [
                for (final platform in _kPlatforms)
                  controllers[platform]!.text.trim()
              ];
              for (final value in values) {
                if (value.isNotEmpty &&
                    !isValidShortcutTranslationCombo(value)) {
                  setDialogState(() => error = translate('Invalid shortcut'));
                  return;
                }
              }
              Navigator.of(ctx).pop(values);
            }),
          ],
        ),
      ),
    );
    if (values == null || !mounted) return;
    final updated = [
      for (final existing in _actions) Map<String, dynamic>.of(existing)
    ];
    final index = updated.indexWhere((existing) => existing['name'] == name);
    if (index < 0) return;
    updated[index] = {
      'name': name,
      for (var i = 0; i < _kPlatforms.length; i++)
        _kPlatforms[i]: values[i].isEmpty ? null : values[i],
    };
    await ShortcutTranslationModel.saveActions(updated);
    if (mounted) setState(() => _actions = updated);
  }

  Future<void> _resetToDefaults() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(translate('Reset to defaults')),
        content: Text(translate('shortcut-reset-confirm-tip')),
        actions: [
          dialogButton('Cancel',
              onPressed: () => Navigator.of(ctx).pop(false), isOutline: true),
          dialogButton('OK', onPressed: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    if (confirmed != true) return;
    await ShortcutTranslationModel.resetToDefaults();
    if (mounted) {
      setState(() => _actions = ShortcutTranslationModel.readActions());
    }
  }

  Widget _comboChip(String label, dynamic combo) {
    final text = combo is String && combo.isNotEmpty ? combo : '—';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Theme.of(context).hoverColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text('$label $text', style: const TextStyle(fontSize: 12)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ShortcutTranslationModel.isEnabled();
    final foregroundColor =
        AppBarTheme.of(context).titleTextStyle?.color ?? Colors.white;
    return Scaffold(
      appBar: AppBar(
        title: Text(translate('Shortcut translation')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: foregroundColor),
              onPressed: _resetToDefaults,
              icon: const Icon(Icons.restore),
              label: Text(translate('Reset to defaults')),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Checkbox(
                value: enabled,
                onChanged: (value) {
                  if (value != null) _toggleEnabled(value);
                },
              ),
              Expanded(
                child: Text(translate(
                    'Translate common shortcuts for the remote system')),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 8),
            child: Text(
              translate('shortcut-translation-tip'),
              style: TextStyle(color: Theme.of(context).hintColor),
            ),
          ),
          for (final action in _actions)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(_labelFor(action['name']?.toString() ?? '')),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      _comboChip('Windows', action['windows']),
                      _comboChip('macOS', action['macos']),
                      _comboChip('Linux', action['linux']),
                    ],
                  ),
                ),
                trailing: const Icon(Icons.edit, size: 18),
                onTap: () => _editAction(action),
              ),
            ),
        ],
      ),
    );
  }
}
