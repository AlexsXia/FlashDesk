import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart'
    show setPasswordDialog;
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import '../design/xia_tokens.dart';
import '../theme.dart';
import '../xia_auth.dart';
import '../xia_login_dialog.dart';
import '../xia_peer.dart';
import '../xia_settings_dialog.dart';
import '../xia_update_dialog.dart';
import '../xia_wallpaper.dart';
import '../widgets/xia_account.dart';
import '../widgets/xia_buttons.dart';
import '../widgets/xia_components.dart';
import '../widgets/xia_feedback.dart';
import '../widgets/xia_menu.dart';
import '../widgets/xia_platform_icon.dart';
import '../widgets/xia_rename_dialog.dart';
import '../widgets/xia_window_controls.dart';

class XiaHomePage extends StatefulWidget {
  const XiaHomePage({super.key});

  @override
  State<XiaHomePage> createState() => _XiaHomePageState();
}

enum _HomePage { home, allDevices, assist, favorites }

class _XiaHomePageState extends State<XiaHomePage> {
  static const _demoId = '000000000';

  String? _selectedId;
  _HomePage _page = _HomePage.home;
  String _heroImage = '';
  String? _heroWallpaperPeerId;
  bool _heroHasWallpaper = false;
  String? _hoveredRow;
  bool _demoVisible = false;
  Timer? _onlineTimer;
  Timer? _abRefreshTimer;
  final Map<Peers, VoidCallback> _peersListeners = {};
  final _assistIdController = TextEditingController();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _assistGearKey = GlobalKey();
  bool _allowAssist = true;
  bool _showAssistPassword = false;
  String _autoRefresh = 'after-session';
  Timer? _assistRefreshTimer;

  @override
  void initState() {
    super.initState();
    _heroImage = bind.mainGetLocalOption(key: 'custom-hero-image');
    bind.mainLoadRecentPeers();
    unawaited(xiaSyncDeviceSecret());
    _searchController.addListener(_onSearchChanged);
    _initOnlineTracking();
    startXiaUpdateWatcher();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
        await windowManager.setMinimumSize(const Size(900, 600));
        await windowManager.setSize(const Size(1080, 720));
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _assistRefreshTimer?.cancel();
    _onlineTimer?.cancel();
    _abRefreshTimer?.cancel();
    _peersListeners.forEach((peers, listener) {
      peers.removeListener(listener);
    });
    _peersListeners.clear();
    _assistIdController.dispose();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  void _initOnlineTracking() {
    for (final peers in [
      gFFI.abModel.peersModel,
      gFFI.favoritePeersModel,
      gFFI.recentPeersModel,
    ]) {
      void listener() {
        if (mounted) {
          setState(() {});
        }
      }

      _peersListeners[peers] = listener;
      peers.addListener(listener);
    }
    _onlineTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _queryOnlineStatuses(),
    );
    _abRefreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (gFFI.userModel.isLogin) {
        unawaited(gFFI.abModel.pullAb(force: ForcePullAb.current, quiet: true));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _queryOnlineStatuses());
  }

  void _queryOnlineStatuses() {
    final ids = _allPeers()
        .where((peer) => !peer.accountDevice)
        .map((peer) => peer.id)
        .where((id) => id.isNotEmpty && id != _demoId)
        .toSet()
        .toList();
    if (ids.isEmpty) {
      return;
    }
    unawaited(bind.queryOnlines(ids: ids));
  }

  String get _localId =>
      gFFI.serverModel.serverId.text.replaceAll(' ', '').trim();

  List<Peer> _allPeers() {
    final seen = <String>{};
    final peers = <Peer>[];
    final localId = _localId;
    for (final peer in [
      ...gFFI.abModel.currentAbPeers,
      ...gFFI.favoritePeersModel.peers,
      ...gFFI.recentPeersModel.peers,
    ]) {
      if (peer.id.isEmpty) {
        continue;
      }
      if (localId.isNotEmpty && peer.id == localId) {
        continue;
      }
      if (seen.add(peer.id)) {
        peers.add(peer);
      }
    }
    if (_demoVisible && seen.add(_demoId)) {
      peers.add(_demoPeer());
    }
    return peers;
  }

  Peer _demoPeer() {
    final peer = Peer.fromJson({
      'id': _demoId,
      'alias': translate('Demo devices'),
      'hostname': 'Demo PC',
      'platform': 'Windows',
      'username': 'demo',
    });
    peer.online = true;
    peer.sameServer = true;
    return peer;
  }

