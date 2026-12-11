import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show translate;
import 'package:flutter_hbb/models/model.dart';

import '../xia_keymap.dart';
import '../widgets/xia_feedback.dart';
import 'xia_keymap_picker.dart';
import 'xia_keymap_wheel.dart';

/// 全屏编辑按键方案：拖动按键调整位置，可增删按键。
Future<bool> openXiaKeymapEditor(
    BuildContext context, FFI ffi, XiaKeyProfile profile) async {
  final changed = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => XiaKeymapEditorPage(ffi: ffi, profile: profile),
    ),
  );
  return changed ?? false;
}

class XiaKeymapEditorPage extends StatefulWidget {
  const XiaKeymapEditorPage({super.key, required this.ffi, required this.profile});

  final FFI ffi;
  final XiaKeyProfile profile;

  @override
  State<XiaKeymapEditorPage> createState() => _XiaKeymapEditorPageState();
}

class _XiaKeymapEditorPageState extends State<XiaKeymapEditorPage> {
  late final XiaKeyProfile _profile = widget.profile.copy();
  int? _selected;
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    await upsertXiaKeyProfile(_profile);
    final serverId = await uploadXiaKeyProfile(_profile);
    if (serverId != null && serverId != _profile.serverId) {
      _profile.serverId = serverId;
      await upsertXiaKeyProfile(_profile);
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
    xiaToast(serverId != null ? translate('Profile saved and synced to the server') : translate('Profile saved locally'));
  }

  Future<void> _addKey() async {
    final picked = await openXiaKeyPicker(context);
    if (picked == null || !mounted) return;
    setState(() {
      picked.x = 0.5;
      picked.y = 0.35;
      _profile.keys.add(picked);
      _selected = _profile.keys.length - 1;
    });
  }

  Future<void> _editSelected() async {
    final index = _selected;
    if (index == null || index >= _profile.keys.length) return;
    final current = _profile.keys[index];
    final picked = await openXiaKeyPicker(context, initial: current);
    if (picked == null || !mounted) return;
    setState(() {
      picked.x = current.x;
      picked.y = current.y;
      picked.size = current.size;
      _profile.keys[index] = picked;
    });
  }

  Future<void> _renameSelected() async {
    final index = _selected;
    if (index == null || index >= _profile.keys.length) return;
    final button = _profile.keys[index];
    final controller = TextEditingController(text: button.label);
    final name = await showXiaDialog<String>(
      context,
      title: translate('Key name'),
      content: XiaTextField(
        controller: controller,
        autofocus: true,
        hint: translate('Leave empty to show: {${button.displayLabel}}'),
      ),
      actions: [
        xiaDialogTextButton(translate('Cancel'), () => Navigator.of(context).pop()),
        xiaDialogFilledButton(
            translate('OK'), () => Navigator.of(context).pop(controller.text.trim())),
      ],
    );
    if (name == null || !mounted) return;
    setState(() => button.label = name);
  }

  void _deleteSelected() {
    final index = _selected;
    if (index == null || index >= _profile.keys.length) return;
    setState(() {
      _profile.keys.removeAt(index);
      _selected = null;
    });
  }

