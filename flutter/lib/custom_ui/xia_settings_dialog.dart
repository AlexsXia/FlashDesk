import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/desktop/pages/desktop_keyboard_shortcuts_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_shortcut_translation_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/shortcut_model.dart';
import 'package:flutter_hbb/models/shortcut_translation_model.dart';
import 'package:url_launcher/url_launcher.dart';

import 'design/xia_tokens.dart';
import 'mobile/xia_server_address_dialog.dart';
import 'xia_autostart.dart';
import 'xia_server_options.dart';
import 'xia_settings_style.dart';
import 'xia_update_dialog.dart';
import 'widgets/xia_feedback.dart';

/// Xia 远程风格的设置弹框：顶部图标标签栏，常规 / 安全 / 键盘 / 网络 / 显示，
/// 设置项复用桌面端设置内容，并以 Xia 卡片与开关的样式呈现。
Future<void> showXiaSettingsDialog(
  BuildContext context, {
  SettingsTabKey initialTab = SettingsTabKey.general,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withOpacity(0.32),
    builder: (_) => _XiaSettingsDialog(initialTab: initialTab),
  );
}

enum _XiaPane { keyboard, permissions }

class _XiaTab {
  const _XiaTab({
    required this.label,
    required this.icon,
    required this.value,
    this.width = 52,
  });

  final String label;
  final IconData icon;
  final Object value;
  final double width;
}

class _XiaSettingsDialog extends StatefulWidget {
  const _XiaSettingsDialog({required this.initialTab});

  final SettingsTabKey initialTab;

  @override
  State<_XiaSettingsDialog> createState() => _XiaSettingsDialogState();
}

class _XiaSettingsDialogState extends State<_XiaSettingsDialog> {
  late final List<_XiaTab> _tabs = [
    if (DesktopSettingPage.tabKeys.contains(SettingsTabKey.general))
      _XiaTab(
          label: translate('General'),
          icon: Icons.settings_outlined,
          value: SettingsTabKey.general),
    if (isMacOS)
      _XiaTab(
          label: translate('Permissions'),
          icon: Icons.verified_user_outlined,
          value: _XiaPane.permissions,
          width: 70),
    if (DesktopSettingPage.tabKeys.contains(SettingsTabKey.safety))
      _XiaTab(
          label: translate('Security'),
          icon: Icons.lock_outline,
          value: SettingsTabKey.safety),
    if (!bind.isIncomingOnly())
      _XiaTab(
          label: translate('Keyboard'),
          icon: Icons.keyboard_alt_outlined,
          value: _XiaPane.keyboard),
    if (DesktopSettingPage.tabKeys.contains(SettingsTabKey.network))
      _XiaTab(
          label: translate('Network'),
          icon: Icons.public,
          value: SettingsTabKey.network),
    if (DesktopSettingPage.tabKeys.contains(SettingsTabKey.display))
      _XiaTab(
          label: translate('Display'),
          icon: Icons.desktop_windows_outlined,
          value: SettingsTabKey.display),
    if (DesktopSettingPage.tabKeys.contains(SettingsTabKey.printer))
      _XiaTab(
          label: translate('Printer'),
          icon: Icons.print_outlined,
          value: SettingsTabKey.printer),
  ];

  late Object _selected = _tabs.any((tab) => tab.value == widget.initialTab)
      ? widget.initialTab
      : _tabs.first.value;

  @override
  void initState() {
    super.initState();
    XiaSettingsStyle.active = true;
  }

