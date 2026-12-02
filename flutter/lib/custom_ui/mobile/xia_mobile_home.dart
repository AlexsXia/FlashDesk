import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/mobile/pages/settings_page.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/user_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../design/xia_tokens.dart';
import '../theme.dart';
import '../xia_auth.dart';
import '../xia_peer.dart';
import '../xia_wallpaper.dart';
import '../widgets/xia_account.dart';
import '../widgets/xia_components.dart';
import '../widgets/xia_feedback.dart';
import '../widgets/xia_menu.dart';
import '../widgets/xia_platform_icon.dart';
import 'xia_device_detail_page.dart';
import 'xia_mobile_login_page.dart';
import 'xia_settings_page.dart';

/// Xia 远程风格的移动端首页：我的设备 / 远程协助 / 我的。
class XiaMobileHome extends StatefulWidget {
  const XiaMobileHome({super.key});

  @override
  State<XiaMobileHome> createState() => _XiaMobileHomeState();
}

class _XiaMobileHomeState extends State<XiaMobileHome> {
  Color get _bg => XiaColors.background;
  Color get _muted => XiaColors.textSecondary;
  Color get _hairline => XiaColors.divider;

  int _tab = 0;
  Timer? _onlineTimer;
  Timer? _abTimer;
  Timer? _presenceTimer;
  bool _onlineCollapsed = false;
  bool _offlineCollapsed = false;
  bool _favoritesCollapsed = false;
  bool _showAssistPassword = false;
  final Map<Peers, VoidCallback> _peersListeners = {};
  VoidCallback? _serverListener;
  final _assistId = TextEditingController();
  final _searchController = TextEditingController();
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    unawaited(bind.mainLoadRecentPeers());
    unawaited(gFFI.serverModel.fetchID());
    unawaited(xiaSyncDeviceSecret());
    _assistId.addListener(_onAssistIdChanged);
    _initTracking();
  }

  @override
  void dispose() {
    _onlineTimer?.cancel();
    _abTimer?.cancel();
    _presenceTimer?.cancel();
    _peersListeners.forEach((peers, listener) {
      peers.removeListener(listener);
    });
    _peersListeners.clear();
    if (_serverListener != null) {
      gFFI.serverModel.removeListener(_serverListener!);
    }
    _assistId.removeListener(_onAssistIdChanged);
    _assistId.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onAssistIdChanged() {
    if (mounted) setState(() {});
  }

  void _initTracking() {
    void serverListener() {
      if (mounted) setState(() {});
    }

    _serverListener = serverListener;
    gFFI.serverModel.addListener(serverListener);
    for (final peers in [
      gFFI.abModel.peersModel,
      gFFI.favoritePeersModel,
      gFFI.recentPeersModel,
    ]) {
      void listener() {
        if (mounted) setState(() {});
      }

      _peersListeners[peers] = listener;
      peers.addListener(listener);
    }
    _onlineTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _queryOnlineStatuses(),
    );
    _abTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (gFFI.userModel.isLogin) {
        unawaited(gFFI.abModel.pullAb(force: ForcePullAb.current, quiet: true));
      }
    });
    _presenceTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (gFFI.userModel.isLogin) {
        unawaited(xiaSendHeartbeat());
      }
    });
    if (gFFI.userModel.isLogin) {
      unawaited(xiaSendHeartbeat());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _queryOnlineStatuses());
  }

  String get _localId =>
      gFFI.serverModel.serverId.text.replaceAll(' ', '').trim();

  bool _isMobilePeer(Peer peer) {
    final p = peer.platform.toLowerCase();
    return p.contains('android') ||
        p.contains('ios') ||
        p.contains('iphone') ||
        p.contains('ipad');
  }

  List<Peer> _connectable(Iterable<Peer> peers) {
    return peers.where((peer) => peer.id.isNotEmpty).toList();
  }

  bool _isLocalPeer(Peer peer) => _localId.isNotEmpty && peer.id == _localId;

  bool _canControl(Peer peer) => !_isLocalPeer(peer) && !_isMobilePeer(peer);

  List<Peer> _accountPeers() => _connectable(gFFI.abModel.currentAbPeers);

  List<Peer> _favoritePeers() => _connectable(gFFI.favoritePeersModel.peers);

  bool _isFavorite(String id) =>
      gFFI.favoritePeersModel.peers.any((peer) => peer.id == id);

  Future<void> _toggleFavorite(Peer peer) async {
    final favs = (await bind.mainGetFav()).toList();
    if (favs.remove(peer.id)) {
      await bind.mainStoreFav(favs: favs);
    } else {
      favs.add(peer.id);
      await bind.mainStoreFav(favs: favs);
    }
    bind.mainLoadFavPeers();
    if (mounted) setState(() {});
  }

  List<Peer> _allPeers() {
    final result = <Peer>[];
    final seen = <String>{};
    for (final peer in [
      ..._accountPeers(),
      ..._connectable(gFFI.favoritePeersModel.peers),
      ..._connectable(gFFI.recentPeersModel.peers),
    ]) {
      if (seen.add(peer.id)) {
        result.add(peer);
      }
    }
    return result;
  }

  void _queryOnlineStatuses() {
    final ids = _allPeers()
        .where((peer) => !peer.accountDevice)
        .map((peer) => peer.id)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    unawaited(bind.queryOnlines(ids: ids));
  }

  Future<void> _refresh() async {
    if (gFFI.userModel.isLogin) {
      await UserModel.updateOtherModels();
    }
    _queryOnlineStatuses();
    if (mounted) setState(() {});
  }

  Future<void> _openLogin({bool register = false}) async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => XiaMobileLoginPage(initialRegister: register),
      ),
    );
    if (ok == true) {
      xiaToast(translate('Signed in'));
      await UserModel.updateOtherModels();
      _queryOnlineStatuses();
      if (mounted) setState(() {});
    }
  }

  Future<void> _connect(Peer peer) async {
    if (!_canControl(peer)) {
      xiaToast(translate('Unsupported'));
      return;
    }
    if (!peer.online) {
      xiaToast(translate('Device is offline and cannot be connected'));
      return;
    }
    await connect(context, peer.id, password: xiaPeerPassword(peer));
  }

  Future<void> _connectFileTransfer(Peer peer) async {
    if (!_canControl(peer)) {
      xiaToast(translate('Unsupported'));
      return;
    }
    if (!peer.online) {
      xiaToast(translate('Device is offline and cannot be connected'));
      return;
    }
    await connect(
      context,
      peer.id,
      password: xiaPeerPassword(peer),
      isFileTransfer: true,
    );
  }

  void _openDetail(Peer peer) {
    if (_isLocalPeer(peer)) {
      unawaited(_showLocalInfo());
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => XiaDeviceDetailPage(peer: peer)),
    );
  }

  String _maskName(String name) {
    if (RegExp(r'^\d{11}$').hasMatch(name)) {
      return '${name.substring(0, 3)}•••••${name.substring(9)}';
    }
    return name;
  }

  List<Color> _thumbnailColors(String platform) {
    final p = platform.toLowerCase();
    if (p.contains('mac') || p.contains('ios')) {
      return const [Color(0xFF5B7CFA), Color(0xFFB18CFF)];
    }
    if (p.contains('win')) {
      return const [Color(0xFF22C1C3), Color(0xFF2563EB)];
    }
    if (p.contains('android')) {
      return const [Color(0xFF34D399), Color(0xFF0EA5E9)];
    }
    if (p.contains('linux')) {
      return const [Color(0xFFF59E0B), Color(0xFFEF4444)];
    }
    return const [Color(0xFF94A3B8), Color(0xFF475569)];
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final overlay = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness:
          XiaColors.isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: XiaColors.isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: XiaColors.surface,
      systemNavigationBarIconBrightness:
          XiaColors.isDark ? Brightness.light : Brightness.dark,
    );
    return WillPopScope(
      onWillPop: () async {
        if (_tab != 0) {
          setState(() => _tab = 0);
          return false;
        }
        if (_searching) {
          setState(() {
            _searching = false;
            _searchController.clear();
          });
          return false;
        }
        return true;
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlay,
        child: Scaffold(
          backgroundColor: _bg,
          body: IndexedStack(
            index: _tab,
            children: [
              _buildDevicesTab(),
              _buildAssistTab(),
              _buildMeTab(),
            ],
          ),
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              color: XiaColors.surface,
              border: Border(top: BorderSide(color: _hairline, width: 0.5)),
            ),
            child: SafeArea(
              top: false,
              child: BottomNavigationBar(
                currentIndex: _tab,
                onTap: (index) => setState(() => _tab = index),
                type: BottomNavigationBarType.fixed,
                backgroundColor: XiaColors.surface,
                elevation: 0,
                selectedItemColor: XiaTheme.accent,
                unselectedItemColor: _muted,
                selectedFontSize: 12,
                unselectedFontSize: 12,
                selectedLabelStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                unselectedLabelStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                items: [
                  BottomNavigationBarItem(
                    icon: Icon(Icons.devices_outlined),
                    activeIcon: Icon(Icons.devices),
                    label: translate('My devices'),
                  ),
                  BottomNavigationBarItem(
                    icon: Icon(Icons.screen_share_outlined),
                    activeIcon: Icon(Icons.screen_share),
                    label: translate('Remote assistance'),
                  ),
                  BottomNavigationBarItem(
                    icon: Icon(Icons.person_outline),
                    activeIcon: Icon(Icons.person),
                    label: translate('Me'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------- 设备 ----------------------------------

  Widget _buildDevicesTab() {
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    translate('Controllable devices'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: XiaTheme.textPrimary,
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _AllDevicesPill(onTap: _showAllDevices),
                Obx(() {
                  final hasAlert = !gFFI.userModel.isLogin;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: translate('Notifications'),
                        onPressed: _showNotifications,
                        icon: Icon(
                          Icons.notifications_none_rounded,
                          size: 22,
                          color: XiaTheme.textPrimary,
                        ),
                      ),
                      if (hasAlert)
                        Positioned(
                          right: 9,
                          top: 9,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: XiaColors.danger,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  );
                }),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: _searching
                      ? translate('Close search')
                      : translate('Search devices'),
                  onPressed: () => setState(() {
                    _searching = !_searching;
                    if (!_searching) _searchController.clear();
                  }),
                  icon: Icon(
                    _searching ? Icons.close_rounded : Icons.search,
                    size: 21,
                    color: XiaTheme.textPrimary,
                  ),
                ),
              ],
            ),
            if (_searching)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: XiaSearchField(
                  controller: _searchController,
                  hint: translate('Search name or ID'),
                  height: 40,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            if (!_searching) ...[
              const SizedBox(height: 16),
              Obx(() {
                final peer = _featuredPeer();
                if (peer == null) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _featuredHero(peer),
                );
              }),
              _quickToolsCard(),
            ],
            const SizedBox(height: 18),
            Obx(() {
              final query = _searchController.text.trim().toLowerCase();
              final featured = _featuredPeer();
              final featureId = featured?.id;
              final favorites =
                  _favoritePeers().where((p) => p.id != featureId).toList();
              final favoriteIds = favorites.map((p) => p.id).toSet();
              final account =
                  _accountPeers().where((p) => p.id != featureId).toList();
              final recent = _recentOnly(account)
                  .where((peer) =>
                      !favoriteIds.contains(peer.id) && peer.id != featureId)
                  .toList();
              bool matches(Peer peer) =>
                  query.isEmpty ||
                  xiaPeerName(peer).toLowerCase().contains(query) ||
                  peer.id.toLowerCase().contains(query);
              if (query.isNotEmpty) {
                final results = <Peer>[];
                final seen = <String>{};
                for (final peer in [
                  ...favorites,
                  ...account,
                  ...recent,
                  if (featured != null) featured,
                ]) {
                  if (seen.add(peer.id) && matches(peer)) {
                    results.add(peer);
                  }
                }
                if (results.isEmpty) {
                  return XiaEmptyState(
                    icon: Icons.search_off_rounded,
                    title: translate('No matching devices'),
                    message: translate('Try another name or ID'),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _searchHeader(
                        translate('Search results: {${results.length}}')),
                    const SizedBox(height: 10),
                    ...results.map((peer) => _deviceCard(peer)),
                  ],
                );
              }
              final online = account
                  .where((p) =>
                      (p.online || _isLocalPeer(p)) &&
                      !favoriteIds.contains(p.id))
                  .toList();
              final offline = account
                  .where((p) =>
                      !p.online &&
                      !_isLocalPeer(p) &&
                      !favoriteIds.contains(p.id))
                  .toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!gFFI.userModel.isLogin) _loginPrompt(),
                  if (gFFI.userModel.isLogin && account.isEmpty)
                    _accountEmptyOrStatus(),
                  if (favorites.isNotEmpty) ...[
                    _SectionHeader(
                      title: translate('Favorite devices'),
                      collapsed: _favoritesCollapsed,
                      onTap: () => setState(
                          () => _favoritesCollapsed = !_favoritesCollapsed),
                    ),
                    const SizedBox(height: 10),
                    if (!_favoritesCollapsed)
                      ...favorites.map((peer) => _deviceCard(peer)),
                    const SizedBox(height: 10),
                  ],
                  if (online.isNotEmpty) ...[
                    _SectionHeader(
                      title: translate('Online devices: {${online.length}}'),
                      collapsed: _onlineCollapsed,
                      onTap: () =>
                          setState(() => _onlineCollapsed = !_onlineCollapsed),
                    ),
                    const SizedBox(height: 10),
                    if (!_onlineCollapsed)
                      ...online.map((peer) => _deviceCard(peer)),
                    const SizedBox(height: 10),
                  ],
                  if (offline.isNotEmpty) ...[
                    _SectionHeader(
                      title: translate('Offline devices: {${offline.length}}'),
                      collapsed: _offlineCollapsed,
                      onTap: () => setState(
                          () => _offlineCollapsed = !_offlineCollapsed),
                    ),
                    const SizedBox(height: 10),
                    if (!_offlineCollapsed)
                      ...offline.map((peer) => _deviceCard(peer)),
                  ],
                  if (recent.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    _searchHeader(
                        translate('Recent connections: {${recent.length}}')),
                    const SizedBox(height: 10),
                    ...recent.map((peer) => _recentRow(peer)),
                  ],
                ],
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _searchHeader(String title) {
    return Text(
      title,
      style: TextStyle(
        color: XiaColors.textSecondary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      ),
    );
  }

  Widget _quickToolsCard() {
    return Row(
      children: [
        Expanded(
          child: _XiaQuickChip(
            icon: Icons.add_rounded,
            label: translate('Add device'),
            onTap: () => unawaited(_showAddDevice()),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _XiaQuickChip(
            icon: Icons.swap_horiz,
            label: translate('File transfer'),
            onTap: () => unawaited(_showAddDevice(isFileTransfer: true)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _XiaQuickChip(
            icon: Icons.support_agent,
            label: translate('Remote assistance'),
            onTap: () => setState(() => _tab = 1),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _XiaQuickChip(
            icon: Icons.help_outline_rounded,
            label: translate('Help and feedback'),
            onTap: _openHelp,
          ),
        ),
      ],
    );
  }

  Peer? _featuredPeer() {
    final candidates = <Peer>[
      ..._favoritePeers(),
      ..._accountPeers(),
      ..._connectable(gFFI.recentPeersModel.peers),
    ];
    for (final peer in candidates) {
      if (peer.online || _isLocalPeer(peer)) {
        return peer;
      }
    }
    return null;
  }

  Widget _featuredHero(Peer peer) {
    final online = peer.online || _isLocalPeer(peer);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openDetail(peer),
      child: Container(
        height: 184,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(XiaRadius.hero),
          boxShadow: XiaTheme.cardShadow,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            XiaWallpaperLayer(
              peerId: peer.id,
              fallback: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: _thumbnailColors(peer.platform),
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Center(
                  child: Icon(
                    XiaPeerPlatformIcon.iconFor(peer.platform),
                    size: 44,
                    color: Colors.white.withOpacity(0.9),
                  ),
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.38, 1],
                  colors: [Colors.transparent, Color(0xA6000000)],
                ),
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
                        color: online ? XiaColors.success : XiaColors.offline,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      translate(online ? 'Online' : 'Offline'),
                      style: TextStyle(
                        color: XiaColors.textPrimary,
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 64,
              bottom: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    xiaPeerName(peer),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      shadows: [Shadow(blurRadius: 8, color: Colors.black45)],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${peer.id}${peer.platform.isEmpty ? '' : ' · ${peer.platform}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 14,
              bottom: 14,
              child: Material(
                color: XiaColors.primary,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _canControl(peer)
                      ? () => unawaited(_connect(peer))
                      : () => _openDetail(peer),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                        _canControl(peer)
                            ? Icons.desktop_windows
                            : Icons.info_outline,
                        size: 21,
                        color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showNotifications() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: XiaColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        XiaColors.apply(sheetContext);
        final rows = <Widget>[];
        if (!gFFI.userModel.isLogin) {
          rows.add(_notificationTile(
            icon: Icons.person_outline,
            title: translate('Not signed in'),
            message: translate(
                'Sign in to sync your account devices automatically; no manual ID entry needed.'),
            actionLabel: translate('Login'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              unawaited(_openLogin());
            },
          ));
        }
        if (isAndroid && !bind.isOutgoingOnly() && !gFFI.serverModel.isStart) {
          rows.add(_notificationTile(
            icon: Icons.shield_outlined,
            title: translate('Block remote assistance'),
            message: translate(
                'When off, other devices cannot connect to this device'),
            actionLabel: translate('Settings'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              _openSettings();
            },
          ));
        }
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  translate('Notifications'),
                  style: TextStyle(
                    color: XiaTheme.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      translate(
                          'System permissions, the service, and your account are all in order.'),
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: _muted, fontSize: 13, height: 1.5),
                    ),
                  )
                else
                  ...rows,
                const SizedBox(height: 6),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    style: FilledButton.styleFrom(
                      backgroundColor: XiaTheme.accent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(translate('Close')),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _notificationTile({
    required IconData icon,
    required String title,
    required String message,
    required String actionLabel,
    required VoidCallback onTap,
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

  List<Peer> _recentOnly(List<Peer> account) {
    final accountIds = account.map((p) => p.id).toSet();
    final localId = _localId;
    return _connectable(gFFI.recentPeersModel.peers)
        .where((p) =>
            !accountIds.contains(p.id) && (localId.isEmpty || p.id != localId))
        .take(5)
        .toList();
  }

  Widget _recentRow(Peer peer) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: XiaCard(
        radius: XiaRadius.md,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: peer.online ? XiaColors.primarySoft : XiaColors.hover,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                XiaPeerPlatformIcon.iconFor(peer.platform),
                size: 19,
                color: peer.online ? XiaColors.primary : XiaColors.textTertiary,
              ),
            ),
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
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    peer.platform.isEmpty
                        ? (peer.online
                            ? translate('Online')
                            : translate('Offline'))
                        : '${translate(peer.online ? 'Online' : 'Offline')} · ${peer.platform}',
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
              onPressed: () => unawaited(_connect(peer)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddDevice({bool isFileTransfer = false}) async {
    final controller = TextEditingController();
    final ok = await showXiaDialog<bool>(
      context,
      title: translate(isFileTransfer ? 'File transfer' : 'Add device'),
      message: translate(
          "Enter the other device's ID. It will appear in recent connections after connecting."),
      content: XiaTextField(
        controller: controller,
        hint: translate('Device ID'),
        autofocus: true,
        keyboardType: TextInputType.number,
      ),
      actions: [
        xiaDialogTextButton(
            translate('Cancel'), () => Navigator.of(context).pop(false)),
        xiaDialogFilledButton(
            translate('Connect'), () => Navigator.of(context).pop(true)),
      ],
    );
    final id = controller.text.trim();
    controller.dispose();
    if (ok != true || !mounted) return;
    if (id.isEmpty) {
      xiaToast(translate('Please enter a device ID'));
      return;
    }
    await connect(context, id, isFileTransfer: isFileTransfer);
  }

  Future<void> _showLocalInfo() async {
    await showXiaDialog<void>(
      context,
      title: translate('Local device info'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            translate('ID'),
            style: TextStyle(color: XiaColors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 4),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: gFFI.serverModel.serverId,
            builder: (context, value, child) {
              return SelectableText(
                value.text,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          Text(
            translate('One-time Password'),
            style: TextStyle(color: XiaColors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 4),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: gFFI.serverModel.serverPasswd,
            builder: (context, value, child) {
              return SelectableText(
                value.text,
                style: const TextStyle(fontSize: 16, letterSpacing: 1),
              );
            },
          ),
        ],
      ),
      actions: [
        xiaDialogTextButton(translate('Copy ID'), _copyLocalId),
        xiaDialogFilledButton(
            translate('Close'), () => Navigator.of(context).pop()),
      ],
    );
  }

  void _copyLocalId() {
    Clipboard.setData(ClipboardData(text: gFFI.serverModel.serverId.text));
    xiaToast(translate('ID copied'));
  }

  Future<void> _showAbout() async {
    final version = await bind.mainGetVersion();
    if (!mounted) return;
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

  Widget _loginPrompt() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: XiaColors.surface,
        borderRadius: BorderRadius.circular(XiaRadius.lg),
        boxShadow: XiaTheme.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cloud_outlined, color: XiaTheme.accent, size: 22),
              const SizedBox(width: 8),
              Text(
                translate('Sign in to sync account devices'),
                style: TextStyle(
                  color: XiaTheme.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            translate(
                'Sign in to the same account on your phone and computer to see all devices here and connect with one tap.'),
            style: TextStyle(
              color: _muted,
              fontSize: 13,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _openLogin(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: XiaTheme.accent,
                    side: const BorderSide(color: XiaTheme.accent),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(translate('Login')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () => _openLogin(register: true),
                  style: FilledButton.styleFrom(
                    backgroundColor: XiaTheme.accent,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(translate('Register')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _accountEmptyOrStatus() {
    final error = gFFI.abModel.abPullError.value;
    if (error.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 70, bottom: 40),
        child: Column(
          children: [
            Icon(Icons.cloud_off_outlined,
                size: 56, color: XiaColors.textTertiary),
            const SizedBox(height: 14),
            Text(
              translate('Failed to sync account devices'),
              style: TextStyle(
                color: XiaTheme.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                error,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _muted, fontSize: 13, height: 1.5),
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _refresh,
              style: OutlinedButton.styleFrom(
                foregroundColor: XiaColors.primary,
                side: const BorderSide(color: XiaColors.primary),
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(translate('Try again')),
            ),
          ],
        ),
      );
    }
    if (gFFI.abModel.currentAbLoading.value) {
      return Padding(
        padding: EdgeInsets.only(top: 70, bottom: 40),
        child: Center(
          child: Column(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: XiaColors.primary,
                ),
              ),
              SizedBox(height: 14),
              Text(
                translate('Syncing account devices...'),
                style: TextStyle(color: XiaColors.textSecondary, fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }
    return _emptyDevices();
  }

  Widget _emptyDevices() {
    return Padding(
      padding: const EdgeInsets.only(top: 70, bottom: 40),
      child: Column(
        children: [
          Icon(Icons.devices_other, size: 56, color: XiaColors.textTertiary),
          SizedBox(height: 14),
          Text(
            translate('No other devices'),
            style: TextStyle(
              color: XiaTheme.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: 8),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              translate(
                  'Sign in on another device with the same account to see it here'),
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted, fontSize: 13, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _deviceCard(Peer peer) {
    final local = _isLocalPeer(peer);
    final canControl = _canControl(peer);
    final online = local || peer.online;
    return Container(
      height: 88,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: XiaColors.surface,
        borderRadius: BorderRadius.circular(XiaRadius.lg),
        boxShadow: XiaTheme.cardShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openDetail(peer),
          child: Row(
            children: [
              SizedBox(
                width: 96,
                height: 88,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: _thumbnailColors(peer.platform),
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: Center(
                        child: Icon(
                          XiaPeerPlatformIcon.iconFor(peer.platform),
                          size: 34,
                          color: Colors.white.withOpacity(0.9),
                        ),
                      ),
                    ),
                    XiaWallpaperLayer(
                      peerId: peer.id,
                      fallback: const SizedBox.shrink(),
                    ),
                    Positioned(
                      left: 8,
                      top: 8,
                      child: _OnlineBadge(online: online),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      xiaPeerName(peer),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: XiaColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      local
                          ? translate('This device')
                          : '${translate(online ? 'Online' : 'Offline')} · ID ${peer.id}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color:
                            online ? XiaColors.success : XiaColors.textTertiary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (canControl)
                TextButton(
                  onPressed: () => unawaited(_connect(peer)),
                  style: TextButton.styleFrom(
                    backgroundColor: online ? XiaColors.primary : XiaColors.hover,
                    foregroundColor:
                        online ? Colors.white : XiaColors.textSecondary,
                    minimumSize: const Size(58, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(XiaRadius.pill),
                    ),
                  ),
                  child: Text(translate('Connect'),
                      style: TextStyle(fontSize: 13)),
                )
              else
                Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: XiaColors.hover,
                    borderRadius: BorderRadius.circular(XiaRadius.pill),
                  ),
                  child: Text(
                    translate(local ? 'This device' : 'Unsupported'),
                    style: TextStyle(
                      color: XiaColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              SizedBox(
                width: 40,
                height: 44,
                child: Center(
                  child: XiaMenuButton<String>(
                    width: 184,
                    icon: Icons.more_horiz,
                    iconSize: 20,
                    iconButtonSize: 40,
                    onSelected: (value) {
                      switch (value) {
                        case 'favorite':
                          unawaited(_toggleFavorite(peer));
                          break;
                        case 'detail':
                          _openDetail(peer);
                          break;
                        case 'file-transfer':
                          unawaited(_connectFileTransfer(peer));
                          break;
                        case 'copy-id':
                          Clipboard.setData(ClipboardData(text: peer.id));
                          xiaToast(translate('ID copied'));
                          break;
                      }
                    },
                    entriesBuilder: (context) => [
                      if (!local)
                        XiaMenuItem(
                          value: 'favorite',
                          label: translate(_isFavorite(peer.id)
                              ? 'Remove from Favorites'
                              : 'Add to Favorites'),
                          icon: _isFavorite(peer.id)
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                        ),
                      XiaMenuItem(
                        value: 'detail',
                        label: translate('Details'),
                        icon: Icons.info_outline,
                      ),
                      if (canControl)
                        XiaMenuItem(
                          value: 'file-transfer',
                          label: translate('File transfer'),
                          icon: Icons.swap_horiz,
                        ),
                      XiaMenuItem(
                        value: 'copy-id',
                        label: translate('Copy ID'),
                        icon: Icons.copy_outlined,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }

  void _showAllDevices() {
    final peers = _accountPeers();
    _showSheet(
      title: translate('All devices'),
      child: peers.isEmpty
          ? XiaEmptyState(
              icon: Icons.devices_other,
              title: translate('No account devices'),
              message:
                  translate('Sign in and sync your account to see them here'),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 12.0;
                final cardWidth = (constraints.maxWidth - 32 - spacing) / 2;
                final online =
                    peers.where((p) => p.online || _isLocalPeer(p)).toList();
                final offline =
                    peers.where((p) => !p.online && !_isLocalPeer(p)).toList();
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: [
                    if (online.isNotEmpty) ...[
                      _sheetGroupTitle(
                          translate('Online devices: {${online.length}}')),
                      Wrap(
                        spacing: spacing,
                        runSpacing: spacing,
                        children: [
                          for (final peer in online)
                            SizedBox(
                              width: cardWidth,
                              child: _sheetDeviceCard(peer),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (offline.isNotEmpty) ...[
                      _sheetGroupTitle(
                          translate('Offline devices: {${offline.length}}')),
                      Wrap(
                        spacing: spacing,
                        runSpacing: spacing,
                        children: [
                          for (final peer in offline)
                            SizedBox(
                              width: cardWidth,
                              child: _sheetDeviceCard(peer),
                            ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }

  Widget _sheetGroupTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: TextStyle(
          color: XiaColors.textSecondary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _sheetDeviceCard(Peer peer) {
    final local = _isLocalPeer(peer);
    final online = local || peer.online;
    return Material(
      color: XiaColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.of(context).pop();
          _openDetail(peer);
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: online ? XiaColors.primarySoft : XiaColors.hover,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      XiaPeerPlatformIcon.iconFor(peer.platform),
                      color: online ? XiaColors.primary : XiaColors.textTertiary,
                      size: 20,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: online ? XiaColors.success : XiaColors.textTertiary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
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
                local
                    ? translate('This device')
                    : (online
                        ? translate('Online · {${peer.id}}')
                        : translate('Offline · {${peer.id}}')),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: online ? XiaColors.success : _muted,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetDeviceRow(Peer peer) {
    final local = _isLocalPeer(peer);
    final online = local || peer.online;
    return Material(
      color: XiaColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.of(context).pop();
          _openDetail(peer);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: XiaTheme.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  XiaPeerPlatformIcon.iconFor(peer.platform),
                  color: XiaTheme.accent,
                  size: 22,
                ),
              ),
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
                        color: XiaTheme.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      local
                          ? translate('This device')
                          : (online
                              ? translate('Online · {${peer.id}}')
                              : translate('Offline · {${peer.id}}')),
                      style: TextStyle(
                        color: online ? XiaColors.success : _muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: XiaColors.textTertiary, size: 22),
            ],
          ),
        ),
      ),
    );
  }

  void _showSheet({required String title, required Widget child}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          height: MediaQuery.of(sheetContext).size.height * 0.72,
          decoration: BoxDecoration(
            color: _bg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: XiaColors.divider,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 8),
                  child: Row(
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: XiaTheme.textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: Icon(Icons.close, color: XiaTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                Expanded(child: child),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------- 协助 ----------------------------------

  Widget _thisDeviceCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
      decoration: BoxDecoration(
        color: XiaColors.surface,
        borderRadius: BorderRadius.circular(XiaRadius.lg),
        boxShadow: XiaTheme.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            translate('This device'),
            style: TextStyle(
              color: XiaTheme.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            translate('This device ID'),
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: gFFI.serverModel.serverId,
                  builder: (context, value, child) {
                    return SelectableText(
                      value.text,
                      style: TextStyle(
                        color: XiaTheme.textPrimary,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1,
                      ),
                    );
                  },
                ),
              ),
              IconButton(
                tooltip: translate('Copy ID'),
                onPressed: _copyLocalId,
                icon: Icon(
                  Icons.copy_rounded,
                  size: 20,
                  color: XiaTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            translate('One-time Password'),
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: gFFI.serverModel.serverPasswd,
                  builder: (context, value, child) {
                    return Text(
                      _showAssistPassword ? value.text : '••••••••',
                      style: TextStyle(
                        color: XiaTheme.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                      ),
                    );
                  },
                ),
              ),
              IconButton(
                onPressed: () =>
                    setState(() => _showAssistPassword = !_showAssistPassword),
                icon: Icon(
                  _showAssistPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                  color: XiaTheme.textSecondary,
                ),
              ),
              IconButton(
                tooltip: translate('Refresh now'),
                onPressed: () => unawaited(bind.mainUpdateTemporaryPassword()),
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 20,
                  color: XiaTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: XiaPillButton(
              label: translate('Copy and share'),
              icon: Icons.ios_share,
              filled: false,
              height: 42,
              onPressed: _copyAssist,
            ),
          ),
        ],
      ),
    );
  }

  void _copyAssist() {
    final id = gFFI.serverModel.serverId.text;
    final password = gFFI.serverModel.serverPasswd.text;
    Clipboard.setData(ClipboardData(text: '$id $password'));
    xiaToast(translate('Copied'));
  }

  Widget _buildAssistTab() {
    final canConnect = _assistId.text.replaceAll(' ', '').isNotEmpty;
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text(
            translate('Remote assistance'),
            style: TextStyle(
              color: XiaTheme.textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 22),
          if (isAndroid && !bind.isOutgoingOnly()) ...[
            _thisDeviceCard(),
            const SizedBox(height: 14),
          ],
          Container(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
            decoration: BoxDecoration(
              color: XiaColors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  translate('Remote partner device'),
                  style: TextStyle(
                    color: XiaTheme.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  translate(
                      "Start remote control with another device's ID and verification code"),
                  style: TextStyle(
                    color: _muted,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Text(
                      translate('Partner device ID'),
                      style: TextStyle(
                        color: XiaTheme.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _showRecent,
                      style: TextButton.styleFrom(
                        foregroundColor: XiaTheme.accent,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.history, size: 18),
                      label: Text(
                        translate('Recent connections'),
                        style: TextStyle(fontSize: 15),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _assistId,
                  keyboardType: TextInputType.visiblePassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  inputFormatters: [IDTextInputFormatter()],
                  onSubmitted: (_) => _startAssist(),
                  style: TextStyle(
                    color: XiaTheme.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    hintText: translate('Please enter a device ID'),
                    hintStyle: TextStyle(
                      color: XiaColors.textTertiary,
                      fontSize: 16,
                      fontWeight: FontWeight.normal,
                    ),
                    filled: true,
                    fillColor: XiaColors.background,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 16),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 52,
                  child: FilledButton(
                    onPressed: canConnect ? _startAssist : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: XiaTheme.accent,
                      disabledBackgroundColor: XiaTheme.accent.withOpacity(0.38),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      translate('Start remote control'),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _startAssist() async {
    final id = _assistId.text.replaceAll(' ', '').trim();
    if (id.isEmpty) return;
    FocusScope.of(context).unfocus();
    await connect(context, id);
  }

  void _showRecent() {
    final peers = _connectable(gFFI.recentPeersModel.peers);
    _showSheet(
      title: translate('Recent connections'),
      child: peers.isEmpty
          ? XiaEmptyState(
              icon: Icons.history_rounded,
              title: translate('No recent connections'),
              message:
                  translate('Devices you have connected to will appear here'),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              itemCount: peers.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final peer = peers[index];
                return _sheetDeviceRow(peer);
              },
            ),
    );
  }

  // ---------------------------------- 我的 ----------------------------------

  Widget _buildMeTab() {
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Obx(() {
                  final loggedIn = gFFI.userModel.isLogin;
                  final name = loggedIn
                      ? _maskName(gFFI.userModel.displayNameOrUserName)
                      : translate('Login / Register');
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _openAccount,
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 33,
                          backgroundColor: XiaColors.primary,
                          child: const Icon(Icons.person,
                              color: Colors.white, size: 42),
                        ),
                        const SizedBox(width: 14),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: XiaTheme.textPrimary,
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    loggedIn
                                        ? translate('My account')
                                        : translate(
                                            'Sign in to sync account devices'),
                                    style: TextStyle(
                                      color: _muted,
                                      fontSize: 15,
                                    ),
                                  ),
                                  Icon(Icons.chevron_right,
                                      size: 17, color: _muted),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ),
              ScanButton(),
            ],
          ),
          const SizedBox(height: 26),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: XiaColors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                _menuRow(
                    Icons.download_outlined,
                    translate('Received files'),
                    () => _pushSimplePage(
                        translate('Received files'),
                        Icons.download_outlined,
                        translate('No received files'))),
                _menuDivider(),
                _menuRow(
                    Icons.mail_outline,
                    translate('Messages'),
                    () => _pushSimplePage(translate('Messages'),
                        Icons.mail_outline, translate('No messages'))),
                _menuDivider(),
                _menuRow(Icons.notifications_none_rounded,
                    translate('Notifications'), _showNotifications),
                _menuDivider(),
                _menuRow(
                    Icons.computer_outlined,
                    translate('Local device info'),
                    () => unawaited(_showLocalInfo())),
                _menuDivider(),
                _menuRow(Icons.system_update_alt,
                    translate('Check for updates'), checkUpdate),
                _menuDivider(),
                _menuRow(Icons.info_outline, translate('About'),
                    () => unawaited(_showAbout())),
                _menuDivider(),
                _menuRow(Icons.help_outline, translate('Help and feedback'),
                    _openHelp),
                _menuDivider(),
                _menuRow(Icons.headset_mic_outlined,
                    translate('Online support'), _openSupport),
                _menuDivider(),
                _menuRow(Icons.settings_outlined, translate('Settings'),
                    _openSettings),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuRow(IconData icon, String label, VoidCallback onTap) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Row(
            children: [
              Icon(icon, size: 23, color: XiaTheme.textPrimary),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: XiaTheme.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 22, color: XiaColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuDivider() {
    return Divider(
      height: 0.5,
      thickness: 0.5,
      indent: 55,
      endIndent: 16,
      color: _hairline,
    );
  }

  void _pushSimplePage(String title, IconData icon, String message) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _XiaSimplePage(
          title: title,
          icon: icon,
          message: message,
        ),
      ),
    );
  }

  void _openHelp() {
    unawaited(launchUrlString('https://rustdesk.com/docs/'));
  }

  void _openSupport() {
    showXiaDialog<void>(
      context,
      title: translate('Online support'),
      message: translate(
          'Online support is not available yet. See Help and feedback for documentation.'),
      actions: [
        xiaDialogFilledButton(
            translate('Got it'), () => Navigator.of(context).pop()),
      ],
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const XiaSettingsPage()),
    );
  }

  void _openAccount() {
    if (!gFFI.userModel.isLogin) {
      unawaited(_openLogin());
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: XiaColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        XiaColors.apply(sheetContext);
        final displayName = gFFI.userModel.displayNameOrUserName;
        final userName = gFFI.userModel.userName.value;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircleAvatar(
                  radius: 30,
                  backgroundColor: XiaColors.primary,
                  child: Icon(Icons.person, color: Colors.white, size: 38),
                ),
                const SizedBox(height: 12),
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: XiaTheme.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '@$userName',
                  style: TextStyle(color: _muted, fontSize: 13),
                ),
                const SizedBox(height: 18),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.sync, color: XiaTheme.accent),
                  title: Text(translate('Refresh devices')),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await xiaRefreshDevices();
                    _queryOnlineStatuses();
                    if (mounted) setState(() {});
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.logout, color: XiaColors.danger),
                  title: Text(
                    translate('Sign out'),
                    style: TextStyle(color: XiaColors.danger),
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    if (!await xiaConfirmLogout(context)) {
                      return;
                    }
                    await gFFI.userModel.logOut();
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ------------------------------- 小组件 -------------------------------

class _XiaQuickChip extends StatelessWidget {
  const _XiaQuickChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Container(
      height: 64,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: XiaColors.surface,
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
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 21, color: XiaColors.primary),
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: XiaColors.textPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AllDevicesPill extends StatelessWidget {
  const _AllDevicesPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: XiaColors.hover,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.grid_view, size: 17, color: XiaTheme.textPrimary),
              SizedBox(width: 6),
              Text(
                translate('All devices'),
                style: TextStyle(
                  color: XiaTheme.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.collapsed,
    required this.onTap,
  });

  final String title;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                color: XiaColors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              collapsed ? Icons.expand_more : Icons.expand_less,
              size: 18,
              color: XiaColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _OnlineBadge extends StatelessWidget {
  const _OnlineBadge({required this.online});

  final bool online;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.55),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: online ? XiaColors.success : XiaColors.textTertiary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            online ? translate('Online') : translate('Offline'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _XiaSimplePage extends StatelessWidget {
  const _XiaSimplePage({
    required this.title,
    required this.icon,
    required this.message,
  });

  final String title;
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Scaffold(
      backgroundColor: XiaColors.background,
      appBar: AppBar(
        backgroundColor: XiaColors.surface,
        foregroundColor: XiaTheme.textPrimary,
        elevation: 0,
        centerTitle: true,
        title: Text(title),
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: XiaColors.textTertiary),
            const SizedBox(height: 14),
            Text(
              message,
              style: TextStyle(
                color: XiaColors.textSecondary,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
