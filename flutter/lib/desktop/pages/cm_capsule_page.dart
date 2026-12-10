// Controlled-side session chrome. Instead of the full connection manager
// window, the host machine shows a small capsule at the top-right corner;
// tapping it expands a compact panel with the session's permission toggles and
// disconnect/accept actions. The CM process and its IPC are unchanged, only
// the window size and this UI change.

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

/// Whether the capsule is expanded into the panel. main.dart resets it when the
/// window is shown again, so the window size and the UI always agree.
final ValueNotifier<bool> cmCapsuleExpanded = ValueNotifier<bool>(false);

Future<void> resizeCmCapsuleWindow(Size size) async {
  if (isWindows) {
    await setWindowsCmWindowBounds(size);
  } else {
    await windowManager.setSizeAlignment(size, Alignment.topRight);
  }
}

Future<void> setCmCapsuleExpanded(bool expanded) async {
  if (cmCapsuleExpanded.value == expanded) return;
  cmCapsuleExpanded.value = expanded;
  await resizeCmCapsuleWindow(
      expanded ? kCmCapsulePanelSize : kCmCapsuleWindowSize);
}

class CmCapsulePage extends StatefulWidget {
  const CmCapsulePage({Key? key}) : super(key: key);

  @override
  State<CmCapsulePage> createState() => _CmCapsulePageState();
}

class _CmCapsulePageState extends State<CmCapsulePage> with WindowListener {
  int _selectedId = -1;
  int _seconds = 0;
  int _tickerClientId = -1;
  Timer? _ticker;

  _CmCapsulePageState() {
    gFFI.ffiModel.updateEventListener(gFFI.sessionId, "");
  }

  @override
  void initState() {
    windowManager.addListener(this);
    gFFI.serverModel.updateClientState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    super.initState();
  }

