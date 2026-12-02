import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/widgets/api_server_warning.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'design/xia_tokens.dart';
import 'theme.dart';
import 'xia_defaults.dart';
import 'xia_login_dialog.dart';
import 'widgets/xia_account.dart';
import 'widgets/xia_feedback.dart';

/// Xia 远程风格的设置弹框：左侧分组列表，账号 / 关于为自定义页，
/// 其余分组复用桌面端设置内容，底部可进入完整的高级设置。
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

enum _XiaPane { account, server, about }

class _XiaNavItem {
  const _XiaNavItem({
    required this.label,
    required this.icon,
    this.tab,
    this.pane,
  });

  final String label;
  final IconData icon;
  final SettingsTabKey? tab;
  final _XiaPane? pane;

  Object get value => tab ?? pane!;
}

final _stockTabs = <SettingsTabKey, _XiaNavItem>{
  SettingsTabKey.general: _XiaNavItem(
      label: translate('General settings'), icon: Icons.tune, tab: SettingsTabKey.general),
  SettingsTabKey.safety: _XiaNavItem(
      label: translate('Security'),
      icon: Icons.enhanced_encryption_outlined,
      tab: SettingsTabKey.safety),
  SettingsTabKey.network:
      _XiaNavItem(label: translate('Network'), icon: Icons.link, tab: SettingsTabKey.network),
  SettingsTabKey.display: _XiaNavItem(
      label: translate('Display'),
      icon: Icons.desktop_windows_outlined,
      tab: SettingsTabKey.display),
  SettingsTabKey.printer: _XiaNavItem(
      label: translate('Printer'), icon: Icons.print_outlined, tab: SettingsTabKey.printer),
};

class _XiaSettingsDialog extends StatefulWidget {
  const _XiaSettingsDialog({required this.initialTab});

  final SettingsTabKey initialTab;

  @override
  State<_XiaSettingsDialog> createState() => _XiaSettingsDialogState();
}

class _XiaSettingsDialogState extends State<_XiaSettingsDialog> {
  late final List<_XiaNavItem> _items = [
    _XiaNavItem(
        label: translate('Account'), icon: Icons.account_circle_outlined, pane: _XiaPane.account),
    _XiaNavItem(
        label: translate('Server'), icon: Icons.dns_outlined, pane: _XiaPane.server),
    for (final tab in DesktopSettingPage.tabKeys)
      if (_stockTabs[tab] != null) _stockTabs[tab]!,
    _XiaNavItem(
        label: translate('About'), icon: Icons.info_outline, pane: _XiaPane.about),
  ];

  late Object _selected = _items
          .any((item) => item.tab == widget.initialTab)
      ? widget.initialTab
      : _items.first.value;

