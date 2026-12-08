import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/main.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:get/get.dart';

import '../design/xia_tokens.dart';
import '../xia_wallpaper.dart';
import '../widgets/xia_exit_confirm.dart';
import '../widgets/xia_platform_icon.dart';
import '../widgets/xia_quality_pill.dart';
import '../widgets/xia_window_controls.dart';

/// Xia 远程风格的远控窗口顶栏：左侧会话标签，右侧窗口按钮。窗口模式下常驻，
/// 全屏模式下由 `showTabBar` 隐藏。
class XiaRemoteTabBar extends StatefulWidget {
  const XiaRemoteTabBar({
    super.key,
    required this.controller,
  });

  final DesktopTabController controller;

  @override
  State<XiaRemoteTabBar> createState() => _XiaRemoteTabBarState();
}

class _XiaRemoteTabBarState extends State<XiaRemoteTabBar> {
  DesktopTabController get controller => widget.controller;
  String? _hoveredTab;
  final DateTime _startedAt = DateTime.now();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  void _addSession() {
    rustDeskWinManager.call(WindowType.Main, kWindowMainWindowOnTop, "");
  }

  RemotePage? _pageOf(TabInfo tab) =>
      tab.page is RemotePage ? tab.page as RemotePage : null;

  String _tabLabel(TabInfo tab) {
    final alias = bind.mainGetPeerOptionSync(id: tab.key, key: 'alias');
    return getDesktopTabLabel(tab.key, alias);
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Obx(() {
      final state = controller.state.value;
      if (state.tabs.isEmpty || stateGlobal.showTabBar.isFalse) {
        return const SizedBox.shrink();
      }
      final selected = state.selected < state.tabs.length
          ? state.tabs[state.selected]
          : state.tabs.first;
      final selectedPage = _pageOf(selected);
      final multi = state.tabs.length > 1;
      return _bar(state, selected, selectedPage, multi);
    });
  }