  @override
  void dispose() {
    _ticker?.cancel();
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

  void _tick() {
    final client = _currentClient(gFFI.serverModel);
    if (client == null) {
      _tickerClientId = -1;
      if (_seconds != 0) setState(() => _seconds = 0);
      return;
    }
    if (client.id != _tickerClientId) {
      _tickerClientId = client.id;
      setState(() => _seconds = 0);
      return;
    }
    if (client.authorized && !client.disconnected) {
      setState(() => _seconds++);
    }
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
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: ValueListenableBuilder<bool>(
              valueListenable: cmCapsuleExpanded,
              builder: (context, expanded, _) => expanded
                  ? _buildPanel(context, model, client)
                  : _buildCapsule(model, client),
            ),
          );
        },
      ),
    );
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

  String _statusText(Client client) {
    if (!client.authorized) {
      return '${translate("Request access to your device")}...';
    }
    if (client.disconnected) return translate('Disconnected');
    return '${translate('Connected')} · '
        '${formatDurationToTime(Duration(seconds: _seconds))}';
  }

  String _summary(ServerModel model, Client? client) {
    if (client == null) return translate('Waiting');
    final extra =
        model.clients.length > 1 ? ' +${model.clients.length - 1}' : '';
    final status = !client.authorized
        ? '${translate("Request access to your device")}...'
        : client.disconnected
            ? translate('Disconnected')
            : formatDurationToTime(Duration(seconds: _seconds));
    return '${client.name}$extra · $status';
  }

  void _toggleExpanded(bool expanded) {
    final client = _currentClient(gFFI.serverModel);
    if (client == null) {
      setCmCapsuleExpanded(expanded);
      return;
    }
    checkClickTime(client.id, () => setCmCapsuleExpanded(expanded));
  }

  Widget _buildCapsule(ServerModel model, Client? client) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleExpanded(true),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          height: kCmCapsuleWindowSize.height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: _decoration(16),
          child: Row(
            children: [
              _dot(client),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _summary(model, client),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: XiaColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.unfold_more, size: 15, color: XiaColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanel(BuildContext context, ServerModel model, Client? client) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
      decoration: _decoration(14),
      child: client == null
          ? Column(children: [_statusRow(null), const Spacer()])
          : Column(
              children: [
                _statusRow(client),
                if (model.clients.length > 1) _clientChips(model, client),
                _clientCard(client),
                if (_showsPermissions(client))
                  PrivilegeBoard(key: ObjectKey(client), client: client),
                const Spacer(),
                _actions(context, model, client),
              ],
            ),
    );
  }

  Widget _statusRow(Client? client) {
    return Row(
      children: [
        _dot(client),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            client == null ? translate('Waiting') : _statusText(client),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: XiaColors.textSecondary),
          ),
        ),
        _iconButton(Icons.keyboard_arrow_up,
            onTap: () => _toggleExpanded(false)),
      ],
    );
  }

  Widget _clientChips(ServerModel model, Client current) {
    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(top: 6),
        itemCount: model.clients.length,
        separatorBuilder: (context, index) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final client = model.clients[index];
          final selected = client.id == current.id;
          return GestureDetector(
            onTap: () => setState(() => _selectedId = client.id),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              constraints: const BoxConstraints(maxWidth: 110),
              decoration: BoxDecoration(
                color: selected ? XiaColors.primarySoft : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: selected ? XiaColors.primary : XiaColors.border),
              ),
              child: Text(
                client.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: selected ? XiaColors.primary : XiaColors.textSecondary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  String? _typeLabel(Client client) {
    if (client.type_() == ClientType.terminal) {
      return translate('Terminal');
    }
    if (client.type_() == ClientType.file) {
      return translate('Transfer file');
    }
    if (client.type_() == ClientType.camera) {
      return translate('View camera');
    }
    if (client.portForward.isNotEmpty) {
      return 'Port Forward: ${client.portForward}';
    }
    return null;
  }

  Widget _clientCard(Client client) {
    final typeLabel = _typeLabel(client);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10.0),
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xff00bfe1), Color(0xff0071ff)],
        ),
      ),
      child: Row(
        children: [
          _avatar(client),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  client.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '(${client.peerId})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
                if (typeLabel != null)
                  Text(
                    typeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 10),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatar(Client client) {
    Widget initial() => Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: str2color(client.name),
            borderRadius: BorderRadius.circular(8.0),
          ),
          child: Text(
            client.name.isNotEmpty ? client.name[0] : '?',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: Colors.white,
              fontSize: 20,
            ),
          ),
        );
    return buildAvatarWidget(
          avatar: client.avatar,
          size: 34,
          borderRadius: 8,
          fallback: initial(),
        ) ??
        initial();
  }

  bool _showsPermissions(Client client) {
    return client.type_() != ClientType.file &&
        client.type_() != ClientType.portForward &&
        client.type_() != ClientType.terminal &&
        !client.disconnected;
  }

  Widget _actions(BuildContext context, ServerModel model, Client client) {
    if (!client.authorized) {
      final showAccept = model.approveMode != 'password';
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          children: [
            if (showAccept)
              Expanded(
                child: _actionButton(
                  translate('Accept'),
                  color: XiaColors.primary,
                  onTap: () => checkClickTime(
                      client.id, () => model.sendLoginResponse(client, true)),
                ),
              ),
            Expanded(
              child: _actionButton(
                translate('Cancel'),
                outlined: true,
                onTap: () => checkClickTime(
                    client.id, () => bind.cmCloseConnection(connId: client.id)),
              ),
            ),
          ],
        ),
      );
    }
    if (client.disconnected) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: _actionButton(
          translate('Close'),
          color: XiaColors.primary,
          onTap: () => _closeDisconnected(client),
        ),
      );
    }
    final showElevation = model.showElevation &&
        client.type_() == ClientType.remote &&
        bind.cmCanElevate();
    return Column(
      children: [
        if (showElevation)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _actionButton(
              translate('Elevate'),
              color: XiaColors.primary,
              onTap: () => checkClickTime(client.id, () {
                model.setShowElevation(false);
                bind.cmElevatePortable(connId: client.id);
              }),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: _actionButton(
            translate('Disconnect'),
            color: XiaColors.danger,
            onTap: () => checkClickTime(
                client.id, () => bind.cmCloseConnection(connId: client.id)),
          ),
        ),
      ],
    );
  }

  Widget _actionButton(
    String text, {
    Color? color,
    bool outlined = false,
    required VoidCallback onTap,
  }) {
    final radius = BorderRadius.circular(8);
    final button = Material(
      color: outlined ? Colors.transparent : color,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: SizedBox(
          height: 32,
          child: Center(
            child: Text(
              text,
              style: TextStyle(
                color: outlined ? XiaColors.textSecondary : Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: outlined
          ? Container(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: XiaColors.border),
              ),
              child: button,
            )
          : button,
    );
  }

  Widget _iconButton(IconData icon, {required VoidCallback onTap}) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        hoverColor: XiaColors.hoverTint,
        child: SizedBox(
          width: 28,
          height: 28,
          child: Icon(icon, size: 17, color: XiaColors.textSecondary),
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