  void _openAdvanced() {
    Navigator.of(context).pop();
    DesktopSettingPage.switch2page(SettingsTabKey.general);
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final size = MediaQuery.of(context).size;
    final width = math.min(800.0, size.width - 64);
    final height = math.min(640.0, size.height - 96);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: width,
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: XiaTheme.surface,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.18),
              blurRadius: 40,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              _titleBar(),
              Divider(height: 1, thickness: 1, color: XiaTheme.divider),
              Expanded(
                child: Row(
                  children: [
                    _sidebar(),
                    VerticalDivider(
                        width: 1, thickness: 1, color: XiaTheme.divider),
                    Expanded(child: _content()),
                  ],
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
      height: 54,
      child: Stack(
        children: [
          Center(
            child: Text(
              translate('Settings'),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: XiaTheme.textPrimary,
              ),
            ),
          ),
          Positioned(
            right: 8,
            top: 9,
            child: IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close,
                  size: 20, color: XiaTheme.textSecondary),
              style: IconButton.styleFrom(hoverColor: XiaColors.hoverTint),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sidebar() {
    return Container(
      width: 180,
      color: XiaColors.surfaceAlt,
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in _items) _navItem(item),
            const Spacer(),
            Divider(height: 18, color: XiaTheme.divider),
            InkWell(
              hoverColor: XiaColors.hoverTint,
              borderRadius: BorderRadius.circular(10),
              onTap: _openAdvanced,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.open_in_new,
                        size: 18, color: XiaTheme.textSecondary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        translate('Advanced settings'),
                        style: TextStyle(
                          color: XiaTheme.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navItem(_XiaNavItem item) {
    final selected = item.value == _selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        hoverColor: XiaColors.hoverTint,
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _selected = item.value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? XiaTheme.accentSoft
                : XiaTheme.accentSoft.withOpacity(0),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                item.icon,
                size: 18,
                color: selected ? XiaTheme.accent : XiaTheme.textSecondary,
              ),
              const SizedBox(width: 10),
              Text(
                item.label,
                style: TextStyle(
                  fontSize: 13,
                  color: selected ? XiaTheme.accent : XiaTheme.textPrimary,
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
    if (_selected is SettingsTabKey) {
      return Center(
        child: SizedBox(
          width: 570,
          child: _XiaSettingsTheme(
            child: DesktopSettingContent(tabKey: _selected as SettingsTabKey),
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: _selected == _XiaPane.account
          ? const _XiaAccountPane()
          : _selected == _XiaPane.server
              ? const _XiaSettingsTheme(child: _XiaServerPane())
              : const _XiaAboutPane(),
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
        visualDensity: VisualDensity.compact,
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
            borderRadius: BorderRadius.circular(XiaRadius.lg),
            side: BorderSide(color: XiaColors.border),
          ),
        ),
        textTheme: base.textTheme.apply(
          bodyColor: XiaColors.textPrimary,
          displayColor: XiaColors.textPrimary,
        ),
        iconTheme: IconThemeData(color: XiaColors.textSecondary),
        dividerTheme: DividerThemeData(
          color: XiaColors.divider,
          thickness: 1,
          space: 1,
        ),
        hoverColor: XiaColors.hoverTint,
        highlightColor: XiaColors.hoverTint,
        splashColor: Colors.transparent,
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            backgroundColor: XiaColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 34),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(XiaRadius.sm),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: XiaColors.textPrimary,
            minimumSize: const Size(0, 34),
            side: BorderSide(color: XiaColors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(XiaRadius.sm),
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: XiaColors.primary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(XiaRadius.sm),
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
        ),
        switchTheme: base.switchTheme.copyWith(
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          trackColor: MaterialStateProperty.resolveWith(
            (states) => states.contains(MaterialState.selected)
                ? XiaColors.primary
                : XiaColors.divider,
          ),
          trackOutlineColor:
              MaterialStateProperty.all(Colors.transparent),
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
      child: MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(0.9)),
        child: child,
      ),
    );
  }
}

class _XiaAccountPane extends StatelessWidget {
  const _XiaAccountPane();

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Obx(() {
      final loggedIn = gFFI.userModel.isLogin;
      final name =
          loggedIn ? gFFI.userModel.displayNameOrUserName : translate('Not signed in');
      final userName = gFFI.userModel.userName.value;
      final initial =
          loggedIn && name.isNotEmpty ? name.substring(0, 1).toUpperCase() : '';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor:
                    loggedIn ? XiaColors.primarySoft : XiaColors.hover,
                child: loggedIn
                    ? Text(
                        initial,
                        style: const TextStyle(
                          color: XiaColors.primary,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    : Icon(Icons.person_outline,
                        color: XiaColors.textTertiary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: XiaColors.textPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      loggedIn ? '@$userName' : translate('Sign in to sync account devices'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: XiaColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (!loggedIn) ...[
            Text(
              translate('After signing in, your computers and phones appear in the device list automatically; no manual ID entry needed.'),
              style: TextStyle(
                color: XiaColors.textSecondary,
                fontSize: 13,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: () async {
                  final ok = await xiaLoginDialog(context);
                  if (ok == true) {
                    xiaToast(translate('Signed in'));
                  }
                },
                style: FilledButton.styleFrom(
                  backgroundColor: XiaColors.primary,
                  minimumSize: const Size(120, 40),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(translate('Login / Register')),
              ),
            ),
          ] else
            Row(
              children: [
                OutlinedButton(
                  onPressed: () => xiaRefreshDevices(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: XiaColors.textPrimary,
                    side: BorderSide(color: XiaColors.border),
                    minimumSize: const Size(104, 40),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(translate('Refresh devices')),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: () async {
                    if (!await xiaConfirmLogout(context)) {
                      return;
                    }
                    await gFFI.userModel.logOut();
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: XiaColors.danger,
                    side: const BorderSide(color: XiaColors.danger),
                    minimumSize: const Size(104, 40),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(translate('Sign out')),
                ),
              ],
            ),
          const SizedBox(height: 24),
          Divider(height: 1, color: XiaColors.divider),
          const SizedBox(height: 16),
          Text(
            translate('Account data is stored on the self-hosted account server; local remote passwords are never uploaded.'),
            style: TextStyle(
              color: XiaColors.textTertiary,
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ],
      );
    });
  }
}

class _XiaAboutPane extends StatelessWidget {
  const _XiaAboutPane();

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: XiaColors.primarySoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.desktop_windows,
                  color: XiaColors.primary, size: 26),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  translate('Xia Remote'),
                  style: TextStyle(
                    color: XiaColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  translate('Secure, smooth remote desktop'),
                  style:
                      TextStyle(color: XiaColors.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 20),
        _row(translate('Version'), version),
        _divider(),
        _row(
          translate('Local ID'),
          gFFI.serverModel.serverId.text,
          onTap: () {
            Clipboard.setData(
                ClipboardData(text: gFFI.serverModel.serverId.text));
            xiaToast(translate('Copied'));
          },
        ),
        _divider(),
        _row(translate('Help and feedback'), '',
            onTap: () => launchUrlString('https://rustdesk.com/docs/')),
        _divider(),
        _row(translate('Privacy policy'), '',
            onTap: () => launchUrlString('https://rustdesk.com/privacy.html')),
      ],
    );
  }

  Widget _row(String label, String value, {VoidCallback? onTap}) {
    return InkWell(
      hoverColor: XiaColors.hoverTint,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                    color: XiaColors.textPrimary, fontSize: 14),
              ),
            ),
            Text(
              value,
              style:
                  TextStyle(color: XiaColors.textSecondary, fontSize: 13),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right,
                  size: 18, color: XiaColors.textTertiary),
            ],
          ],
        ),
      ),
    );
  }

  Widget _divider() =>
      Divider(height: 1, thickness: 1, color: XiaColors.divider);
}

class _XiaServerPane extends StatefulWidget {
  const _XiaServerPane();

  @override
  State<_XiaServerPane> createState() => _XiaServerPaneState();
}

class _XiaServerPaneState extends State<_XiaServerPane> {
  late final _idCtrl = TextEditingController(
      text: bind.mainGetOptionSync(key: 'custom-rendezvous-server'));
  late final _relayCtrl =
      TextEditingController(text: bind.mainGetOptionSync(key: 'relay-server'));
  late final _apiCtrl =
      TextEditingController(text: bind.mainGetOptionSync(key: 'api-server'));
  late final _keyCtrl =
      TextEditingController(text: bind.mainGetOptionSync(key: 'key'));

  final _idMsg = ''.obs;
  final _relayMsg = ''.obs;
  final _apiMsg = ''.obs;
  bool _saving = false;

  @override
  void dispose() {
    _idCtrl.dispose();
    _relayCtrl.dispose();
    _apiCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    _idMsg.value = '';
    _relayMsg.value = '';
    _apiMsg.value = '';
    final ok = await setServerConfig(
      [_idCtrl, _relayCtrl, _apiCtrl, _keyCtrl],
      [_idMsg, _relayMsg, _apiMsg],
      ServerConfig(
        idServer: _idCtrl.text,
        relayServer: _relayCtrl.text,
        apiServer: _apiCtrl.text,
        key: _keyCtrl.text,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    xiaToast(translate(ok ? 'Successful' : 'Failed'));
  }

  void _resetToDefaults() {
    setState(() {
      _idCtrl.text = xiaDefaultServer;
      _relayCtrl.text = xiaDefaultServer;
      _apiCtrl.text = xiaDefaultApiServer;
      _keyCtrl.text = xiaDefaultServerKey;
      _idMsg.value = '';
      _relayMsg.value = '';
      _apiMsg.value = '';
    });
  }

  Widget _field(String label, TextEditingController controller, String error,
      {bool autofocus = false}) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: TextInputType.visiblePassword,
      textCapitalization: TextCapitalization.none,
      autocorrect: false,
      enableSuggestions: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      enableIMEPersonalizedLearning: false,
      spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
      decoration: InputDecoration(
        labelText: label,
        errorText: error.isEmpty ? null : error,
        isDense: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: XiaColors.primarySoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.dns_outlined,
                  color: XiaColors.primary, size: 26),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  translate('Server'),
                  style: TextStyle(
                    color: XiaColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  translate('ID/Relay Server'),
                  style:
                      TextStyle(color: XiaColors.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 20),
        Obx(
          () => Column(
            children: [
              _field(translate('ID Server'), _idCtrl, _idMsg.value,
                  autofocus: true),
              const SizedBox(height: 12),
              _field(translate('Relay Server'), _relayCtrl, _relayMsg.value),
              const SizedBox(height: 12),
              _field(translate('API Server'), _apiCtrl, _apiMsg.value),
              ApiServerWarning(
                controller: _apiCtrl,
                idController: _idCtrl,
                message: translate('api_server_connection_tip'),
                emptyMessage: translate('api_server_empty_tip'),
              ),
              const SizedBox(height: 12),
              _field('Key', _keyCtrl, ''),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            OutlinedButton(
              onPressed: _saving ? null : _resetToDefaults,
              style: OutlinedButton.styleFrom(
                foregroundColor: XiaColors.textPrimary,
                side: BorderSide(color: XiaColors.border),
                minimumSize: const Size(0, 40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(translate('Reset to defaults')),
            ),
            const Spacer(),
            FilledButton(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: XiaColors.primary,
                minimumSize: const Size(120, 40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(translate('Save')),
            ),
          ],
        ),
        if (_saving) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(minHeight: 2),
        ],
      ],
    );
  }
}
