// Controlled-side session chrome. The host machine shows a small capsule at
// the top-right corner instead of the full connection manager window; tapping
// it widens the capsule into a row of small action buttons, and hovering a
// button shows its name in the capsule. The CM process and its IPC are
// unchanged, only the window shape and this UI change.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../custom_ui/design/xia_tokens.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';
import '../../utils/platform_channel.dart';
import '../widgets/windows_cm_window_position.dart';
import 'server_page.dart';

/// Whether the capsule is expanded into the button row. main.dart resets it
/// when the window is shown again, so the window size and the UI always agree.
final ValueNotifier<bool> cmCapsuleExpanded = ValueNotifier<bool>(false);

/// Window size the capsule wants for its current state. main.dart re-applies
/// it after showing the window so a startup resize cannot override the
/// automatic expansion of a pending connection.
final ValueNotifier<Size> cmCapsuleDesiredSize =
    ValueNotifier<Size>(kCmCapsuleWindowSize);

const double _kCollapsedHeight = 32;
const double _kCollapsedMinWidth = 96;
const double _kExpandedWidth = 200;
const double _kExpandedHeaderHeight = 18;
const double _kExpandedPadding = 6;
const double _kExpandedGap = 6;
const double _kButtonExtent = 32;
const double _kButtonGap = 8;
const int _kButtonColumns = 3;
const double _kScreenMargin = 8;

/// Set once the user drags the capsule, so later resizes keep its position
/// instead of snapping back to the top-right corner.
bool _cmCapsuleMoved = false;

Future<void> resizeCmCapsuleWindow(Size size) async {
  if (isWindows) {
    await setWindowsCmWindowBounds(size,
        keepPosition: _cmCapsuleMoved, margin: _kScreenMargin);
    await RdPlatformChannel.instance.refreshCmWindowRegion();
  } else if (_cmCapsuleMoved) {
    final bounds = await windowManager.getBounds();
    await windowManager.setBounds(Rect.fromLTWH(
        bounds.right - size.width, bounds.top, size.width, size.height));
  } else {
    await windowManager.setSizeAlignment(size, Alignment.topRight);
  }
}

class CmCapsulePage extends StatefulWidget {
  const CmCapsulePage({Key? key}) : super(key: key);

  @override
  State<CmCapsulePage> createState() => _CmCapsulePageState();
}