  Widget _bar(
      DesktopTabState state, TabInfo selected, RemotePage? page, bool multi) {
    final ready = page != null && page.hasState ? page : null;
    return LayoutBuilder(builder: (context, constraints) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) =>
            WindowController.fromWindowId(kWindowId!).startDragging(),
        onDoubleTap: isMacOS || kUseCompatibleUiMode
            ? null
            : () => toggleMaximize(false)
                .then((value) => stateGlobal.setMaximized(value)),
        child: Container(
          height: kXiaRemoteTabBarHeight,
          padding: EdgeInsets.only(left: isMacOS ? 78 : 10, right: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFD7DCE0),
            border: Border(bottom: BorderSide(color: XiaColors.border)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1A10181E),
                blurRadius: 18,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    if (multi)
                      for (final tab in state.tabs)
                        Flexible(child: _tabChip(tab, tab.key == selected.key))
                    else if (ready != null)
                      Flexible(child: _peerHeader(selected, ready))
                    else
                      Flexible(
                        child: Text(
                          _tabLabel(selected),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: XiaColors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (multi && ready != null)
                      XiaQualityPill(ffi: ready.ffi, light: true),
                    if (ready != null && constraints.maxWidth >= 800)
                      _displayChip(ready),
                    if (ready != null) _elapsedChip(),
                  ],
                ),
              ),
              _divider(),
              _iconButton(
                Icons.add,
                translate('New Connection'),
                _addSession,
              ),
              if (ready != null && !multi)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: _disconnectButton(selected),
                ),
              if (!isMacOS && !kUseCompatibleUiMode)
                XiaWindowControls(
                  isMainWindow: false,
                  iconColor: XiaColors.textSecondary,
                ),
            ],
          ),
        ),
      );
    });
  }

  String get _elapsed {
    final d = DateTime.now().difference(_startedAt);
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '${two(h)}:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  String _displayLabel(PeerInfo pi) {
    if (pi.currentDisplay == kAllDisplayValue) {
      return translate('All screens');
    }
    final index = pi.currentDisplay >= 0 ? pi.currentDisplay : 0;
    final display = index < pi.displays.length ? pi.displays[index] : null;
    final resolution = display == null || display.width <= 0
        ? ''
        : ' · ${display.width}×${display.height}';
    return '${translate('Display {${index + 1}}')}$resolution';
  }

  void _switchNextDisplay(RemotePage page) {
    final ffi = page.ffi;
    final pi = ffi.ffiModel.pi;
    if (pi.displays.length < 2 || pi.currentDisplay < 0) {
      return;
    }
    final next = (pi.currentDisplay + 1) % pi.displays.length;
    openMonitorInTheSameTab(next, ffi, pi);
  }

  Widget _displayChip(RemotePage page) {
    final pi = page.ffi.ffiModel.pi;
    final canSwitch = pi.displays.length > 1;
    return Padding(
      padding: const EdgeInsets.only(left: 10),
      child: MouseRegion(
        cursor: canSwitch ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: canSwitch ? () => _switchNextDisplay(page) : null,
          child: Container(
            height: 24,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: XiaColors.hover,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: XiaColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.monitor_outlined,
                  size: 13,
                  color: XiaColors.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  _displayLabel(pi),
                  style: TextStyle(
                    fontSize: 11,
                    color: XiaColors.textSecondary,
                  ),
                ),
                if (canSwitch) ...[
                  const SizedBox(width: 2),
                  Icon(
                    Icons.expand_more,
                    size: 13,
                    color: XiaColors.textTertiary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _elapsedChip() {
    return Padding(
      padding: const EdgeInsets.only(left: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule, size: 13, color: XiaColors.textTertiary),
          const SizedBox(width: 4),
          Text(
            _elapsed,
            style: TextStyle(fontSize: 11, color: XiaColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _divider() {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: XiaColors.divider,
    );
  }

  Widget _peerHeader(TabInfo tab, RemotePage page) {
    final label = _tabLabel(tab);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: SizedBox(
            width: 26,
            height: 26,
            child: XiaWallpaperLayer(
              peerId: tab.key,
              fallback: ColoredBox(
                color: XiaColors.primarySoft,
                child: Icon(
                  XiaPeerPlatformIcon.iconFor(page.ffi.ffiModel.pi.platform),
                  size: 15,
                  color: XiaColors.primary,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: XiaColors.textPrimary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 1),
            XiaQualityPill(
              ffi: page.ffi,
              height: 20,
              margin: EdgeInsets.zero,
              light: true,
            ),
          ],
        ),
      ],
    );
  }

  Widget _disconnectButton(TabInfo tab) {
    return Tooltip(
      message: translate('Exit session'),
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => _confirmExit(tab),
          borderRadius: BorderRadius.circular(8),
          hoverColor: XiaColors.danger.withOpacity(0.06),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: XiaColors.danger.withOpacity(0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.power_settings_new,
                    size: 14, color: XiaColors.danger),
                const SizedBox(width: 5),
                Text(
                  translate('Disconnect'),
                  style: const TextStyle(
                    color: XiaColors.danger,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmExit(TabInfo tab) async {
    final ok = await xiaConfirmDisconnect(
      context,
      peerName: _tabLabel(tab),
      tabCount: controller.length,
    );
    if (!ok || !mounted) {
      return;
    }
    xiaWindowExitConfirmed = true;
    WindowController.fromWindowId(kWindowId!).close();
  }

  Widget _tabChip(TabInfo tab, bool selected) {
    final page = _pageOf(tab);
    final label = _tabLabel(tab);
    final hovered = _hoveredTab == tab.key;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hoveredTab = tab.key),
        onExit: (_) {
          if (_hoveredTab == tab.key) {
            setState(() => _hoveredTab = null);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => controller.jumpToByKey(tab.key),
          child: Container(
            height: 32,
            padding: const EdgeInsets.only(left: 10, right: 6),
            decoration: BoxDecoration(
              color: selected
                  ? XiaColors.primarySoft
                  : hovered
                      ? XiaColors.hoverTint
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  XiaPeerPlatformIcon.iconFor(page != null && page.hasState
                      ? page.ffi.ffiModel.pi.platform
                      : ''),
                  size: 14,
                  color: selected ? XiaColors.primary : XiaColors.textSecondary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected
                          ? XiaColors.textPrimary
                          : XiaColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                if (tab.closable)
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: () async {
                        if (!await xiaConfirmDisconnect(context,
                            peerName: label)) {
                          return;
                        }
                        if (tab.onTabCloseButton != null) {
                          tab.onTabCloseButton!();
                        } else {
                          controller.closeBy(tab.key);
                        }
                      },
                      hoverColor: XiaColors.hoverTint,
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(
                          Icons.close,
                          size: 12,
                          color: XiaColors.textTertiary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconButton(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          hoverColor: XiaColors.hoverTint,
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, size: 16, color: XiaColors.textSecondary),
          ),
        ),
      ),
    );
  }
}