  /// 选中的是轮盘时，大小、透明度、位置模式都作用于整个轮盘。
  Future<void> _openWheelSettings() async {
    final index = _selected;
    if (index == null || index >= _profile.keys.length) return;
    final wheel = _profile.keys[index];
    if (wheel.kind != XiaKeyKind.joystick) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WheelSettingsSheet(wheel: wheel),
    );
    if (!mounted) return;
    setState(() {
      if (action == 'delete') {
        _profile.keys.removeAt(index);
        _selected = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          return Stack(
            children: [
              Positioned.fill(child: _frameView()),
              for (var i = 0; i < _profile.keys.length; i++)
                _editorButton(i, width, height),
              Positioned(top: 0, left: 0, right: 0, child: _topBar()),
              Positioned(bottom: 0, left: 0, right: 0, child: _bottomBar()),
            ],
          );
        },
      ),
    );
  }

  Widget _frameView() {
    return ColoredBox(
      color: Colors.black,
      child: ListenableBuilder(
        listenable: widget.ffi.imageModel,
        builder: (_, __) {
          final image = widget.ffi.imageModel.image;
          if (image == null) {
            return Center(
              child: Text(translate('Loading screen...'), style: TextStyle(color: Colors.white54)),
            );
          }
          return Center(
            child: FittedBox(
              fit: BoxFit.contain,
              child: RawImage(image: image),
            ),
          );
        },
      ),
    );
  }

  Widget _editorButton(int index, double width, double height) {
    final button = _profile.keys[index];
    final isJoystick = button.kind == XiaKeyKind.joystick;
    final size = button.size
        .clamp(isJoystick ? 96.0 : 36.0, isJoystick ? 200.0 : 80.0)
        .toDouble();
    final maxX = (width - size).clamp(0.0, double.infinity);
    final maxY = (height - size).clamp(0.0, double.infinity);
    final left = (button.x * width - size / 2).clamp(0.0, maxX);
    final top = (button.y * height - size / 2).clamp(0.0, maxY);
    final selected = _selected == index;
    final preview = isJoystick
        ? XiaKeyWheel(
            labels: [for (final key in button.keys) xiaKeyLabel(key)],
            selected: selected,
          )
        : Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color:
                  selected ? const Color(0xCC3B6BF6) : const Color(0x73000000),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? Colors.white : const Color(0xB3FFFFFF),
                width: selected ? 2 : 1.2,
              ),
            ),
            child: Text(
              button.displayLabel,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(color: Colors.white, fontSize: 13, height: 1.1),
            ),
          );
    return Positioned(
      left: left,
      top: top,
      width: size,
      height: size,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selected = index),
        onPanStart: (_) => setState(() => _selected = index),
        onPanUpdate: (details) => setState(() {
          button.x = (button.x + details.delta.dx / width).clamp(0.03, 0.97);
          button.y = (button.y + details.delta.dy / height).clamp(0.03, 0.97);
        }),
        child: Opacity(
          opacity: button.opacity.clamp(0.2, 1.0).toDouble(),
          child: preview,
        ),
      ),
    );
  }

  Widget _topBar() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(translate('Cancel'), style: TextStyle(color: Colors.white)),
              ),
              Expanded(
                child: Text(
                  _profile.name,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
              TextButton(
                onPressed: _saving ? null : _save,
                child: Text(
                  _saving ? translate('Saving...') : translate('Save'),
                  style: const TextStyle(
                    color: Color(0xFF3B6BF6),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar() {
    final hasSelection =
        _selected != null && _selected! < _profile.keys.length;
    final isWheel = hasSelection &&
        _profile.keys[_selected!].kind == XiaKeyKind.joystick;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              _bottomAction(Icons.add, translate('Add key'), _addKey),
              const SizedBox(width: 10),
              if (hasSelection) ...[
                _bottomAction(
                  Icons.tune,
                  isWheel ? translate('Wheel settings') : translate('Edit'),
                  isWheel ? _openWheelSettings : _editSelected,
                ),
                const SizedBox(width: 10),
                _bottomAction(Icons.badge_outlined, translate('Name'), _renameSelected),
                const SizedBox(width: 10),
                _bottomAction(
                  Icons.delete_outline,
                  translate('Delete'),
                  _deleteSelected,
                  color: const Color(0xFFFF453A),
                ),
              ],
              const Spacer(),
              if (!hasSelection)
                Text(
                  translate('Drag keys to adjust their positions'),
                  style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 12),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomAction(IconData icon, String label, VoidCallback onTap,
      {Color color = Colors.white}) {
    return Material(
      color: const Color(0x99000000),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: color, fontSize: 14)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 整个轮盘的设置面板：大小、不透明度、位置模式、方向键和删除。
class _WheelSettingsSheet extends StatefulWidget {
  const _WheelSettingsSheet({required this.wheel});

  final XiaKeyButton wheel;

  @override
  State<_WheelSettingsSheet> createState() => _WheelSettingsSheetState();
}

class _WheelSettingsSheetState extends State<_WheelSettingsSheet> {
  static const _kMuted = Color(0xFFAEAEB2);
  static const _kBlue = Color(0xFF3B6BF6);

  XiaKeyButton get _wheel => widget.wheel;

  Future<void> _editKeys() async {
    final picked = await openXiaKeyPicker(context, initial: _wheel);
    if (!mounted || picked == null || picked.kind != XiaKeyKind.joystick) return;
    setState(() => _wheel.keys = List.of(picked.keys));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF2C2C2E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    translate('Wheel settings'),
                    style: const TextStyle(color: Colors.white, fontSize: 17),
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    customBorder: const CircleBorder(),
                    child: const Icon(Icons.close,
                        color: Color(0xCCFFFFFF), size: 22),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _sliderRow(
                translate('Button size'),
                _wheel.size.clamp(96.0, 200.0).toDouble(),
                96,
                200,
                26,
                (value) => setState(() => _wheel.size = value),
                _wheel.size.round().toString(),
              ),
              _sliderRow(
                translate('Opacity'),
                (_wheel.opacity * 100).clamp(20.0, 100.0).toDouble(),
                20,
                100,
                16,
                (value) => setState(() => _wheel.opacity = value / 100),
                (_wheel.opacity * 100).round().toString(),
              ),
              const SizedBox(height: 6),
              Text(
                translate('Wheel position'),
                style: const TextStyle(color: _kMuted, fontSize: 13),
              ),
              const SizedBox(height: 8),
              _positionTile(
                translate('Fixed position'),
                !_wheel.free,
                () => setState(() => _wheel.free = false),
              ),
              const SizedBox(height: 8),
              _positionTile(
                translate('Free joystick (left half of screen)'),
                _wheel.free,
                () => setState(() => _wheel.free = true),
              ),
              const SizedBox(height: 18),
              _sheetButton(
                Icons.keyboard_outlined,
                translate('Edit wheel keys'),
                _editKeys,
              ),
              const SizedBox(height: 10),
              _sheetButton(
                Icons.delete_outline,
                translate('Delete wheel'),
                () => Navigator.of(context).pop('delete'),
                color: const Color(0xFFFF453A),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sliderRow(String label, double value, double min, double max,
      int divisions, ValueChanged<double> onChanged, String text) {
    return Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(label,
              style: const TextStyle(color: Colors.white, fontSize: 14)),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            text,
            textAlign: TextAlign.right,
            style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 13),
          ),
        ),
      ],
    );
  }

  Widget _positionTile(String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF3A3A3C),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 20,
              color: selected ? _kBlue : _kMuted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(label,
                  style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheetButton(IconData icon, String label, VoidCallback onTap,
      {Color color = Colors.white}) {
    return Material(
      color: const Color(0xFF3A3A3C),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 10),
              Text(label, style: TextStyle(color: color, fontSize: 14)),
            ],
          ),
        ),
      ),
    );
  }
}