class _CapsuleButton {
  const _CapsuleButton({
    required this.icon,
    required this.label,
    this.onTap,
    this.toggle,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// Permission state for toggle buttons; null for plain action buttons.
  final bool? toggle;
  final Color? color;
}

class _CmCapsulePageState extends State<CmCapsulePage> with WindowListener {
  int _selectedId = -1;
  int _pendingAutoExpandId = -1;
  Size? _requestedWindowSize = kCmCapsuleWindowSize;

  _CmCapsulePageState() {
    gFFI.ffiModel.updateEventListener(gFFI.sessionId, "");
  }

  @override
  void initState() {
    windowManager.addListener(this);
    gFFI.serverModel.updateClientState();
    super.initState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() {
    Future.wait([
      gFFI.serverModel.closeAll(byOperator: !isLinux),
      gFFI.close(),
    ]).then((_) {
      if (isMacOS) {
        RdPlatformChannel.instance.terminate();
      } else {
        windowManager.setPreventClose(false);
        windowManager.close();
      }
    });
    super.onWindowClose();
  }

  Client? _currentClient(ServerModel model) {
    if (model.clients.isEmpty) return null;
    final index = model.clients.indexWhere((c) => c.id == _selectedId);
    return model.clients[index < 0 ? 0 : index];
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(
        builder: (context, model, child) {
          final client = _currentClient(model);
          _maybeAutoExpand(client);
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: ClipRect(
              child: ValueListenableBuilder<bool>(
                valueListenable: cmCapsuleExpanded,
                builder: (context, expanded, _) {
                  _syncWindowSize(expanded, model, client);
                  return expanded
                      ? _buildExpanded(model, client)
                      : _buildCollapsed(model, client);
                },
              ),
            ),
          );
        },
      ),
    );
  }

  void _syncWindowSize(bool expanded, ServerModel model, Client? client) {
    final size = expanded
        ? _expandedSize(model, client)
        : Size(_collapsedWidth(model, client), _kCollapsedHeight);
    if (size == _requestedWindowSize) return;
    _requestedWindowSize = size;
    cmCapsuleDesiredSize.value = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // A post-frame callback registered after this one (auto-expand) may have
      // changed the desired size in the same frame; apply the latest one so a
      // stale collapsed resize cannot shrink the window back.
      resizeCmCapsuleWindow(cmCapsuleDesiredSize.value);
    });
  }

  void _maybeAutoExpand(Client? client) {
    if (client == null ||
        client.authorized ||
        client.disconnected ||
        client.id == _pendingAutoExpandId) {
      return;
    }
    _pendingAutoExpandId = client.id;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || cmCapsuleExpanded.value) return;
      final current = _currentClient(gFFI.serverModel);
      if (current == null || current.authorized || current.disconnected) return;
      final size = _expandedSize(gFFI.serverModel, current);
      _requestedWindowSize = size;
      cmCapsuleDesiredSize.value = size;
      await resizeCmCapsuleWindow(size);
      if (!mounted) return;
      cmCapsuleExpanded.value = true;
      // A resize chain started earlier (startup show) can land after the one
      // above; re-apply once the expanded frame is up so the window ends at
      // the size the expanded UI needs.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        resizeCmCapsuleWindow(cmCapsuleDesiredSize.value);
      });
    });
  }

  double _collapsedWidth(ServerModel model, Client? client) {
    final painter = TextPainter(
      text: TextSpan(
        text: _summary(model, client),
        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    final disconnect =
        client != null && client.authorized && !client.disconnected;
    // Paddings, dot and gaps, plus the icon button when connected; the extra
    // slack covers measurement vs. text rendering differences.
    final fixed = disconnect ? 64.0 : 40.0;
    return (fixed + painter.width)
        .clamp(_kCollapsedMinWidth, _kExpandedWidth)
        .toDouble();
  }

  Widget _buildCollapsedDisconnectButton(Client client) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => checkClickTime(
            client.id, () => bind.cmCloseConnection(connId: client.id)),
        hoverColor: XiaColors.danger.withOpacity(0.08),
        child: SizedBox(
          width: 20,
          height: 20,
          child: Icon(Icons.power_settings_new,
              size: 14, color: XiaColors.danger),
        ),
      ),
    );
  }

  Size _expandedSize(ServerModel model, Client? client) {
    final rows = _buttonRows(_buttons(model, client).length);
    return Size(_kExpandedWidth, _expandedHeight(rows));
  }

  int _buttonRows(int count) {
    final rows = (count + _kButtonColumns - 1) ~/ _kButtonColumns;
    return rows < 1 ? 1 : rows;
  }

  double _expandedHeight(int rows) {
    return _kExpandedPadding * 2 +
        _kExpandedHeaderHeight +
        _kExpandedGap +
        rows * _kButtonExtent +
        (rows - 1) * _kButtonGap;
  }

  BoxDecoration _decoration(double radius) {
    return BoxDecoration(
      color: XiaColors.surface,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: XiaColors.border),
    );
  }

  Color _dotColor(Client? client) {
    if (client == null) return XiaColors.offline;
    if (!client.authorized) return XiaColors.warning;
    if (client.disconnected) return XiaColors.offline;
    return XiaColors.success;
  }

  Widget _dot(Client? client) {
    return Container(
      width: 7,
      height: 7,
      decoration:
          BoxDecoration(color: _dotColor(client), shape: BoxShape.circle),
    );
  }

  String _clientLabel(ServerModel model, Client client) {
    final extra =
        model.clients.length > 1 ? ' +${model.clients.length - 1}' : '';
    return '${client.name}$extra';
  }

  String _summary(ServerModel model, Client? client) {
    if (client == null) return translate('Waiting');
    if (client.authorized && !client.disconnected) {
      return _clientLabel(model, client);
    }
    final status = !client.authorized
        ? '${translate("Request access to your device")}...'
        : translate('Disconnected');
    return '${_clientLabel(model, client)} · $status';
  }

  Future<void> _toggleExpanded(bool expanded) async {
    final model = gFFI.serverModel;
    final client = _currentClient(model);
    if (expanded) {
      // Grow the window first so the button row fits on its first frame.
      final size = _expandedSize(model, client);
      _requestedWindowSize = size;
      cmCapsuleDesiredSize.value = size;
      await resizeCmCapsuleWindow(size);
      if (!mounted) return;
      cmCapsuleExpanded.value = true;
    } else {
      cmCapsuleExpanded.value = false;
      _requestedWindowSize = kCmCapsuleWindowSize;
      cmCapsuleDesiredSize.value = kCmCapsuleWindowSize;
      await resizeCmCapsuleWindow(kCmCapsuleWindowSize);
    }
  }

  Future<void> _startDragging() async {
    _cmCapsuleMoved = true;
    try {
      if (isMacOS) {
        await RdPlatformChannel.instance.startCmWindowDragging();
      } else {
        await windowManager.startDragging();
      }
    } catch (e) {
      debugPrint('Failed to drag the CM capsule: $e');
    }
  }

  void _selectNextClient(ServerModel model) {
    if (model.clients.length < 2) return;
    final index = model.clients.indexWhere((c) => c.id == _selectedId);
    final next = model.clients[(index + 1) % model.clients.length];
    setState(() => _selectedId = next.id);
  }

  Widget _buildCollapsed(ServerModel model, Client? client) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleExpanded(true),
      onPanStart: (_) => _startDragging(),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          height: _kCollapsedHeight,
          padding: const EdgeInsets.only(left: 12, right: 10),
          decoration: _decoration(16),
          child: Row(
            children: [
              _dot(client),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _summary(model, client),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: XiaColors.textPrimary,
                  ),
                ),
              ),
              if (client != null &&
                  client.authorized &&
                  !client.disconnected) ...[
                const SizedBox(width: 4),
                _buildCollapsedDisconnectButton(client),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpanded(ServerModel model, Client? client) {
    final buttons = _buttons(model, client);
    final rows = _buttonRows(buttons.length);
    return Container(
      width: _kExpandedWidth,
      height: _expandedHeight(rows),
      padding: const EdgeInsets.symmetric(
          horizontal: 12, vertical: _kExpandedPadding),
      decoration: _decoration(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) => _startDragging(),
            child: SizedBox(
              height: _kExpandedHeaderHeight,
              child: Row(
                children: [
                  _dot(client),
                  const SizedBox(width: 7),
                  Expanded(child: _labelArea(model, client)),
                  if (client != null &&
                      client.authorized &&
                      !client.disconnected) ...[
                    const SizedBox(width: 6),
                    _buildDisconnectButton(client),
                  ],
                  _buildCollapseButton(),
                ],
              ),
            ),
          ),
          const SizedBox(height: _kExpandedGap),
          for (var row = 0; row < rows; row++)
            Padding(
              padding: EdgeInsets.only(top: row == 0 ? 0 : _kButtonGap),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (var i = row * _kButtonColumns;
                      i < buttons.length && i < (row + 1) * _kButtonColumns;
                      i++)
                    _buildButton(buttons[i]),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCollapseButton() {
    return Tooltip(
      message: translate('Hide Toolbar'),
      waitDuration: const Duration(milliseconds: 300),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _toggleExpanded(false),
          child: SizedBox(
            width: _kExpandedHeaderHeight,
            height: _kExpandedHeaderHeight,
            child: Icon(Icons.keyboard_arrow_up_rounded,
                size: 16, color: XiaColors.textSecondary),
          ),
        ),
      ),
    );
  }

  Widget _buildDisconnectButton(Client client) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => checkClickTime(
            client.id, () => bind.cmCloseConnection(connId: client.id)),
        hoverColor: XiaColors.danger.withOpacity(0.08),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.power_settings_new, size: 13, color: XiaColors.danger),
              const SizedBox(width: 3),
              Text(
                translate('Exit session'),
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: XiaColors.danger),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _labelArea(ServerModel model, Client? client) {
    final canSwitch = model.clients.length > 1;
    final connected =
        client != null && client.authorized && !client.disconnected;
    final text =
        connected ? _clientLabel(model, client) : _summary(model, client);
    return MouseRegion(
      cursor: canSwitch ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canSwitch ? () => _selectNextClient(model) : null,
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: XiaColors.textPrimary,
                ),
              ),
            ),
            if (canSwitch) ...[
              const SizedBox(width: 4),
              Icon(Icons.swap_horiz, size: 13, color: XiaColors.textSecondary),
            ],
          ],
        ),
      ),
    );
  }

  List<_CapsuleButton> _buttons(ServerModel model, Client? client) {
    if (client == null) return const [];
    if (!client.authorized) {
      return [
        if (model.approveMode != 'password')
          _CapsuleButton(
            icon: Icons.check,
            label: translate('Accept'),
            color: XiaColors.success,
            onTap: () => checkClickTime(
                client.id, () => model.sendLoginResponse(client, true)),
          ),
        _CapsuleButton(
          icon: Icons.close,
          label: translate('Cancel'),
          color: XiaColors.danger,
          onTap: () => checkClickTime(
              client.id, () => bind.cmCloseConnection(connId: client.id)),
        ),
      ];
    }
    if (client.disconnected) {
      return [
        _CapsuleButton(
          icon: Icons.close,
          label: translate('Close'),
          color: XiaColors.primary,
          onTap: () => _closeDisconnected(client),
        ),
      ];
    }
    final buttons = <_CapsuleButton>[];
    if (_showsPermissions(client)) buttons.addAll(_permissionButtons(client));
    if (model.showElevation &&
        client.type_() == ClientType.remote &&
        bind.cmCanElevate()) {
      buttons.add(_CapsuleButton(
        icon: Icons.admin_panel_settings,
        label: translate('Elevate'),
        color: XiaColors.primary,
        onTap: () => checkClickTime(client.id, () {
          model.setShowElevation(false);
          bind.cmElevatePortable(connId: client.id);
        }),
      ));
    }
    return buttons;
  }

  bool get _canModifyPermission =>
      bind.mainGetBuildinOption(key: kOptionEnablePermChangeInAcceptWindow) !=
      'N';

  List<_CapsuleButton> _permissionButtons(Client client) {
    final canModify = _canModifyPermission;

    _CapsuleButton permission(IconData icon, String label, String name,
        bool value, void Function(bool) apply) {
      return _CapsuleButton(
        icon: icon,
        label: label,
        toggle: value,
        onTap: canModify
            ? () => checkClickTime(client.id, () {
                  bind.cmSwitchPermission(
                      connId: client.id, name: name, enabled: !value);
                  setState(() => apply(!value));
                })
            : null,
      );
    }

    if (client.type_() == ClientType.camera) {
      return [
        permission(Icons.volume_up_rounded, translate('Enable audio'), 'audio',
            client.audio, (v) => client.audio = v),
        permission(
            Icons.videocam_rounded,
            translate('Enable recording session'),
            'recording',
            client.recording,
            (v) => client.recording = v),
      ];
    }
    return [
      permission(Icons.keyboard, translate('Enable keyboard/mouse'), 'keyboard',
          client.keyboard, (v) => client.keyboard = v),
      permission(Icons.assignment_rounded, translate('Enable clipboard'),
          'clipboard', client.clipboard, (v) => client.clipboard = v),
      permission(Icons.volume_up_rounded, translate('Enable audio'), 'audio',
          client.audio, (v) => client.audio = v),
      permission(
          Icons.upload_file_rounded,
          translate('Enable file copy and paste'),
          'file',
          client.file,
          (v) => client.file = v),
      permission(Icons.videocam_rounded, translate('Enable recording session'),
          'recording', client.recording, (v) => client.recording = v),
      if (bind.mainSupportedPrivacyModeImpls() != '[]')
        permission(Icons.visibility_off, translate('Enable privacy mode'),
            'privacy_mode', client.privacyMode, (v) => client.privacyMode = v),
    ];
  }

  bool _showsPermissions(Client client) {
    return client.type_() != ClientType.file &&
        client.type_() != ClientType.portForward &&
        client.type_() != ClientType.terminal &&
        !client.disconnected;
  }

  Widget _buildButton(_CapsuleButton button) {
    final toggle = button.toggle;
    final active = toggle == true;
    final accent = button.color ??
        (toggle == null ? XiaColors.textSecondary : XiaColors.primary);
    final Color background;
    final Color border;
    final Color iconColor;
    if (toggle == null) {
      background = accent.withOpacity(XiaColors.isDark ? 0.18 : 0.10);
      border = accent.withOpacity(0.20);
      iconColor = accent;
    } else if (active) {
      background = XiaColors.primarySoft;
      border = XiaColors.primary.withOpacity(0.30);
      iconColor = XiaColors.primary;
    } else {
      background = XiaColors.surfaceAlt;
      border = XiaColors.border;
      iconColor = XiaColors.textTertiary;
    }
    final enabled = button.onTap != null;
    return Tooltip(
      message: button.label,
      waitDuration: const Duration(milliseconds: 300),
      // Tiles sit in the bottom rows of a window exactly as tall as the card,
      // so a tooltip below them would be clipped; draw it just above instead.
      preferBelow: false,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: button.onTap,
              borderRadius: BorderRadius.circular(10),
              hoverColor: XiaColors.isDark
                  ? Colors.white.withOpacity(0.06)
                  : Colors.black.withOpacity(0.04),
              child: Ink(
                width: _kButtonExtent,
                height: _kButtonExtent,
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border),
                ),
                child: Icon(button.icon, size: 16, color: iconColor),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _closeDisconnected(Client client) async {
    await bind.cmRemoveDisconnectedConnection(connId: client.id);
    if (await bind.cmGetClientsLength() == 0) {
      windowManager.close();
    }
  }
}
