import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show translate;

import '../xia_keymap.dart';

const _kBg = Color(0xFF0E0E10);
const _kPanel = Color(0xFF1C1C1E);
const _kCap = Color(0xFF333336);
const _kCapHi = Color(0xFF3B6BF6);
const _kMuted = Color(0xFF9B9B9F);
const _kBlue = Color(0xFF3B6BF6);

/// 打开 Xia 风格的按键选择页：选择键盘按键（可组合 2~4 个）、鼠标按键、
/// 滚轮或功能键。取消时返回 null。
Future<XiaKeyButton?> openXiaKeyPicker(
  BuildContext context, {
  XiaKeyButton? initial,
}) {
  return Navigator.of(context).push<XiaKeyButton>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => XiaKeyPickerPage(initial: initial),
    ),
  );
}

enum _PickTab { keyboard, mouse, function }

class XiaKeyPickerPage extends StatefulWidget {
  const XiaKeyPickerPage({super.key, this.initial});

  final XiaKeyButton? initial;

  @override
  State<XiaKeyPickerPage> createState() => _XiaKeyPickerPageState();
}

class _XiaKeyPickerPageState extends State<XiaKeyPickerPage> {
  late XiaKeyKind _kind;
  late List<String> _keys;
  late String _mouse;
  late int _scroll;
  late String _action;
  late _PickTab _tab;
  bool _numeric = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _kind = initial?.kind ?? XiaKeyKind.keys;
    _keys = List.of(initial?.keys ?? const <String>[]);
    _mouse = initial?.mouse ?? '';
    _scroll = initial?.scroll ?? 0;
    _action = initial?.action ?? '';
    _tab = switch (_kind) {
      XiaKeyKind.keys => _PickTab.keyboard,
      XiaKeyKind.mouse ||
      XiaKeyKind.scroll ||
      XiaKeyKind.joystick =>
        _PickTab.mouse,
      XiaKeyKind.action => _PickTab.function,
    };
  }

  bool get _canSave {
    switch (_kind) {
      case XiaKeyKind.keys:
        return _keys.isNotEmpty;
      case XiaKeyKind.mouse:
        return _mouse.isNotEmpty;
      case XiaKeyKind.scroll:
        return _scroll != 0;
      case XiaKeyKind.action:
        return _action.isNotEmpty;
      case XiaKeyKind.joystick:
        return _keys.length == 4;
    }
  }

  void _resetBinding() {
    _keys = [];
    _mouse = '';
    _scroll = 0;
    _action = '';
  }

  void _clear() {
    setState(() {
      _resetBinding();
      _kind = XiaKeyKind.keys;
    });
  }

  void _tapKey(String key) {
    setState(() {
      if (_kind != XiaKeyKind.keys) {
        _resetBinding();
        _kind = XiaKeyKind.keys;
      }
      if (_keys.contains(key)) {
        _keys.remove(key);
      } else if (_keys.length >= 4) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(translate('You can add up to 4 keys'))),
        );
      } else {
        _keys.add(key);
      }
    });
  }

  void _selectMouse(String mouse) {
    setState(() {
      _resetBinding();
      _kind = XiaKeyKind.mouse;
      _mouse = mouse;
    });
  }

  void _selectScroll(int scroll) {
    setState(() {
      _resetBinding();
      _kind = XiaKeyKind.scroll;
      _scroll = scroll;
    });
  }

  void _selectAction(String action) {
    setState(() {
      _resetBinding();
      _kind = XiaKeyKind.action;
      _action = action;
    });
  }

  void _selectJoystick(List<String> keys) {
    setState(() {
      _resetBinding();
      _kind = XiaKeyKind.joystick;
      _keys = List.of(keys);
    });
  }

  void _save() {
    if (!_canSave) return;
    final initial = widget.initial;
    final button = XiaKeyButton(
      label: initial?.label ?? '',
      kind: _kind,
      keys: _kind == XiaKeyKind.keys || _kind == XiaKeyKind.joystick
          ? List.of(_keys)
          : const [],
      mouse: _kind == XiaKeyKind.mouse ? _mouse : '',
      scroll: _kind == XiaKeyKind.scroll ? _scroll : 0,
      action: _kind == XiaKeyKind.action ? _action : '',
      x: initial?.x ?? 0.5,
      y: initial?.y ?? 0.38,
      size: initial?.size ?? (_kind == XiaKeyKind.joystick ? 120 : 54),
    );
    Navigator.of(context).pop(button);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      body: SafeArea(
        child: Column(
          children: [
            _topBar(),
            _slotStrip(),
            _tabBar(),
            Expanded(child: _tabContent()),
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Row(
        children: [
          InkWell(
            onTap: () => Navigator.of(context).pop(),
            customBorder: const CircleBorder(),
            child: Container(
              width: 38,
              height: 38,
              decoration:
                  const BoxDecoration(color: _kPanel, shape: BoxShape.circle),
              child: const Icon(Icons.chevron_left,
                  color: Colors.white, size: 24),
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                translate('Tap keys below to add 2-4 corresponding keys'),
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(color: _kMuted, fontSize: 12),
              ),
            ),
          ),
          InkWell(
            onTap: _clear,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Text(translate('Clear'),
                  style: TextStyle(color: Colors.white, fontSize: 14)),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: _canSave ? _save : null,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: _canSave ? _kBlue : const Color(0xFF2A2A2C),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                translate('Save'),
                style: TextStyle(
                  color: _canSave ? Colors.white : _kMuted,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _slotStrip() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: _kPanel,
        borderRadius: BorderRadius.circular(14),
      ),
      child: SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: _slots(),
        ),
      ),
    );
  }

  List<Widget> _slots() {
    if (_kind == XiaKeyKind.keys) {
      return [
        for (final key in _keys)
          _slotChip(xiaKeyLabel(key), () => setState(() => _keys.remove(key))),
        if (_keys.length < 4) _slotPlaceholder(),
      ];
    }
    final String label;
    switch (_kind) {
      case XiaKeyKind.mouse:
        label = xiaMouseLabel(_mouse);
      case XiaKeyKind.scroll:
        label = _scroll >= 0 ? translate('Scroll up') : translate('Scroll down');
      case XiaKeyKind.action:
        label = _action == 'hide' ? translate('Hide all keys') : translate('Keyboard input');
      case XiaKeyKind.joystick:
        label = translate('Joystick {${_keys.map(xiaKeyLabel).join('/')}}');
      case XiaKeyKind.keys:
        label = '';
    }
    return [_slotChip(label, _clear)];
  }

  Widget _slotChip(String label, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minWidth: 64),
          height: 40,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _kCap,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(label,
              style: const TextStyle(color: Colors.white, fontSize: 14)),
        ),
      ),
    );
  }

  Widget _slotPlaceholder() {
    return Container(
      width: 84,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0x66FFFFFF)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(translate('Please add'),
          style: TextStyle(color: _kMuted, fontSize: 13)),
    );
  }

  Widget _tabBar() {
    return Row(
      children: [
        for (final tab in _PickTab.values)
          Expanded(
            child: InkWell(
              onTap: () => setState(() => _tab = tab),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      switch (tab) {
                        _PickTab.keyboard => translate('Main keyboard'),
                        _PickTab.mouse => translate('Mouse buttons & wheel'),
                        _PickTab.function => translate('Function keys'),
                      },
                      style: TextStyle(
                        color: _tab == tab ? Colors.white : _kMuted,
                        fontSize: 14,
                        fontWeight: _tab == tab
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                  Container(
                    height: 2,
                    color: _tab == tab ? _kBlue : Colors.transparent,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _tabContent() {
    switch (_tab) {
      case _PickTab.keyboard:
        return SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _keyboardRows(),
              ),
            ),
          ),
        );
      case _PickTab.mouse:
        return _mouseTab();
      case _PickTab.function:
        return _functionTab();
    }
  }

  List<Widget> _keyboardRows() {
    final fKeys = <Widget>[const SizedBox(width: 2)];
    for (var i = 1; i <= 12; i++) {
      fKeys.add(_key('F$i', 'VK_F$i'));
    }
    return [
      _row(
        main: [const SizedBox(width: 4), _key('Esc', 'VK_ESCAPE', w: 56), ...fKeys],
        right: [_kbdModeToggle()],
      ),
      _row(main: [
        const SizedBox(width: 8),
        _key('`', '`'),
        for (final digit in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'])
          _key(digit, 'VK_$digit'),
        _key('-', 'VK_MINUS'),
        _key('=', 'VK_PLUS'),
        _key('⌫', 'VK_BACK', w: 60),
      ], right: _rightKeys(0)),
      _row(main: [
        _key('Tab', 'VK_TAB', w: 58),
        for (final letter in 'QWERTYUIOP'.split('')) _key(letter, 'VK_$letter'),
        _key('[', 'VK_LBRACKET'),
        _key(']', 'VK_RBRACKET'),
        _key('\\', 'VK_BACKSLASH'),
      ], right: _rightKeys(1)),
      _row(main: [
        _key('Caps', 'VK_CAPITAL', w: 66),
        for (final letter in 'ASDFGHJKL'.split('')) _key(letter, 'VK_$letter'),
        _key(';', 'VK_SEMICOLON'),
        _key("'", 'VK_QUOTE'),
        _key('Enter', 'VK_ENTER', w: 66),
      ], right: _rightKeys(2)),
      _row(main: [
        _key('Shift', 'VK_SHIFT', w: 84),
        for (final letter in 'ZXCVBNM'.split('')) _key(letter, 'VK_$letter'),
        _key(',', 'VK_COMMA'),
        _key('.', '.'),
        _key('/', 'VK_SLASH'),
        _key('Shift', 'VK_SHIFT', w: 84),
      ], right: _rightKeys(3)),
      _row(main: [
        _key('Control', 'VK_CONTROL', w: 62),
        _key('Option', 'VK_MENU', w: 54),
        _key('Command', 'Meta', w: 70),
        _key('Space', 'VK_SPACE', w: 180),
        _key('Command', 'Meta', w: 70),
        _key('Option', 'VK_MENU', w: 54),
        _key('Control', 'VK_CONTROL', w: 62),
      ], right: _rightKeys(4)),
    ];
  }

  Widget _row({required List<Widget> main, required List<Widget> right}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 620,
          child: Row(children: main),
        ),
        const SizedBox(width: 10),
        SizedBox(width: 176, child: Row(children: right)),
      ],
    );
  }

  /// 右侧一列：控制键 / 数字键切换后占 3 行，第 4 行放滚轮旁的数字或 ↑，
  /// 第 5 行固定为方向键。
  List<Widget> _rightKeys(int row) {
    if (row == 3) {
      return _numeric
          ? [
              _key('0', 'VK_NUMPAD0', w: 54),
              _key('.', 'VK_DECIMAL', w: 54),
            ]
          : [_key('↑', 'VK_UP', w: 54)];
    }
    if (row == 4) {
      return [
        _key('←', 'VK_LEFT', w: 54),
        _key('↓', 'VK_DOWN', w: 54),
        _key('→', 'VK_RIGHT', w: 54),
      ];
    }
    if (_numeric) {
      final start = 7 - row * 3;
      return [
        for (var i = 0; i < 3; i++)
          _key('${start + i}', 'VK_NUMPAD${start + i}', w: 54),
      ];
    }
    final labels = [
      ['PrtScr', 'ScrLK', 'Pause'],
      ['Ins', 'Home', 'PgUp'],
      ['Del', 'End', 'PgDn'],
    ][row];
    final keys = [
      ['VK_SNAPSHOT', 'VK_SCROLL', 'VK_PAUSE'],
      ['VK_INSERT', 'VK_HOME', 'VK_PRIOR'],
      ['VK_DELETE', 'VK_END', 'VK_NEXT'],
    ][row];
    return [
      for (var i = 0; i < 3; i++) _key(labels[i], keys[i], w: 54),
    ];
  }

  Widget _kbdModeToggle() {
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Container(
        width: 172,
        height: 44,
        decoration: BoxDecoration(
          color: _kCap,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Expanded(child: _modeHalf(translate('Control keys'), !_numeric)),
            Expanded(child: _modeHalf(translate('Number keys'), _numeric)),
          ],
        ),
      ),
    );
  }

  Widget _modeHalf(String label, bool active) {
    return GestureDetector(
      onTap: () => setState(() => _numeric = !_numeric),
      child: Container(
        margin: const EdgeInsets.all(3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? const Color(0xFF545458) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : _kMuted,
            fontSize: 12,
          ),
        ),
      ),
    );
  }

  Widget _key(String label, String key, {double w = 38, double h = 44}) {
    final selected = _kind == XiaKeyKind.keys && _keys.contains(key);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: InkWell(
        onTap: () => _tapKey(key),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          width: w,
          height: h,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? _kCapHi : _kCap,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ),
    );
  }

  Widget _mouseTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(translate('Wheel')),
          Wrap(
            spacing: 24,
            runSpacing: 16,
            children: [
              _dPad('↑', 'VK_UP', '←', 'VK_LEFT', '↓', 'VK_DOWN', '→',
                  'VK_RIGHT'),
              _dPad('W', 'VK_W', 'A', 'VK_A', 'S', 'VK_S', 'D', 'VK_D'),
            ],
          ),
          const SizedBox(height: 22),
          _SectionTitle(translate('Joystick (drag to steer)')),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _joystickTile(
                  translate('WASD joystick'), const ['VK_W', 'VK_A', 'VK_S', 'VK_D']),
              _joystickTile(translate('Arrow-key joystick'),
                  const ['VK_UP', 'VK_LEFT', 'VK_DOWN', 'VK_RIGHT']),
            ],
          ),
          const SizedBox(height: 22),
          _SectionTitle(translate('Mouse buttons')),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _mouseTile(translate('Left button'), 'left'),
              _mouseTile(translate('Right button'), 'right'),
              _mouseTile(translate('Middle button'), 'middle'),
              _mouseTile(translate('Mouse back button'), 'back'),
              _mouseTile(translate('Mouse forward button'), 'forward'),
            ],
          ),
          const SizedBox(height: 22),
          _SectionTitle(translate('Scroll wheel')),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _scrollTile(translate('Scroll up'), 1),
              _scrollTile(translate('Scroll down'), -1),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dPad(String upLabel, String upKey, String leftLabel, String leftKey,
      String downLabel, String downKey, String rightLabel, String rightKey) {
    return SizedBox(
      width: 190,
      height: 174,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 158,
            height: 158,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x33FFFFFF)),
            ),
          ),
          Positioned(top: 0, child: _key(upLabel, upKey, w: 52, h: 52)),
          Positioned(left: 0, child: _key(leftLabel, leftKey, w: 52, h: 52)),
          Positioned(bottom: 0, child: _key(downLabel, downKey, w: 52, h: 52)),
          Positioned(right: 0, child: _key(rightLabel, rightKey, w: 52, h: 52)),
        ],
      ),
    );
  }

  Widget _joystickTile(String label, List<String> keys) {
    final selected = _kind == XiaKeyKind.joystick &&
        _keys.join(',') == keys.join(',');
    return _choiceTile(label, selected, () => _selectJoystick(keys));
  }

  Widget _mouseTile(String label, String mouse) {
    final selected = _kind == XiaKeyKind.mouse && _mouse == mouse;
    return _choiceTile(label, selected, () => _selectMouse(mouse));
  }

  Widget _scrollTile(String label, int scroll) {
    final selected = _kind == XiaKeyKind.scroll && _scroll == scroll;
    return _choiceTile(label, selected, () => _selectScroll(scroll));
  }

  Widget _choiceTile(String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 106,
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? _kCapHi : _kCap,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label,
            style: const TextStyle(color: Colors.white, fontSize: 14)),
      ),
    );
  }

  Widget _functionTab() {
    final items = <(String, String, String, IconData, bool)>[
      ('hide', translate('Hide all keys'), translate('Hide on-screen keys and keep only this button'), Icons.visibility_off_outlined, true),
      ('keyboard', translate('Keyboard input'), translate('Open the phone keyboard to type'), Icons.keyboard_outlined, true),
      ('', translate('Quick zoom'), translate('Pinch to zoom the screen'), Icons.zoom_in, false),
      ('', translate('Right-click mode'), translate('Long press the screen for right-click'), Icons.mouse_outlined, false),
      ('', translate('Key wheel'), translate('Collect frequently used keys in a wheel'), Icons.album_outlined, false),
      ('', translate('Key list'), translate('Collect frequently used keys in a list'), Icons.list_alt_outlined, false),
      ('', translate('Macro key'), translate('Run a sequence of keys in order'), Icons.auto_awesome_outlined, false),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      child: Column(
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _functionCard(item.$1, item.$2, item.$3, item.$4,
                  item.$5),
            ),
        ],
      ),
    );
  }

  Widget _functionCard(
      String action, String title, String subtitle, IconData icon, bool enabled) {
    final selected = enabled && _kind == XiaKeyKind.action && _action == action;
    return InkWell(
      onTap: enabled
          ? () => _selectAction(action)
          : () => ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(translate('This feature is not supported yet'))),
              ),
      borderRadius: BorderRadius.circular(12),
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? _kCapHi : _kPanel,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 15)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style:
                            const TextStyle(color: _kMuted, fontSize: 12)),
                  ],
                ),
              ),
              if (!enabled)
                Text(translate('Coming soon'),
                    style: TextStyle(color: _kMuted, fontSize: 12))
              else if (selected)
                const Icon(Icons.check_circle, size: 20, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(text,
          style: const TextStyle(color: _kMuted, fontSize: 13)),
    );
  }
}