  @override
  void dispose() {
    XiaSettingsStyle.active = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final size = MediaQuery.of(context).size;
    final width = math.min(760.0, size.width - 120);
    final maxHeight = math.min(560.0, size.height - 110);
    // Short panes shrink the dialog to their content instead of leaving an
    // empty page under the last card.
    double height = maxHeight;
    if (_selected == _XiaPane.keyboard) {
      height = math.min(250.0, maxHeight);
    } else if (_selected == _XiaPane.permissions) {
      height = math.min(380.0, maxHeight);
    } else if (_selected == SettingsTabKey.network) {
      height = math.min(440.0, maxHeight);
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        width: width,
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: XiaColors.surface,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.22),
              blurRadius: 56,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              _titleBar(),
              _tabBar(),
              Divider(height: 1, thickness: 1, color: XiaColors.divider),
              Expanded(
                child: Container(
                  color: XiaColors.settingsPage,
                  child: _content(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _titleBar() {
    return SizedBox(
      height: 40,
      child: Stack(
        children: [
          Center(
            child: Text(
              translate('Settings'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: XiaColors.textPrimary,
              ),
            ),
          ),
          Positioned(
            left: 18,
            top: 14,
            child: Row(
              children: [
                _trafficLight(const Color(0xFFFF5F57), close: true),
                const SizedBox(width: 7),
                _trafficLight(const Color(0xFFE3E3E5)),
                const SizedBox(width: 7),
                _trafficLight(const Color(0xFFE3E3E5)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _trafficLight(Color color, {bool close = false}) {
    return GestureDetector(
      onTap: close ? () => Navigator.of(context).pop() : null,
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }

  Widget _tabBar() {
    return SizedBox(
      height: 60,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [for (final tab in _tabs) _tabItem(tab)],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabItem(_XiaTab tab) {
    final selected = tab.value == _selected;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selected = tab.value),
        child: Container(
          width: tab.width,
          height: 52,
          decoration: BoxDecoration(
            color: selected ? XiaColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(tab.icon,
                  size: 20,
                  color: selected ? XiaColors.primary : XiaColors.textPrimary),
              const SizedBox(height: 3),
              Text(
                tab.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: selected ? XiaColors.primary : XiaColors.textPrimary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content() {
    final selected = _selected;
    if (selected == _XiaPane.keyboard) {
      return const _XiaKeyboardPane();
    }
    if (selected == _XiaPane.permissions) {
      return const _XiaPermissionsPane();
    }
    final tab = selected as SettingsTabKey;
    if (tab == SettingsTabKey.general && isMacOS) {
      return Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(22, 10, 22, 4),
            child: _XiaAutostartCard(),
          ),
          Expanded(child: _stockPane(tab, top: 0)),
        ],
      );
    }
    if (tab == SettingsTabKey.general && isWindows && bind.mainIsInstalled()) {
      return Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(22, 10, 22, 4),
            child: _XiaUninstallCard(),
          ),
          Expanded(child: _stockPane(tab, top: 0)),
        ],
      );
    }
    if (tab == SettingsTabKey.network) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 22, 4),
            child: _XiaServerCard(),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(22, 0, 22, 4),
            child: _XiaUpdateSourceCard(),
          ),
          Expanded(child: _stockPane(tab, top: 0)),
        ],
      );
    }
    return _stockPane(tab, top: 10);
  }

  Widget _stockPane(SettingsTabKey tab, {required double top}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(22, top, 22, 0),
      child: _XiaSettingsTheme(child: DesktopSettingContent(tabKey: tab)),
    );
  }
}

/// Re-skins the stock setting panes with the Xia palette, without touching the
/// shared widgets used by the classic desktop settings page.
class _XiaSettingsTheme extends StatelessWidget {
  const _XiaSettingsTheme({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final base = Theme.of(context);
    final extensions = [
      for (final extension in base.extensions.values)
        if (extension is ColorThemeExtension)
          extension.copyWith(
            border: XiaColors.border,
            border2: XiaColors.border,
            divider: XiaColors.divider,
            highlight: XiaColors.hoverTint,
          )
        else
          extension,
    ];
    return Theme(
      data: base.copyWith(
        visualDensity: VisualDensity.standard,
        colorScheme: base.colorScheme.copyWith(
          primary: XiaColors.primary,
          surface: XiaColors.surface,
          background: XiaColors.background,
          onSurface: XiaColors.textPrimary,
          outline: XiaColors.border,
        ),
        canvasColor: XiaColors.surface,
        cardTheme: base.cardTheme.copyWith(
          color: XiaColors.surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: XiaColors.border),
          ),
        ),
        textTheme: base.textTheme.apply(
          bodyColor: XiaColors.textPrimary,
          displayColor: XiaColors.textPrimary,
        ),
        iconTheme: IconThemeData(color: XiaColors.textSecondary),
        dividerTheme: DividerThemeData(
          color: XiaColors.border,
          thickness: 1,
          space: 1,
        ),
        hoverColor: XiaColors.hoverTint,
        highlightColor: XiaColors.hoverTint,
        splashColor: Colors.transparent,
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            backgroundColor: XiaColors.settingsButton,
            foregroundColor: XiaColors.textPrimary,
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: XiaColors.textPrimary,
            minimumSize: const Size(0, 30),
            side: BorderSide(color: XiaColors.border),
            textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: XiaColors.primary,
            textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        radioTheme: base.radioTheme.copyWith(
          fillColor: MaterialStateProperty.resolveWith(
            (states) => states.contains(MaterialState.selected)
                ? XiaColors.primary
                : XiaColors.border,
          ),
          overlayColor: MaterialStateProperty.all(Colors.transparent),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        checkboxTheme: base.checkboxTheme.copyWith(
          fillColor: MaterialStateProperty.resolveWith(
            (states) => states.contains(MaterialState.selected)
                ? XiaColors.primary
                : Colors.transparent,
          ),
          checkColor: MaterialStateProperty.all(Colors.white),
          side: BorderSide(color: XiaColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
          ),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        switchTheme: base.switchTheme.copyWith(
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          trackColor: MaterialStateProperty.resolveWith(
            (states) => states.contains(MaterialState.selected)
                ? XiaColors.primary
                : XiaColors.divider,
          ),
          trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
          thumbColor: MaterialStateProperty.resolveWith(
            (states) => states.contains(MaterialState.selected)
                ? Colors.white
                : XiaColors.surface,
          ),
        ),
        inputDecorationTheme: base.inputDecorationTheme.copyWith(
          filled: true,
          fillColor: XiaColors.background,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(XiaRadius.sm + 2),
            borderSide: BorderSide(color: XiaColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(XiaRadius.sm + 2),
            borderSide: BorderSide(color: XiaColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(XiaRadius.sm + 2),
            borderSide: BorderSide(color: XiaColors.primary),
          ),
        ),
        extensions: extensions,
      ),
      child: child,
    );
  }
}

class _XiaKeyboardPane extends StatefulWidget {
  const _XiaKeyboardPane();

  @override
  State<_XiaKeyboardPane> createState() => _XiaKeyboardPaneState();
}

class _XiaKeyboardPaneState extends State<_XiaKeyboardPane> {
  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final enabled = ShortcutModel.isEnabled();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
      child: _XiaCardBox(
        children: [
          _XiaSwitchRow(
            label: translate('Enable keyboard shortcuts in remote session'),
            value: enabled,
            onChanged: (value) async {
              await ShortcutModel.setEnabled(value);
              if (mounted) setState(() {});
            },
          ),
          if (enabled) ...[
            _xiaDivider(),
            _XiaSwitchRow(
              label: translate('Pass-through to remote'),
              value: ShortcutModel.isPassThrough(),
              onChanged: (value) async {
                await ShortcutModel.setPassThrough(value);
                if (mounted) setState(() {});
              },
            ),
          ],
          _xiaDivider(),
          InkWell(
            hoverColor: XiaColors.hoverTint,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const DesktopKeyboardShortcutsPage()),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      translate('Configure shortcuts...'),
                      style: TextStyle(
                          fontSize: 13, color: XiaColors.textPrimary),
                    ),
                  ),
                  Icon(Icons.chevron_right,
                      size: 16, color: XiaColors.textTertiary),
                ],
              ),
            ),
          ),
          _xiaDivider(),
          _XiaSwitchRow(
            label: translate(
                'Translate common shortcuts for the remote system'),
            value: ShortcutTranslationModel.isEnabled(),
            onChanged: (value) async {
              await ShortcutTranslationModel.setEnabled(value);
              if (mounted) setState(() {});
            },
          ),
          _xiaDivider(),
          InkWell(
            hoverColor: XiaColors.hoverTint,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const DesktopShortcutTranslationPage()),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      translate('Configure mapping...'),
                      style: TextStyle(
                          fontSize: 13, color: XiaColors.textPrimary),
                    ),
                  ),
                  Icon(Icons.chevron_right,
                      size: 16, color: XiaColors.textTertiary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _XiaPermissionsPane extends StatefulWidget {
  const _XiaPermissionsPane();

  @override
  State<_XiaPermissionsPane> createState() => _XiaPermissionsPaneState();
}

class _XiaPermissionsPaneState extends State<_XiaPermissionsPane> {
  bool _screenRecording = false;
  bool _accessibility = false;
  bool _inputMonitoring = false;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _refreshTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _refresh();
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _refresh() {
    if (!isMacOS) {
      return;
    }
    final screenRecording = bind.mainIsCanScreenRecording(prompt: false);
    final accessibility = bind.mainIsProcessTrusted(prompt: false);
    final inputMonitoring = bind.mainIsCanInputMonitoring(prompt: false);
    if (!mounted ||
        (screenRecording == _screenRecording &&
            accessibility == _accessibility &&
            inputMonitoring == _inputMonitoring)) {
      return;
    }
    setState(() {
      _screenRecording = screenRecording;
      _accessibility = accessibility;
      _inputMonitoring = inputMonitoring;
    });
  }

  Future<void> _configureScreenRecording() async {
    bind.mainIsCanScreenRecording(prompt: true);
    await launchUrl(Uri.parse(
        'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
  }

  Future<void> _configureAccessibility() async {
    bind.mainIsProcessTrusted(prompt: true);
    await launchUrl(Uri.parse(
        'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility'));
  }

  Future<void> _configureInputMonitoring() async {
    bind.mainIsCanInputMonitoring(prompt: true);
    await launchUrl(Uri.parse(
        'x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent'));
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final allGranted = _screenRecording && _accessibility && _inputMonitoring;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _statusCard(allGranted),
          _XiaCardBox(children: [
            _permissionRow(
              icon: Icons.monitor_outlined,
              title: translate('Screen Recording'),
              description:
                  translate('Required to view the screen of this Mac.'),
              granted: _screenRecording,
              onConfigure: () => unawaited(_configureScreenRecording()),
            ),
            _xiaDivider(),
            _permissionRow(
              icon: Icons.mouse_outlined,
              title: translate('Accessibility'),
              description: translate(
                  'Required to control the mouse and keyboard. Without it, you can see the screen but cannot operate.'),
              granted: _accessibility,
              onConfigure: () => unawaited(_configureAccessibility()),
            ),
            _xiaDivider(),
            _permissionRow(
              icon: Icons.keyboard_outlined,
              title: translate('Input Monitoring'),
              description: translate('Required to receive keyboard input.'),
              granted: _inputMonitoring,
              onConfigure: () => unawaited(_configureInputMonitoring()),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
            child: Text(
              translate(
                  'Restart the app after granting Screen Recording for it to take effect.'),
              style: TextStyle(
                fontSize: 11,
                color: XiaColors.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusCard(bool allGranted) {
    final color = allGranted ? XiaColors.success : XiaColors.warningInk;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: allGranted
            ? XiaColors.success.withOpacity(0.10)
            : XiaColors.warningSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: allGranted
                ? XiaColors.success.withOpacity(0.25)
                : XiaColors.warningBorder),
      ),
      child: Row(
        children: [
          Icon(
            allGranted
                ? Icons.check_circle_rounded
                : Icons.warning_amber_rounded,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              allGranted
                  ? translate('All required permissions are granted')
                  : translate(
                      'Some permissions are missing. Remote control may not work.'),
              style: TextStyle(fontSize: 13, color: XiaColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _permissionRow({
    required IconData icon,
    required String title,
    required String description,
    required bool granted,
    required VoidCallback onConfigure,
  }) {
    final color = granted ? XiaColors.success : XiaColors.danger;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: XiaColors.textSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: XiaColors.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.10),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        granted
                            ? translate('Granted')
                            : translate('Not granted'),
                        style: TextStyle(fontSize: 11, color: color),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12,
                    color: XiaColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: _XiaGrayButton(
              label: translate('Configure'),
              onTap: onConfigure,
            ),
          ),
        ],
      ),
    );
  }
}

class _XiaAutostartCard extends StatefulWidget {
  const _XiaAutostartCard();

  @override
  State<_XiaAutostartCard> createState() => _XiaAutostartCardState();
}

class _XiaAutostartCardState extends State<_XiaAutostartCard> {
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    _enabled = xiaAutostartEnabled();
  }

  Future<void> _toggle(bool value) async {
    try {
      await xiaSetAutostart(value);
    } catch (e) {
      debugPrint('Failed to update autostart: $e');
    }
    if (mounted) {
      setState(() => _enabled = xiaAutostartEnabled());
    }
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return _XiaCardBox(
      children: [
        _XiaSwitchRow(
          label: translate('Start on boot'),
          value: _enabled,
          onChanged: _toggle,
        ),
      ],
    );
  }
}

class _XiaUninstallCard extends StatelessWidget {
  const _XiaUninstallCard();

  Future<void> _uninstall(BuildContext context) async {
    final appName = bind.mainGetAppNameSync();
    final confirmed = await showXiaConfirm(
      context,
      title: '${translate('Uninstall')} $appName',
      message: translate(
          'The app will close and be removed, including its service and startup entry.'),
      confirmText: translate('Uninstall'),
      danger: true,
    );
    if (!confirmed || !context.mounted) return;
    try {
      await Process.start(
        Platform.resolvedExecutable,
        ['--uninstall'],
        mode: ProcessStartMode.detached,
      );
    } catch (e) {
      debugPrint('Failed to start uninstaller: $e');
      if (context.mounted) xiaToast(translate('Failed to uninstall'));
    }
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final appName = bind.mainGetAppNameSync();
    return _XiaCardBox(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${translate('Uninstall')} $appName',
                      style: TextStyle(
                          fontSize: 13, color: XiaColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      translate('Remove the app, its service and startup entry'),
                      style: TextStyle(
                          fontSize: 12, color: XiaColors.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _XiaGrayButton(
                label: translate('Uninstall'),
                onTap: () => unawaited(_uninstall(context)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _XiaServerCard extends StatefulWidget {
  const _XiaServerCard();

  @override
  State<_XiaServerCard> createState() => _XiaServerCardState();
}

class _XiaServerCardState extends State<_XiaServerCard> {
  Future<void> _change() async {
    if (await showXiaServerAddressDialog(context) && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return _XiaCardBox(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      translate('Server'),
                      style: TextStyle(
                          fontSize: 13, color: XiaColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      xiaCurrentServerAddress(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12, color: XiaColors.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _XiaGrayButton(label: translate('Change'), onTap: _change),
            ],
          ),
        ),
      ],
    );
  }
}

class _XiaUpdateSourceCard extends StatefulWidget {
  const _XiaUpdateSourceCard();

  @override
  State<_XiaUpdateSourceCard> createState() => _XiaUpdateSourceCardState();
}

class _XiaUpdateSourceCardState extends State<_XiaUpdateSourceCard> {
  Future<void> _change() async {
    if (await showXiaUpdateSourceDialog(context) && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return _XiaCardBox(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      translate('Update source'),
                      style: TextStyle(
                          fontSize: 13, color: XiaColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      xiaUpdateSourceLabel(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12, color: XiaColors.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _XiaGrayButton(label: translate('Change'), onTap: _change),
            ],
          ),
        ),
      ],
    );
  }
}

class _XiaCardBox extends StatelessWidget {
  const _XiaCardBox({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: XiaColors.settingsCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: XiaColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _XiaSwitchRow extends StatelessWidget {
  const _XiaSwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 13, color: XiaColors.textPrimary),
              ),
            ),
            _xiaSettingsSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

Widget _xiaSettingsSwitch({
  required bool value,
  required ValueChanged<bool>? onChanged,
}) {
  return SizedBox(
    width: 44,
    height: 28,
    child: FittedBox(
      fit: BoxFit.contain,
      child: Switch(
        value: value,
        onChanged: onChanged,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
  );
}

class _XiaGrayButton extends StatelessWidget {
  const _XiaGrayButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: XiaColors.settingsButton,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 13, color: XiaColors.textPrimary),
        ),
      ),
    );
  }
}

Widget _xiaDivider() => Divider(
      height: 1,
      thickness: 1,
      color: XiaColors.border,
    );