  bool _matchesQuery(Peer peer) {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) {
      return true;
    }
    return xiaPeerName(peer).toLowerCase().contains(query) ||
        peer.id.toLowerCase().contains(query);
  }

  List<Peer> _recentPeers({int limit = 5}) {
    final localId = _localId;
    final result = <Peer>[];
    for (final peer in gFFI.recentPeersModel.peers) {
      if (peer.id.isEmpty) continue;
      if (localId.isNotEmpty && peer.id == localId) continue;
      if (_isMobilePeer(peer)) continue;
      result.add(peer);
      if (result.length >= limit) break;
    }
    return result;
  }

  Peer? _selectedPeer(List<Peer> peers) {
    if (peers.isEmpty) {
      return null;
    }
    if (_selectedId != null) {
      for (final peer in peers) {
        if (peer.id == _selectedId) {
          return peer;
        }
      }
    }
    return peers.first;
  }

  bool _inAddressBook(Peer peer) =>
      gFFI.abModel.currentAbPeers.any((p) => p.id == peer.id);

  void _connectPeer(
    Peer peer, {
    bool isFileTransfer = false,
    bool isTerminal = false,
    bool isTcpTunneling = false,
    bool isViewCamera = false,
  }) {
    if (peer.id == _demoId) {
      xiaToast(translate(
          'Demo devices are for preview only. Please add a real device.'));
      return;
    }
    if (_isMobilePeer(peer)) {
      _showPeerInfo(peer);
      return;
    }
    final secret = _inAddressBook(peer) ? xiaAccountDevicePassword() : '';
    if (secret.isNotEmpty) {
      unawaited(connect(
        context,
        peer.id,
        password: secret,
        isFileTransfer: isFileTransfer,
        isTerminal: isTerminal,
        isTcpTunneling: isTcpTunneling,
        isViewCamera: isViewCamera,
      ));
      return;
    }
    connectInPeerTab(
      context,
      peer,
      _inAddressBook(peer) ? PeerTabIndex.ab : PeerTabIndex.recent,
      isFileTransfer: isFileTransfer,
      isTerminal: isTerminal,
      isTcpTunneling: isTcpTunneling,
      isViewCamera: isViewCamera,
    );
  }

  Future<void> _showQuickConnect({
    bool isFileTransfer = false,
    bool isTerminal = false,
    bool isTcpTunneling = false,
    bool isViewCamera = false,
  }) async {
    final idController = TextEditingController();
    final passwordController = TextEditingController();
    final ok = await showXiaDialog<bool>(
      context,
      title: translate('Remote connection'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          XiaTextField(
            controller: idController,
            autofocus: true,
            hint: translate('Device ID'),
          ),
          const SizedBox(height: 10),
          XiaTextField(
            controller: passwordController,
            obscure: true,
            hint: translate('Password (optional)'),
            onSubmitted: (_) => Navigator.of(context).pop(true),
          ),
        ],
      ),
      actions: [
        xiaDialogTextButton(
            translate('Cancel'), () => Navigator.of(context).pop(false)),
        xiaDialogFilledButton(
            translate('Connect'), () => Navigator.of(context).pop(true)),
      ],
    );
    final id = idController.text.replaceAll(' ', '').trim();
    final password = passwordController.text;
    idController.dispose();
    passwordController.dispose();
    if (ok != true || id.isEmpty) {
      return;
    }
    if (gFFI.abModel.currentName.value.isNotEmpty) {
      try {
        await gFFI.abModel.addIdToCurrent(id, '', password, const [], '');
      } catch (_) {}
    }
    if (!mounted) {
      return;
    }
    await connect(
      context,
      id,
      password: password.isEmpty ? null : password,
      isFileTransfer: isFileTransfer,
      isTerminal: isTerminal,
      isTcpTunneling: isTcpTunneling,
      isViewCamera: isViewCamera,
    );
  }

  Future<void> _showLocalInfo() async {
    await showXiaDialog<void>(
      context,
      title: bind.mainGetAppNameSync(),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            translate('ID'),
            style: TextStyle(
              color: XiaColors.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: gFFI.serverModel.serverId,
            builder: (context, value, child) {
              return SelectableText(
                value.text,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Text(
            translate('One-time Password'),
            style: TextStyle(
              color: XiaColors.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: gFFI.serverModel.serverPasswd,
            builder: (context, value, child) {
              return SelectableText(
                value.text,
                style: const TextStyle(fontSize: 14),
              );
            },
          ),
        ],
      ),
      actions: [
        xiaDialogTextButton(translate('Copy ID'), _copyId),
        xiaDialogFilledButton(
            translate('Close'), () => Navigator.of(context).pop()),
      ],
    );
  }

  bool get _daemonProblem =>
      isMacOS &&
      !bind.isOutgoingOnly() &&
      bind.mainIsInstalled() &&
      (!bind.mainIsInstalledDaemon(prompt: false) ||
          bind.mainGetOptionSync(key: 'stop-service') == 'Y');

  Future<void> _showNotifications() async {
    final rows = <Widget>[];
    if (_needsPermissions) {
      rows.add(_notificationRow(
        icon: Icons.shield_outlined,
        title: translate('System permissions not fully granted'),
        message: translate(
            'Screen Recording, Accessibility, or Input Monitoring is off. Remote control may not work.'),
        actionLabel: translate('Configure'),
        onTap: () {
          Navigator.of(context).pop();
          _requestPermissions();
        },
      ));
    }
    if (_daemonProblem) {
      final needInstall = !bind.mainIsInstalledDaemon(prompt: false);
      rows.add(_notificationRow(
        icon: Icons.dns_outlined,
        title: needInstall
            ? translate('Service not installed')
            : translate('Service stopped'),
        message: needInstall
            ? translate(
                'Install it to let this Mac receive remote connections.')
            : translate('Start the service to receive remote connections.'),
        actionLabel: needInstall ? translate('Install') : translate('Start'),
        onTap: () async {
          Navigator.of(context).pop();
          if (needInstall) {
            bind.mainIsInstalledDaemon(prompt: true);
          } else {
            await start_service(true);
          }
          if (mounted) setState(() {});
        },
      ));
    }
    if (!gFFI.userModel.isLogin) {
      rows.add(_notificationRow(
        icon: Icons.person_outline,
        title: translate('Not signed in'),
        message: translate(
            'Sign in to sync your account devices automatically; no manual ID entry needed.'),
        actionLabel: translate('Login'),
        onTap: () {
          Navigator.of(context).pop();
          unawaited(xiaAccountDialog(context));
        },
      ));
    }
    await showXiaDialog<void>(
      context,
      title: translate('Notifications'),
      content: rows.isEmpty
          ? XiaEmptyState(
              icon: Icons.notifications_none_rounded,
              title: translate('No notifications'),
              message: translate(
                  'System permissions, the service, and your account are all in order.'),
            )
          : Column(mainAxisSize: MainAxisSize.min, children: rows),
      actions: [
        xiaDialogFilledButton(
            translate('Close'), () => Navigator.of(context).pop()),
      ],
    );
  }

  Widget _notificationRow({
    required IconData icon,
    required String title,
    required String message,
    required String actionLabel,
    required void Function() onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
      decoration: BoxDecoration(
        color: XiaColors.background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: XiaColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: XiaColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: TextStyle(
                    color: XiaColors.textSecondary,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              foregroundColor: XiaColors.primary,
              minimumSize: const Size(48, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(actionLabel, style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }

  bool get _hasHeroImage =>
      _heroImage.isNotEmpty && File(_heroImage).existsSync();

  BoxDecoration _heroDecoration() {
    final radius = BorderRadius.circular(XiaRadius.hero);
    if (!_hasHeroImage) {
      return BoxDecoration(
        borderRadius: radius,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4C86FF), Color(0xFF2255D8)],
        ),
      );
    }
    return BoxDecoration(
      borderRadius: radius,
      image: DecorationImage(
        image: FileImage(File(_heroImage)),
        fit: BoxFit.cover,
      ),
    );
  }

  Future<void> _pickHeroImage() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = result?.files.single.path;
    if (path == null) {
      return;
    }
    await bind.mainSetOption(key: 'custom-hero-image', value: path);
    if (mounted) {
      setState(() => _heroImage = path);
    }
  }

  Future<void> _resetHeroImage() async {
    await bind.mainSetOption(key: 'custom-hero-image', value: '');
    if (mounted) {
      setState(() => _heroImage = '');
    }
  }

  void _copyId() {
    Clipboard.setData(ClipboardData(text: gFFI.serverModel.serverId.text));
    xiaToast(translate('Copied'));
  }

  bool get _needsPermissions =>
      isMacOS &&
      (!bind.mainIsCanScreenRecording(prompt: false) ||
          !bind.mainIsProcessTrusted(prompt: false) ||
          !bind.mainIsCanInputMonitoring(prompt: false));

  void _requestPermissions() {
    bind.mainIsCanScreenRecording(prompt: true);
    bind.mainIsProcessTrusted(prompt: true);
    bind.mainIsCanInputMonitoring(prompt: true);
  }

  Future<void> _logout() async {
    if (!await xiaConfirmLogout(context)) {
      return;
    }
    await gFFI.userModel.logOut();
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _focusSearch,
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
              _focusSearch,
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final sidebarWidth =
                (constraints.maxWidth * 0.17).clamp(240.0, 300.0).toDouble();
            return Container(
              color: XiaColors.background,
              child: Row(
                children: [
                  SizedBox(width: sidebarWidth, child: _buildSidebar(context)),
                  VerticalDivider(width: 1, color: XiaTheme.divider),
                  Expanded(child: _buildMain(context)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  void _focusSearch() {
    _searchFocus.requestFocus();
  }

  Widget _buildSidebar(BuildContext context) {
    return Container(
      color: XiaColors.surface,
      child: AnimatedBuilder(
        animation: Listenable.merge([
          gFFI.recentPeersModel,
          gFFI.favoritePeersModel,
        ]),
        builder: (context, child) {
          return Obx(() {
            final all = _allPeers();
            final visible = all.where(_matchesQuery).toList();
            final selected = _selectedPeer(all);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => windowManager.startDragging(),
                  child: const SizedBox(height: 52, width: double.infinity),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: XiaSearchField(
                    controller: _searchController,
                    focusNode: _searchFocus,
                    hint: isMacOS
                        ? translate('Search devices (⌘K)')
                        : translate('Search devices (Ctrl+K)'),
                  ),
                ),
                _sectionHeader(translate('My devices'), Icons.devices_other,
                    count: all.isEmpty ? null : all.length),
                if (all.isEmpty)
                  _sideHint(translate(
                      'No devices yet. Click + in the top-right to add one.'))
                else if (visible.isEmpty)
                  _sideHint(translate('No matching devices'))
                else
                  for (final peer in visible) _deviceRow(peer, selected),
                _allDevicesRow(),
                const SizedBox(height: 12),
                _sectionHeader(
                    translate('Remote assistance'), Icons.support_agent),
                _assistRow(
                  Icons.add_to_queue,
                  translate('Start assisting'),
                  () => setState(() => _page = _HomePage.assist),
                  selected: _page == _HomePage.assist,
                ),
                _assistRow(
                  Icons.star,
                  translate('Favorite devices'),
                  () => setState(() => _page = _HomePage.favorites),
                  selected: _page == _HomePage.favorites,
                ),
                const Spacer(),
              ],
            );
          });
        },
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon, {int? count}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 14, 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: XiaTheme.textSecondary),
          const SizedBox(width: 6),
          Text(
            title,
            style: TextStyle(
              color: XiaTheme.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: XiaColors.hover,
                borderRadius: BorderRadius.circular(XiaRadius.pill),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  color: XiaColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ),
          ],
          const Spacer(),
          Icon(
            Icons.keyboard_arrow_up,
            size: 18,
            color: XiaTheme.textSecondary,
          ),
        ],
      ),
    );
  }

  Widget _sideHint(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 2, 16, 8),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: XiaTheme.textSecondary, fontSize: 12),
      ),
    );
  }

  Widget _deviceRow(Peer peer, Peer? selected) {
    final isSelected = _page == _HomePage.home && selected?.id == peer.id;
    final isHovered = _hoveredRow == peer.id;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoveredRow = peer.id),
      onExit: (_) {
        if (_hoveredRow == peer.id) {
          setState(() => _hoveredRow = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          _page = _HomePage.home;
          _selectedId = peer.id;
        }),
        child: Container(
          margin: const EdgeInsets.only(left: 4, right: 4, bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: isSelected
                ? XiaColors.primarySoft
                : isHovered
                    ? XiaColors.hoverTint
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: peer.online ? XiaTheme.online : XiaTheme.offline,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 34,
                  height: 24,
                  child: XiaWallpaperLayer(
                    peerId: peer.id,
                    fallback: ColoredBox(
                      color:
                          peer.online ? XiaColors.primarySoft : XiaColors.hover,
                      child: Icon(
                        XiaPeerPlatformIcon.iconFor(peer.platform),
                        size: 14,
                        color: peer.online
                            ? XiaColors.primary
                            : XiaColors.textTertiary,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  xiaPeerName(peer),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected ? XiaTheme.accent : XiaTheme.textPrimary,
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (isHovered && !isSelected && !_isMobilePeer(peer))
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _connectPeer(peer),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: XiaColors.primarySoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      size: 16,
                      color: XiaColors.primary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _allDevicesRow() {
    const key = '__all_devices__';
    final isHovered = _hoveredRow == key;
    final isSelected = _page == _HomePage.allDevices;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoveredRow = key),
      onExit: (_) {
        if (_hoveredRow == key) {
          setState(() => _hoveredRow = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          _page = _HomePage.allDevices;
        }),
        child: Container(
          margin: const EdgeInsets.only(left: 4, right: 4, bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: isSelected
                ? XiaColors.primarySoft
                : isHovered
                    ? XiaColors.hoverTint
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              const SizedBox(width: 16),
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: XiaColors.primarySoft,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(
                  Icons.grid_view,
                  size: 15,
                  color: XiaTheme.accent,
                ),
              ),
              const SizedBox(width: 9),
              Text(
                translate('All devices'),
                style: TextStyle(
                  color: isSelected ? XiaTheme.accent : XiaTheme.textPrimary,
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _assistRow(
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool selected = false,
  }) {
    final isHovered = _hoveredRow == label;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoveredRow = label),
      onExit: (_) {
        if (_hoveredRow == label) {
          setState(() => _hoveredRow = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(left: 4, right: 4, bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? XiaColors.primarySoft
                : isHovered
                    ? XiaColors.hoverTint
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              const SizedBox(width: 21),
              Icon(icon, size: 22, color: XiaTheme.accent),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: selected ? XiaTheme.accent : XiaTheme.textPrimary,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMain(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        gFFI.recentPeersModel,
        gFFI.favoritePeersModel,
      ]),
      builder: (context, child) {
        return Obx(() {
          final peers = _allPeers();
          final selected = _selectedPeer(peers);
          final pageTitle = switch (_page) {
            _HomePage.allDevices => translate('All devices'),
            _HomePage.assist => translate('Remote assistance'),
            _HomePage.favorites => translate('Favorite devices'),
            _HomePage.home => null,
          };
          return Column(
            children: [
              _buildTopBar(context, selected, pageTitle: pageTitle),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildDaemonBanner(),
                          _buildPageContent(context, selected),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        });
      },
    );
  }

  Widget _buildDaemonBanner() {
    if (!isMacOS || bind.isOutgoingOnly() || !bind.mainIsInstalled()) {
      return const SizedBox.shrink();
    }
    final installed = bind.mainIsInstalledDaemon(prompt: false);
    final stopped = bind.mainGetOptionSync(key: 'stop-service') == 'Y';
    if (installed && !stopped) {
      return const SizedBox.shrink();
    }
    final needInstall = !installed;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: XiaColors.warningSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: XiaColors.warningBorder),
      ),
      child: Row(
        children: [
          const Icon(Icons.dns_outlined, color: XiaColors.warningInk, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  needInstall
                      ? translate('Install service')
                      : translate('Service stopped'),
                  style: TextStyle(
                    color: XiaTheme.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  needInstall
                      ? translate(
                          'Install it to let this Mac receive remote connections from phones and other devices')
                      : translate(
                          'Start the service to receive remote connections.'),
                  style: TextStyle(
                    color: XiaTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            onPressed: () async {
              if (needInstall) {
                bind.mainIsInstalledDaemon(prompt: true);
              } else {
                await start_service(true);
              }
              if (mounted) setState(() {});
            },
            style: FilledButton.styleFrom(
              backgroundColor: XiaColors.warningInk,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child:
                Text(needInstall ? translate('Install') : translate('Start')),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context, Peer? selected) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        selected == null
            ? _buildEmptyHero(context)
            : _buildHero(context, selected),
        const SizedBox(height: 14),
        selected != null && _isMobilePeer(selected)
            ? _buildMobilePeerNotice(selected)
            : _buildActionBar(context, peer: selected),
        const SizedBox(height: 28),
        _buildRecentConnections(context),
        const SizedBox(height: 26),
        _buildTools(context),
      ],
    );
  }

  Widget _buildRecentConnections(BuildContext context) {
    final peers = _recentPeers();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        XiaSectionTitle(
          translate('Recent connections'),
          trailing: TextButton(
            onPressed: () => setState(() => _page = _HomePage.allDevices),
            style: TextButton.styleFrom(
              foregroundColor: XiaColors.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child:
                Text(translate('All devices'), style: TextStyle(fontSize: 12)),
          ),
        ),
        if (peers.isEmpty)
          XiaCard(
            bordered: true,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
            child: Row(
              children: [
                Icon(Icons.history_rounded,
                    size: 20, color: XiaColors.textTertiary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    translate(
                        'No recent connections. Enter a device ID or pick a device on the left to start.'),
                    style: TextStyle(
                      color: XiaColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _showQuickConnect(),
                  child: Text(translate('Enter ID'),
                      style: TextStyle(fontSize: 13)),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final shown = peers.take(3).toList();
              if (constraints.maxWidth < 640) {
                return Column(
                  children: [for (final peer in shown) _recentRow(peer)],
                );
              }
              final cardWidth = (constraints.maxWidth - 24) / 3;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < shown.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    SizedBox(width: cardWidth, child: _recentCard(shown[i])),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _recentCard(Peer peer) {
    final hovered = _hoveredRow == 'recent:${peer.id}';
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoveredRow = 'recent:${peer.id}'),
      onExit: (_) {
        if (_hoveredRow == 'recent:${peer.id}') {
          setState(() => _hoveredRow = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          _page = _HomePage.home;
          _selectedId = peer.id;
        }),
        child: Container(
          height: 160,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: XiaColors.surface,
            borderRadius: BorderRadius.circular(XiaRadius.lg),
            border: Border.all(color: XiaColors.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A18212B),
                blurRadius: 16,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            color: hovered ? XiaColors.hoverTint : Colors.transparent,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 96,
                  child: XiaWallpaperLayer(
                    peerId: peer.id,
                    fallback: ColoredBox(
                      color: XiaColors.primarySoft,
                      child: Icon(
                        XiaPeerPlatformIcon.iconFor(peer.platform),
                        size: 30,
                        color: XiaColors.primary,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              xiaPeerName(peer),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: XiaColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Icon(Icons.chevron_right,
                              size: 16, color: XiaColors.textTertiary),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: peer.online
                                  ? XiaColors.success
                                  : XiaColors.offline,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              '${translate(peer.online ? 'Online' : 'Offline')} · ${peer.platform.isEmpty ? peer.id : peer.platform}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: peer.online
                                    ? XiaColors.success
                                    : XiaColors.textTertiary,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _recentRow(Peer peer) {
    final hovered = _hoveredRow == 'recent:${peer.id}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hoveredRow = 'recent:${peer.id}'),
        onExit: (_) {
          if (_hoveredRow == 'recent:${peer.id}') {
            setState(() => _hoveredRow = null);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() {
            _page = _HomePage.home;
            _selectedId = peer.id;
          }),
          child: XiaCard(
            bordered: true,
            color: hovered ? XiaColors.hoverTint : null,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                _allDeviceIcon(XiaPeerPlatformIcon.iconFor(peer.platform),
                    online: peer.online),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        xiaPeerName(peer),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: XiaColors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${translate(peer.online ? 'Online' : 'Offline')} · ${peer.platform.isEmpty ? peer.id : peer.platform}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: peer.online
                              ? XiaColors.success
                              : XiaColors.textTertiary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                XiaPillButton(
                  label: translate('Connect'),
                  height: 32,
                  onPressed: () => _connectPeer(peer),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTools(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        XiaSectionTitle(translate('Quick tools')),
        Row(
          children: [
            Expanded(
              child: _XiaActionChip(
                icon: Icons.add_rounded,
                label: translate('Add device'),
                onTap: _showQuickConnect,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _XiaActionChip(
                icon: Icons.swap_horiz,
                label: translate('File transfer'),
                onTap: () => _showQuickConnect(isFileTransfer: true),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _XiaActionChip(
                icon: Icons.support_agent,
                label: translate('Remote assistance'),
                onTap: () => setState(() => _page = _HomePage.assist),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPageContent(BuildContext context, Peer? selected) {
    switch (_page) {
      case _HomePage.home:
        return _buildContent(context, selected);
      case _HomePage.allDevices:
        return _buildAllDevices(context);
      case _HomePage.assist:
        return _buildAssist(context);
      case _HomePage.favorites:
        return _buildFavorites(context);
    }
  }

  bool _isMobilePeer(Peer peer) {
    final platform = peer.platform.toLowerCase();
    return platform.contains('android') ||
        platform.contains('ios') ||
        platform.contains('iphone') ||
        platform.contains('ipad');
  }

  Widget _buildAllDevices(BuildContext context) {
    final peers = _allPeers();
    final desktops = peers.where((p) => !_isMobilePeer(p)).toList();
    final mobiles = peers.where(_isMobilePeer).toList();
    final syncHint = peers.isEmpty ? _accountSyncHint() : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (syncHint != null) ...[
          syncHint,
          const SizedBox(height: 18),
        ],
        _groupHeader(translate('Computers: {${desktops.length + 1}}')),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _deviceCard(
              name: Platform.localHostname,
              id: _localId,
              online: true,
              icon: XiaPeerPlatformIcon.localIcon(),
              local: true,
              onTap: _showLocalInfo,
              onInfo: _showLocalInfo,
            ),
            for (final peer in desktops)
              _deviceCard(
                name: xiaPeerName(peer),
                id: peer.id,
                online: peer.online,
                icon: XiaPeerPlatformIcon.iconFor(peer.platform),
                onTap: () => setState(() {
                  _page = _HomePage.home;
                  _selectedId = peer.id;
                }),
                onInfo: () => _showPeerInfo(peer),
              ),
          ],
        ),
        const SizedBox(height: 22),
        _groupHeader(translate('Phones/tablets: {${mobiles.length}}')),
        if (mobiles.isEmpty)
          _groupHint(translate(
              'No phones or tablets yet. Sign in and sync your account to see them here.'))
        else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final peer in mobiles)
                _deviceCard(
                  name: xiaPeerName(peer),
                  id: peer.id,
                  online: peer.online,
                  icon: XiaPeerPlatformIcon.iconFor(peer.platform),
                  onTap: () {
                    setState(() {
                      _page = _HomePage.home;
                      _selectedId = peer.id;
                    });
                  },
                  onInfo: () => _showPeerInfo(peer),
                ),
            ],
          ),
      ],
    );
  }

  Widget _groupHint(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      decoration: BoxDecoration(
        color: XiaColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: XiaColors.divider),
      ),
      child: Text(
        text,
        style: TextStyle(color: XiaColors.textSecondary, fontSize: 13),
      ),
    );
  }

  Widget? _accountSyncHint() {
    if (!gFFI.userModel.isLogin) {
      return null;
    }
    final error = gFFI.abModel.abPullError.value;
    if (error.isNotEmpty) {
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        decoration: BoxDecoration(
          color: XiaColors.warningSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: XiaColors.warningBorder),
        ),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_outlined,
                size: 20, color: XiaColors.warningInk),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    translate('Failed to sync account devices'),
                    style: TextStyle(
                      color: XiaColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    error,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(color: XiaColors.textSecondary, fontSize: 12),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => unawaited(
                  gFFI.abModel.pullAb(force: ForcePullAb.current, quiet: true)),
              child:
                  Text(translate('Try again'), style: TextStyle(fontSize: 13)),
            ),
          ],
        ),
      );
    }
    if (gFFI.abModel.currentAbLoading.value) {
      return Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: XiaColors.primary,
            ),
          ),
          SizedBox(width: 10),
          Text(
            translate('Syncing account devices...'),
            style: TextStyle(color: XiaColors.textSecondary, fontSize: 13),
          ),
        ],
      );
    }
    return null;
  }

  Widget _groupHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(
            Icons.keyboard_arrow_down,
            size: 22,
            color: XiaTheme.textSecondary,
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              color: XiaTheme.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _deviceCard({
    required String name,
    required String id,
    required bool online,
    required IconData icon,
    required VoidCallback onTap,
    VoidCallback? onInfo,
    bool local = false,
  }) {
    return Container(
      width: 268,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: XiaTheme.divider),
      ),
      child: Material(
        color: XiaColors.surface,
        child: InkWell(
          hoverColor: XiaColors.hoverTint,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _allDeviceIcon(icon, online: local || online),
                    const Spacer(),
                    if (local)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: XiaColors.primarySoft,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          translate('This device'),
                          style:
                              TextStyle(color: XiaColors.primary, fontSize: 12),
                        ),
                      )
                    else
                      _statusText(online),
                    if (onInfo != null)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onInfo,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(6, 2, 2, 2),
                          child: Icon(
                            Icons.info_outline,
                            size: 18,
                            color: XiaColors.textTertiary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: XiaTheme.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  local ? translate('This device · ID {$id}') : 'ID $id',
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
        ),
      ),
    );
  }

  Widget _statusText(bool online) {
    final color = online ? XiaColors.success : XiaColors.textTertiary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(online ? translate('Online') : translate('Offline'),
            style: TextStyle(color: color, fontSize: 12)),
      ],
    );
  }

  Widget _allDeviceIcon(IconData icon, {bool online = true}) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: online ? XiaColors.primary : XiaColors.border,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon,
          color: online ? Colors.white : XiaColors.textTertiary, size: 24),
    );
  }

  void _updateAllDevices() {
    final targets = _allPeers()
        .where((peer) => peer.accountDevice && !_isMobilePeer(peer))
        .toList();
    unawaited(showXiaRemoteUpdateDialog(context, targets));
  }

  void _showPeerInfo(Peer peer) {
    showXiaDialog<void>(
      context,
      title: xiaPeerName(peer),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ID: ${peer.id}',
              style: TextStyle(color: XiaColors.textSecondary, fontSize: 13)),
          const SizedBox(height: 6),
          Text(translate('Platform: {${peer.platform}}'),
              style: TextStyle(color: XiaColors.textSecondary, fontSize: 13)),
          const SizedBox(height: 6),
          Text(
              translate(
                  'Status: {${translate(peer.online ? 'Online' : 'Offline')}}'),
              style: TextStyle(color: XiaColors.textSecondary, fontSize: 13)),
          if (_isMobilePeer(peer)) ...[
            const SizedBox(height: 10),
            Text(
              translate("Phones and tablets can't be controlled remotely"),
              style: TextStyle(color: XiaColors.textSecondary, fontSize: 13),
            ),
          ],
        ],
      ),
      actions: [
        xiaDialogTextButton(translate('Rename'), () async {
          Navigator.of(context).pop();
          final renamed = await showXiaRenameDevice(
            context,
            id: peer.id,
            currentAlias: peer.alias,
          );
          if (renamed != null && mounted) {
            setState(() {});
          }
        }),
        xiaDialogFilledButton(
            translate('Close'), () => Navigator.of(context).pop()),
      ],
    );
  }

  Future<void> _renamePeer(Peer peer) async {
    final renamed = await showXiaRenameDevice(
      context,
      id: peer.id,
      currentAlias: peer.alias,
    );
    if (renamed != null && mounted) {
      setState(() {});
    }
  }

  Future<void> _deletePeer(Peer peer) async {
    final id = peer.id;
    final name = xiaPeerName(peer);
    final inAddressBook =
        gFFI.abModel.currentAbPeers.any((item) => item.id == id);
    final ok = await showXiaConfirm(
      context,
      title: translate('Delete device'),
      message: inAddressBook
          ? translate(
              'This will remove {$name} from your account devices; you will need to add it again.')
          : translate('This will remove {$name} from recent connections.'),
      confirmText: translate('Delete'),
      danger: true,
    );
    if (!ok || !mounted) {
      return;
    }
    var deleted = false;
    if (inAddressBook) {
      if (peer.accountDevice) {
        deleted = await xiaUnbindAccountDevice(id);
        if (deleted) {
          await gFFI.abModel.pullAb(force: ForcePullAb.current, quiet: true);
        }
      } else {
        deleted = await gFFI.abModel.deletePeers([id]);
      }
    } else {
      await bind.mainRemovePeer(id: id);
      bind.mainLoadRecentPeers();
      deleted = true;
    }
    if (!mounted) {
      return;
    }
    if (deleted) {
      setState(() {
        if (_selectedId == id) {
          _selectedId = null;
          _page = _HomePage.home;
        }
      });
      xiaToast(translate('Deleted'));
    } else {
      xiaToast(translate('Delete failed. Please try again later.'));
    }
  }

  Widget _buildAssist(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _assistCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    translate('This device'),
                    style: TextStyle(
                      color: XiaTheme.textPrimary,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    translate('Allow remote assistance'),
                    style: TextStyle(
                      color: XiaTheme.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  Switch(
                    value: _allowAssist,
                    activeColor: XiaTheme.accent,
                    onChanged: (value) => setState(() => _allowAssist = value),
                  ),
                ],
              ),
              Divider(height: 30, color: XiaColors.border),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          translate('This device ID'),
                          style: TextStyle(
                            color: XiaTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 6),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: gFFI.serverModel.serverId,
                          builder: (context, value, child) {
                            return SelectableText(
                              value.text,
                              style: TextStyle(
                                color: XiaTheme.textPrimary,
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        XiaMenuButton<String>(
                          width: 220,
                          entriesBuilder: (context) => [
                            for (final option in _verificationOptions)
                              XiaMenuItem(
                                value: option.$1,
                                label: option.$2,
                                selected: gFFI.serverModel.verificationMethod ==
                                    option.$1,
                              ),
                          ],
                          onSelected: _setVerificationMethod,
                          child:
                              _AssistMethodTrigger(label: _verificationLabel),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: gFFI.serverModel.serverPasswd,
                              builder: (context, value, child) {
                                return Text(
                                  _showAssistPassword ? value.text : '••••••••',
                                  style: TextStyle(
                                    color: XiaTheme.textPrimary,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.5,
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 8),
                            XiaHoverIconButton(
                              icon: Icons.visibility_outlined,
                              iconSize: 20,
                              size: 34,
                              onTap: () => setState(() =>
                                  _showAssistPassword = !_showAssistPassword),
                            ),
                            XiaHoverIconButton(
                              key: _assistGearKey,
                              icon: Icons.settings_outlined,
                              iconSize: 20,
                              size: 34,
                              onTap: _showAssistGearMenu,
                            ),
                            const SizedBox(width: 6),
                            XiaSoftButton(
                              label: translate('Copy and share'),
                              onTap: _copyAssist,
                              height: 36,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _assistRefreshLabel,
                          style: TextStyle(
                            color: XiaTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _assistCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                translate('Remote partner device'),
                style: TextStyle(
                  color: XiaTheme.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                translate(
                    "Start remote control with another device's ID and verification code"),
                style: TextStyle(
                  color: XiaTheme.textSecondary,
                  fontSize: 13,
                ),
              ),
              Divider(height: 30, color: XiaColors.border),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _assistIdController,
                      decoration: InputDecoration(
                        hintText: translate('Please enter a device ID'),
                        filled: true,
                        fillColor: XiaColors.background,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: XiaColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: XiaColors.border),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 18),
                  SizedBox(
                    width: 104,
                    child: XiaPrimaryButton(
                      label: translate('Connect'),
                      onTap: _connectAssist,
                      height: 44,
                      radius: XiaRadius.pill,
                      fontSize: 15,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _assistCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: XiaColors.surface,
        borderRadius: BorderRadius.circular(XiaRadius.lg),
        border: Border.all(color: XiaColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(XiaColors.isDark ? 0.28 : 0.04),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }

  List<(String, String)> get _verificationOptions => [
        (kUseTemporaryPassword, translate('Use one-time password')),
        (kUsePermanentPassword, translate('Use permanent password')),
        (kUseBothPasswords, translate('Use both passwords')),
      ];

  String get _verificationLabel {
    final current = gFFI.serverModel.verificationMethod;
    for (final option in _verificationOptions) {
      if (option.$1 == current) {
        return option.$2;
      }
    }
    return translate('Use both passwords');
  }

  String get _assistRefreshLabel {
    switch (_autoRefresh) {
      case '1h':
        return translate('Every hour');
      case '12h':
        return translate('Every 12 hours');
      case '24h':
        return translate('Every 24 hours');
      case 'off':
        return translate('Never');
      default:
        return translate('After each session');
    }
  }

  Future<void> _setVerificationMethod(String value) async {
    final model = gFFI.serverModel;
    Future<void> apply() async {
      await model.setVerificationMethod(value);
      await model.updatePasswordModel();
      if (mounted) {
        setState(() {});
      }
    }

    if (value == kUsePermanentPassword &&
        await bind.mainGetCommon(key: 'permanent-password-set') != 'true') {
      if (isChangePermanentPasswordDisabled()) {
        await apply();
        return;
      }
      setPasswordDialog(notEmptyCallback: apply);
    } else {
      await apply();
    }
  }

  Future<void> _showSettingsDialog() async {
    await showXiaSettingsDialog(context);
  }

  Future<void> _showAboutDialog() async {
    final version = await bind.mainGetVersion();
    if (!mounted) {
      return;
    }
    await showXiaDialog<void>(
      context,
      title: bind.mainGetAppNameSync(),
      message: translate('Version {$version}'),
      actions: [
        xiaDialogFilledButton(
            translate('Close'), () => Navigator.of(context).pop()),
      ],
    );
  }

  Future<void> _showAssistGearMenu() async {
    final box = _assistGearKey.currentContext?.findRenderObject() as RenderBox?;
    final offset = box?.localToGlobal(Offset.zero) ?? const Offset(200, 200);
    final anchor = box == null
        ? const Rect.fromLTWH(200, 200, 0, 0)
        : Rect.fromLTWH(offset.dx, offset.dy, box.size.width, box.size.height);
    final value = await showXiaMenu<String>(
      context,
      anchorRect: anchor,
      width: 220,
      entries: [
        XiaMenuItem(
          value: 'now',
          label: translate('Refresh now'),
          icon: Icons.refresh,
        ),
        XiaMenuItem(
          value: 'auto',
          label: translate('Auto refresh'),
          icon: Icons.autorenew,
          trailing: Icon(
            Icons.chevron_right,
            size: 16,
            color: XiaColors.textTertiary,
          ),
        ),
      ],
    );
    if (!mounted) {
      return;
    }
    if (value == 'now') {
      unawaited(bind.mainUpdateTemporaryPassword());
    } else if (value == 'auto') {
      final interval = await showXiaMenu<String>(
        context,
        anchorRect: Rect.fromLTWH(offset.dx + 150, offset.dy + 74, 0, 0),
        width: 200,
        entries: [
          for (final option in [
            ('after-session', translate('After each session')),
            ('1h', translate('Every hour')),
            ('12h', translate('Every 12 hours')),
            ('24h', translate('Every 24 hours')),
            ('off', translate('Never')),
          ])
            XiaMenuItem(
              value: option.$1,
              label: option.$2,
              selected: _autoRefresh == option.$1,
            ),
        ],
      );
      if (interval != null) {
        setState(() => _autoRefresh = interval);
        _applyAssistRefresh(interval);
      }
    }
  }

  void _applyAssistRefresh(String interval) {
    _assistRefreshTimer?.cancel();
    _assistRefreshTimer = null;
    Duration? duration;
    switch (interval) {
      case '1h':
        duration = const Duration(hours: 1);
        break;
      case '12h':
        duration = const Duration(hours: 12);
        break;
      case '24h':
        duration = const Duration(hours: 24);
        break;
    }
    if (duration != null) {
      _assistRefreshTimer = Timer.periodic(
        duration,
        (_) => unawaited(bind.mainUpdateTemporaryPassword()),
      );
    }
  }

  void _copyAssist() {
    final id = gFFI.serverModel.serverId.text;
    final password = gFFI.serverModel.serverPasswd.text;
    final appName = bind.mainGetAppNameSync();
    const downloadUrl = 'https://github.com/AlexsXia/FlashDesk/releases';
    final text = [
      translate('Use {$appName} to remotely assist me'),
      translate('Device ID: {$id}'),
      translate('Verification code: {$password}'),
      '$appName ${translate('download address: {$downloadUrl}')}',
    ].join('\n');
    Clipboard.setData(ClipboardData(text: text));
    xiaToast(translate('Copied'));
  }

  Future<void> _connectAssist() async {
    final id = _assistIdController.text.replaceAll(' ', '').trim();
    if (id.isEmpty) {
      xiaToast(translate('Please enter a device ID'));
      return;
    }
    await connect(context, id);
  }

  Widget _buildFavorites(BuildContext context) {
    final localId = _localId;
    final favorites = gFFI.favoritePeersModel.peers
        .where((p) => p.id.isNotEmpty && (localId.isEmpty || p.id != localId))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => setState(() => _page = _HomePage.allDevices),
            style: TextButton.styleFrom(
              backgroundColor: XiaColors.hover,
              foregroundColor: XiaTheme.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            child: Text(translate('Add favorite device')),
          ),
        ),
        const SizedBox(height: 10),
        if (favorites.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 140),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: XiaColors.primarySoft,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.inventory_2_outlined,
                      size: 48,
                      color: XiaColors.primary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    translate('No favorites'),
                    style: TextStyle(
                      color: XiaTheme.textSecondary,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final peer in favorites)
                _deviceCard(
                  name: xiaPeerName(peer),
                  id: peer.id,
                  online: peer.online,
                  icon: XiaPeerPlatformIcon.iconFor(peer.platform),
                  onTap: () {
                    setState(() {
                      _page = _HomePage.home;
                      _selectedId = peer.id;
                    });
                  },
                  onInfo: () => _showPeerInfo(peer),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    Peer? selected, {
    String? pageTitle,
  }) {
    final all = _allPeers();
    final onlineCount = all.where((p) => p.online).length;
    final subtitle = pageTitle != null
        ? null
        : selected == null
            ? '${translate('Online')} $onlineCount · ${translate('All devices')} ${all.length}'
            : '${translate(selected.online ? 'Online' : 'Offline')}${selected.platform.isEmpty ? '' : ' · ${selected.platform}'}';
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: isMacOS || kUseCompatibleUiMode
          ? null
          : () => toggleMaximize(true)
              .then((value) => stateGlobal.setMaximized(value)),
      child: Container(
        height: 68,
        padding: EdgeInsets.only(left: 32, right: isMacOS ? 24 : 12),
        decoration: const BoxDecoration(color: Colors.transparent),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          pageTitle ??
                              (selected == null
                                  ? translate('My devices')
                                  : xiaPeerName(selected)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: XiaTheme.textPrimary,
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      if (pageTitle == null)
                        XiaMenuButton<String>(
                          width: 180,
                          icon: Icons.more_vert,
                          onSelected: (value) {
                            if (selected == null) {
                              return;
                            }
                            switch (value) {
                              case 'refresh':
                                bind.mainLoadRecentPeers();
                                if (gFFI.abModel.currentAbPeers
                                    .any((peer) => peer.id == selected.id)) {
                                  unawaited(gFFI.abModel.pullAb(
                                      force: ForcePullAb.current, quiet: true));
                                }
                                break;
                              case 'update':
                                unawaited(showXiaRemoteUpdateDialog(
                                    context, [selected]));
                                break;
                              case 'rename':
                                unawaited(_renamePeer(selected));
                                break;
                              case 'delete':
                                unawaited(_deletePeer(selected));
                                break;
                            }
                          },
                          entriesBuilder: (context) => [
                            XiaMenuItem(
                              value: 'refresh',
                              label: translate('Refresh devices'),
                              icon: Icons.refresh,
                            ),
                            if (selected != null &&
                                selected.accountDevice &&
                                !_isMobilePeer(selected))
                              XiaMenuItem(
                                value: 'update',
                                label: translate('Update device'),
                                icon: Icons.system_update_alt,
                              ),
                            XiaMenuItem(
                              value: 'rename',
                              label: translate('Rename'),
                              icon: Icons.drive_file_rename_outline,
                            ),
                            XiaMenuItem(
                              value: 'delete',
                              label: translate('Delete device'),
                              icon: Icons.delete_outline,
                              danger: true,
                            ),
                          ],
                        ),
                    ],
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: XiaTheme.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_page == _HomePage.allDevices && gFFI.userModel.isLogin) ...[
              XiaPillButton(
                label: translate('Update all devices'),
                icon: Icons.system_update_alt,
                height: 36,
                onPressed: _updateAllDevices,
              ),
              const SizedBox(width: 10),
            ],
            if (pageTitle == null) ...[
              XiaPillButton(
                label: translate('Add device'),
                icon: Icons.add,
                height: 36,
                onPressed: _showQuickConnect,
              ),
              const SizedBox(width: 10),
            ],
            Stack(
              clipBehavior: Clip.none,
              children: [
                _HoverCircle(
                  icon: Icons.notifications_none,
                  onTap: _showNotifications,
                ),
                if (_needsPermissions || _daemonProblem)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: XiaColors.warning,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 8),
            Obx(() {
              final loggedIn = gFFI.userModel.isLogin;
              final label = loggedIn
                  ? gFFI.userModel.displayNameOrUserName
                  : translate('Login / Register');
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  hoverColor: XiaColors.hoverTint,
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => xiaAccountDialog(context),
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: loggedIn ? XiaTheme.accentSoft : XiaColors.surface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: XiaTheme.divider),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          loggedIn ? Icons.person : Icons.person_outline,
                          size: 17,
                          color: XiaTheme.accent,
                        ),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 110),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: XiaTheme.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(width: 4),
            XiaMenuButton<String>(
              tooltip: translate('Settings'),
              width: 224,
              child: const _CircleSurface(icon: Icons.settings_outlined),
              onSelected: (value) {
                switch (value) {
                  case 'settings':
                    _showSettingsDialog();
                    break;
                  case 'about':
                    _showAboutDialog();
                    break;
                  case 'logout':
                    unawaited(_logout());
                    break;
                  case 'check-update':
                    unawaited(showXiaUpdateDialog(context));
                    break;
                  case 'local':
                    _showLocalInfo();
                    break;
                  case 'hero':
                    _pickHeroImage();
                    break;
                  case 'hero-reset':
                    _resetHeroImage();
                    break;
                  case 'demo':
                    setState(() => _demoVisible = !_demoVisible);
                    break;
                }
              },
              entriesBuilder: (context) => [
                _menuItem(
                    'settings', Icons.settings_outlined, translate('Settings')),
                _menuItem('about', Icons.info_outline, translate('About')),
                if (gFFI.userModel.isLogin)
                  _menuItem('logout', Icons.logout, translate('Sign out')),
                _menuItem(
                  'check-update',
                  Icons.system_update_alt,
                  translate('Check for updates'),
                ),
                const XiaMenuDivider<String>(),
                _menuItem(
                  'demo',
                  _demoVisible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  _demoVisible
                      ? translate('Hide demo devices')
                      : translate('Show demo devices'),
                ),
                _menuItem('local', Icons.computer_outlined,
                    translate('Local device info')),
                _menuItem('hero', Icons.image_outlined,
                    translate('Change background image')),
                if (_heroImage.isNotEmpty)
                  _menuItem(
                    'hero-reset',
                    Icons.hide_image_outlined,
                    translate('Reset background'),
                  ),
              ],
            ),
            if (!isMacOS && !kUseCompatibleUiMode) ...[
              const SizedBox(width: 10),
              XiaWindowControls(
                isMainWindow: true,
                iconColor: XiaTheme.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }

  XiaMenuItem<String> _menuItem(
    String value,
    IconData icon,
    String label,
  ) {
    return XiaMenuItem<String>(
      value: value,
      label: label,
      icon: icon,
      height: 34,
    );
  }

  Widget _buildHero(BuildContext context, Peer peer) {
    return Container(
      height: 252,
      width: double.infinity,
      decoration: _heroDecoration(),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(XiaRadius.hero),
        child: Stack(
          fit: StackFit.expand,
          children: [
            XiaWallpaperLayer(
              peerId: peer.id,
              fallback: const SizedBox.shrink(),
              fit: BoxFit.cover,
              onAvailabilityChanged: (available) {
                if (!mounted) return;
                if (_heroWallpaperPeerId == peer.id &&
                    _heroHasWallpaper == available) {
                  return;
                }
                setState(() {
                  _heroWallpaperPeerId = peer.id;
                  _heroHasWallpaper = available;
                });
              },
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.32, 1],
                  colors: [Colors.transparent, Color(0xB3000000)],
                ),
              ),
            ),
            Positioned(
              left: 16,
              top: 16,
              child: _heroOnlinePill(peer),
            ),
            if (_heroWallpaperPeerId == peer.id && _heroHasWallpaper)
              Positioned(
                top: 14,
                right: 14,
                child: Material(
                  color: Colors.black.withOpacity(0.32),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => unawaited(
                        showXiaWallpaperPreviewForPeer(context, peer.id)),
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child:
                          Icon(Icons.fullscreen, size: 21, color: Colors.white),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Spacer(),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              xiaPeerName(peer),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                shadows: [
                                  Shadow(blurRadius: 10, color: Colors.black45)
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${peer.id}${peer.platform.isEmpty ? '' : ' · ${peer.platform}'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      _isMobilePeer(peer)
                          ? _heroDetailsButton(() => _showPeerInfo(peer))
                          : _enterDesktopButton(() => _connectPeer(peer)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heroOnlinePill(Peer peer) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.92),
        borderRadius: BorderRadius.circular(XiaRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: peer.online ? XiaColors.success : XiaColors.offline,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            translate(peer.online ? 'Online' : 'Offline'),
            style: TextStyle(
              color: XiaColors.textPrimary,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyHero(BuildContext context) {
    final loggedIn = gFFI.userModel.isLogin;
    return XiaCard(
      bordered: true,
      padding: const EdgeInsets.fromLTRB(28, 26, 24, 24),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: XiaColors.primarySoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.devices_rounded,
                      size: 26, color: XiaColors.primary),
                ),
                const SizedBox(height: 16),
                Text(
                  translate('Start remote control'),
                  style: TextStyle(
                    color: XiaColors.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  loggedIn
                      ? translate(
                          'Pick a device on the left, or enter its ID to start connecting.')
                      : translate(
                          "Sign in to sync devices automatically, or enter the other device's ID to connect."),
                  style: TextStyle(
                    color: XiaColors.textSecondary,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    if (!loggedIn)
                      XiaPillButton(
                        label: translate('Sign in to sync devices'),
                        icon: Icons.person_outline,
                        filled: false,
                        onPressed: () => xiaAccountDialog(context),
                      ),
                    XiaPillButton(
                      label: translate('Connect with ID'),
                      icon: Icons.dialpad_rounded,
                      filled: loggedIn,
                      onPressed: () => _showQuickConnect(),
                    ),
                    XiaPillButton(
                      label: translate('Local device info'),
                      icon: Icons.computer_outlined,
                      filled: false,
                      onPressed: _showLocalInfo,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          SizedBox(
            width: 150,
            height: 150,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 118,
                  height: 118,
                  decoration: BoxDecoration(
                    color: XiaColors.primarySoft,
                    shape: BoxShape.circle,
                  ),
                ),
                const Icon(Icons.desktop_windows,
                    size: 52, color: XiaColors.primary),
                Positioned(
                  right: 8,
                  bottom: 18,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: XiaColors.surface,
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x1A161A22),
                          blurRadius: 12,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Icon(Icons.phone_iphone,
                        size: 22, color: XiaColors.success),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroDetailsButton(VoidCallback onTap) {
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white.withOpacity(0.92),
        foregroundColor: XiaColors.primary,
        overlayColor: XiaColors.primary.withOpacity(0.08),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            translate('Details'),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.info_outline_rounded, size: 17),
        ],
      ),
    );
  }

  Widget _enterDesktopButton(VoidCallback onTap) {
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: XiaColors.primary,
        foregroundColor: Colors.white,
        overlayColor: Colors.white24,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            translate('Enter desktop'),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.arrow_forward_rounded, size: 17),
        ],
      ),
    );
  }

  Widget _buildMobilePeerNotice(Peer peer) {
    return XiaCard(
      bordered: true,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.smartphone, size: 20, color: XiaColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              translate("Phones and tablets can't be controlled remotely"),
              style: TextStyle(
                color: XiaColors.textSecondary,
                fontSize: 12.5,
              ),
            ),
          ),
          TextButton(
            onPressed: () => _showPeerInfo(peer),
            style: TextButton.styleFrom(
              foregroundColor: XiaColors.primary,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(translate('Details'), style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBar(BuildContext context, {Peer? peer}) {
    void run({
      bool isFileTransfer = false,
      bool isTerminal = false,
      bool isTcpTunneling = false,
      bool isViewCamera = false,
    }) {
      if (peer != null) {
        _connectPeer(
          peer,
          isFileTransfer: isFileTransfer,
          isTerminal: isTerminal,
          isTcpTunneling: isTcpTunneling,
          isViewCamera: isViewCamera,
        );
      } else {
        _showQuickConnect(
          isFileTransfer: isFileTransfer,
          isTerminal: isTerminal,
          isTcpTunneling: isTcpTunneling,
          isViewCamera: isViewCamera,
        );
      }
    }

    return Row(
      children: [
        Expanded(
          child: _XiaActionChip(
            icon: Icons.swap_horiz,
            label: translate('File transfer'),
            onTap: () => run(isFileTransfer: true),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _XiaActionChip(
            icon: Icons.play_circle_outline,
            label: translate('View only'),
            onTap: () => run(),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _XiaActionChip(
            icon: Icons.terminal,
            label: translate('Terminal'),
            onTap: () => run(isTerminal: true),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: XiaMenuButton<String>(
            tooltip: translate('More'),
            width: 184,
            onSelected: (value) {
              if (value == 'camera') {
                run(isViewCamera: true);
              } else if (value == 'update' && peer != null) {
                unawaited(showXiaRemoteUpdateDialog(context, [peer]));
              } else if (value == 'copy' && peer != null) {
                Clipboard.setData(ClipboardData(text: peer.id));
                xiaToast(translate('Copied'));
              }
            },
            entriesBuilder: (context) => [
              XiaMenuItem(
                value: 'camera',
                label: translate('Camera'),
                icon: Icons.photo_camera_outlined,
              ),
              if (peer != null &&
                  peer.accountDevice &&
                  !_isMobilePeer(peer))
                XiaMenuItem(
                  value: 'update',
                  label: translate('Update device'),
                  icon: Icons.system_update_alt,
                ),
              if (peer != null)
                XiaMenuItem(
                  value: 'copy',
                  label: translate('Copy ID'),
                  icon: Icons.copy_outlined,
                ),
            ],
            child: _XiaActionChip(
              icon: Icons.grid_view,
              label: translate('More'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPermissionBanner(BuildContext context) {
    if (!isMacOS) {
      return const SizedBox.shrink();
    }
    final needsScreen = !bind.mainIsCanScreenRecording(prompt: false);
    final needsAccess = !bind.mainIsProcessTrusted(prompt: false);
    final needsInput = !bind.mainIsCanInputMonitoring(prompt: false);
    if (!needsScreen && !needsAccess && !needsInput) {
      return const SizedBox.shrink();
    }
    final text = needsScreen
        ? translate('config_screen')
        : needsAccess
            ? translate('config_acc')
            : translate('config_input');
    return Container(
      margin: const EdgeInsets.fromLTRB(38, 12, 38, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: XiaColors.warningSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: XiaColors.warningBorder),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: XiaColors.warning,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: XiaTheme.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
          TextButton(
            onPressed: _requestPermissions,
            child: Text(translate('Configure')),
          ),
        ],
      ),
    );
  }
}

class _XiaActionChip extends StatefulWidget {
  const _XiaActionChip({
    required this.icon,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  State<_XiaActionChip> createState() => _XiaActionChipState();
}

class _XiaActionChipState extends State<_XiaActionChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final chip = Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _hovered
            ? XiaColors.primarySoft.withOpacity(0.55)
            : XiaColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: XiaColors.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A18212B),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(widget.icon, size: 18, color: XiaColors.textSecondary),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: XiaColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
    final region = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) {
        if (_hovered) {
          setState(() => _hovered = false);
        }
      },
      child: chip,
    );
    final onTap = widget.onTap;
    if (onTap == null) {
      return region;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: region,
    );
  }
}

class _HoverCircle extends StatefulWidget {
  const _HoverCircle({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_HoverCircle> createState() => _HoverCircleState();
}

class _HoverCircleState extends State<_HoverCircle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: _circleDecoration(_hovered, widget.icon),
      ),
    );
  }
}

class _CircleSurface extends StatefulWidget {
  const _CircleSurface({required this.icon});

  final IconData icon;

  @override
  State<_CircleSurface> createState() => _CircleSurfaceState();
}

class _CircleSurfaceState extends State<_CircleSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: _circleDecoration(_hovered, widget.icon),
    );
  }
}

class _AssistMethodTrigger extends StatefulWidget {
  const _AssistMethodTrigger({required this.label});

  final String label;

  @override
  State<_AssistMethodTrigger> createState() => _AssistMethodTriggerState();
}

class _AssistMethodTriggerState extends State<_AssistMethodTrigger> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: _hovered
              ? XiaColors.primarySoft
              : XiaColors.primarySoft.withOpacity(0),
          borderRadius: BorderRadius.circular(XiaRadius.sm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              translate('Verification method:'),
              style: TextStyle(
                color: XiaColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              widget.label,
              style: TextStyle(
                color: XiaColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.unfold_more,
              size: 16,
              color: _hovered ? XiaColors.primary : XiaColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

Widget _circleDecoration(bool hovered, IconData icon) {
  return Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: hovered ? XiaColors.hoverTint : XiaColors.surface,
      border: Border.all(color: XiaColors.border),
    ),
    child: Icon(icon,
        size: 18, color: hovered ? XiaTheme.accent : XiaTheme.textSecondary),
  );
}
