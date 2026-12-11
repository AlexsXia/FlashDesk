import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart'
    show togglePrivacyModeTime;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';

import '../design/xia_tokens.dart';
import '../widgets/xia_exit_confirm.dart';

class _SessionMenuColors {
  static const header = Color(0xFF1E7BF6);
  static const panel = Color(0xFFE9F2FC);
  static const hover = Color(0xFFD8E9FB);
  static const text = Color(0xFF1F2A37);
  static const muted = Color(0xFF64748B);
  static const divider = Color(0xFFD3E2F1);
  static const border = Color(0xFFCFE0F0);
  static const danger = Color(0xFFE5484D);
  static const subPanel = Colors.white;
  static const subBorder = Color(0xFFE1EAF4);
  static const subHover = Color(0xFFF0F6FC);
}

/// Opens the Xia-style session settings panel under [anchorRect].
Future<void> showXiaSessionMenu(
  BuildContext context, {
  required RemotePage page,
  required Rect anchorRect,
  required VoidCallback onExit,
}) {
  return Navigator.of(context).push<void>(_XiaSessionMenuRoute(
    page: page,
    anchorRect: anchorRect,
    onExit: onExit,
  ));
}

class _XiaSessionMenuRoute extends PopupRoute<void> {
  _XiaSessionMenuRoute({
    required this.page,
    required this.anchorRect,
    required this.onExit,
  });

  final RemotePage page;
  final Rect anchorRect;
  final VoidCallback onExit;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 130);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _XiaSessionMenu(
      page: page,
      anchorRect: anchorRect,
      onExit: onExit,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
      child: child,
    );
  }
}

class _MainEntry {
  _MainEntry({
    required this.height,
    required this.builder,
    this.group,
  });

  final double height;
  final int? group;
  final WidgetBuilder builder;
}

class _XiaSessionMenu extends StatefulWidget {
  const _XiaSessionMenu({
    required this.page,
    required this.anchorRect,
    required this.onExit,
  });

  final RemotePage page;
  final Rect anchorRect;
  final VoidCallback onExit;

  @override
  State<_XiaSessionMenu> createState() => _XiaSessionMenuState();
}

class _XiaSessionMenuState extends State<_XiaSessionMenu> {
  static const double _panelWidth = 248;
  static const double _headerHeight = 38;
  static const double _rowHeight = 34;
  static const double _subWidth = 216;
  static const double _subRowHeight = 32;
  static const double _dividerHeight = 13;

  String _quality = '';
  String _viewStyle = '';
  String _fps = '60';
  String _codec = '';
  List<String> _codecs = const [];

  /// 0 = display list, 1 = quality, 2 = display mode, 3 = sound,
  /// 4 = security, 5 = tools.
  int? _openGroup;
  Timer? _autoCloseTimer;

  FFI get _ffi => widget.page.ffi;
  PeerInfo get _pi => _ffi.ffiModel.pi;
  SessionID get _sessionId => _ffi.sessionId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _autoCloseTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final quality = await bind.sessionGetImageQuality(sessionId: _sessionId);
    final viewStyle =
        await bind.sessionGetViewStyle(sessionId: _sessionId) ?? '';
    final fps =
        await bind.sessionGetOption(sessionId: _sessionId, arg: 'custom-fps');
    final codec = await bind.sessionGetOption(
        sessionId: _sessionId, arg: kOptionCodecPreference);
    final alternative =
        await bind.sessionAlternativeCodecs(sessionId: _sessionId);
    final codecs = <String>[];
    try {
      final map = jsonDecode(alternative);
      for (final key in const ['vp8', 'av1', 'h264', 'h265']) {
        if (map[key] == true) {
          codecs.add(key);
        }
      }
    } catch (e) {
      debugPrint('Failed to parse alternative codecs: $e');
    }
    if (!mounted) return;
    setState(() {
      _quality = quality ?? '';
      _viewStyle = viewStyle;
      _fps = (fps == null || fps.isEmpty) ? '60' : fps;
      _codec = codec ?? '';
      _codecs = codecs;
    });
  }

  Future<void> _setQuality(String value) async {
    await bind.sessionSetImageQuality(sessionId: _sessionId, value: value);
    if (mounted) setState(() => _quality = value);
  }

  Future<void> _setViewStyle(String value) async {
    await bind.sessionSetViewStyle(sessionId: _sessionId, value: value);
    await widget.page.ffi.canvasModel.updateViewStyle();
    if (mounted) setState(() => _viewStyle = value);
  }

  bool get _resolutionSwitchable =>
      _ffi.ffiModel.keyboard &&
      _pi.currentDisplay != kAllDisplayValue &&
      (_ffi.ffiModel.isVirtualDisplayResolution || _pi.resolutions.length > 1);

  List<Resolution> get _sortedResolutions {
    final list = [..._pi.resolutions];
    list.sort((a, b) {
      final area = b.width * b.height - a.width * a.height;
      return area != 0 ? area : b.width - a.width;
    });
    return list;
  }

  Future<void> _changeResolution(int width, int height) async {
    if (_pi.currentDisplay == kAllDisplayValue) {
      return;
    }
    final display = _pi.tryGetDisplayIfNotAllDisplay();
    if (display != null && display.width == width && display.height == height) {
      return;
    }
    await bind.sessionChangeResolution(
      sessionId: _sessionId,
      display: _pi.currentDisplay,
      width: width,
      height: height,
    );
  }

  Future<void> _setFps(int fps) async {
    await bind.sessionSetCustomFps(sessionId: _sessionId, fps: fps);
    if (mounted) setState(() => _fps = fps.toString());
  }

  Future<void> _setCodec(String value) async {
    await bind.sessionPeerOption(
        sessionId: _sessionId, name: kOptionCodecPreference, value: value);
    await bind.sessionChangePreferCodec(sessionId: _sessionId);
    if (mounted) setState(() => _codec = value);
  }

  String get _autoCodecLabel {
    final format = widget.page.ffi.qualityMonitorModel.data.codecFormat;
    final suffix =
        format == null || format.isEmpty ? '' : ' (${format.toUpperCase()})';
    return '${translate('Auto')}$suffix';
  }

  void _switchNextDisplay() {
    if (_pi.displays.length < 2 || _pi.currentDisplay < 0) {
      return;
    }
    final next = (_pi.currentDisplay + 1) % _pi.displays.length;
    _switchDisplay(next);
  }

  void _switchDisplay(int index) {
    openMonitorInTheSameTab(index, _ffi, _pi);
    _close();
  }

  void _toggleOption(String option) {
    bind.sessionToggleOption(sessionId: _sessionId, value: option);
    setState(() {});
  }

  List<dynamic>? get _privacyImpls =>
      _pi.platformAdditions[kPlatformAdditionsSupportedPrivacyModeImpl]
          as List?;

  bool get _privacyToggleAvailable {
    final ffiModel = _ffi.ffiModel;
    final state = PrivacyModeState.find(widget.page.id);
    if (_ffi.connType != ConnType.defaultConn) return false;
    if (ffiModel.permissions['privacy_mode'] == false && state.isEmpty) {
      return false;
    }
    return !ffiModel.viewOnly && (_privacyImpls?.length ?? 1) <= 1;
  }

  void _togglePrivacy() {
    final state = PrivacyModeState.find(widget.page.id);
    final impls = _privacyImpls;
    if (impls == null) {
      bind.sessionToggleOption(sessionId: _sessionId, value: 'privacy-mode');
    } else if (impls.length == 1) {
      final implKey = (impls[0] as List)[0] as String;
      bind.sessionTogglePrivacyMode(
          sessionId: _sessionId, implKey: implKey, on: state.isEmpty);
    }
    togglePrivacyModeTime = DateTime.now();
    if (mounted) setState(() {});
  }

  Future<void> _openFileTransfer() async {
    final page = widget.page;
    final ffi = page.ffi;
    await connect(
      context,
      page.id,
      loginMethod: bind.sessionGetCommonSync(
              sessionId: ffi.sessionId, key: 'login_method', param: '') ??
          '',
      isFileTransfer: true,
      connToken: bind.sessionGetConnToken(sessionId: ffi.sessionId),
    );
    if (mounted) _close();
  }

  void _openChat() {
    widget.page.ffi.chatModel.toggleChatOverlay();
    _close();
  }

  void _requestVoiceCall() {
    unawaited(bind.sessionRequestVoiceCall(sessionId: _sessionId));
    _close();
  }

  void _toggleRecording() {
    widget.page.ffi.recordingModel.toggle();
  }

  void _toggleWindowMode() {
    if (_pi.windowMode.value) {
      bind.sessionExitWindowMode(sessionId: _sessionId);
    } else {
      bind.sessionRequestWindowList(sessionId: _sessionId);
    }
    _close();
  }

  void _toggleFullscreen() {
    stateGlobal.setFullscreen(!stateGlobal.fullscreen.isTrue);
    setState(() {});
  }

  Future<void> _confirmExit() async {
    final alias = bind.mainGetPeerOptionSync(id: widget.page.id, key: 'alias');
    final ok = await xiaConfirmDisconnect(
      context,
      peerName: alias.isNotEmpty ? alias : widget.page.id,
      tabCount: widget.page.tabController?.length ?? 1,
    );
    if (!ok || !mounted) return;
    xiaWindowExitConfirmed = true;
    widget.onExit();
  }

  void _close() {
    if (mounted) Navigator.of(context).maybePop();
  }

  void _cancelAutoClose() {
    _autoCloseTimer?.cancel();
    _autoCloseTimer = null;
  }

  void _scheduleAutoClose() {
    _autoCloseTimer?.cancel();
    _autoCloseTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) {
        return;
      }
      final route = ModalRoute.of(context);
      if (route != null && route.isCurrent) {
        Navigator.of(context).maybePop();
      }
    });
  }

  Widget _autoHideOnPointerExit(Widget child) {
    return MouseRegion(
      onEnter: (_) => _cancelAutoClose(),
      onExit: (_) => _scheduleAutoClose(),
      child: child,
    );
  }

  String _displayLabel(int index) {
    final display =
        index >= 0 && index < _pi.displays.length ? _pi.displays[index] : null;
    final resolution = display == null || display.width <= 0
        ? ''
        : ' (${display.width}×${display.height})';
    return '${translate('Display')} ${index + 1}$resolution';
  }

  String _headerLabel() {
    if (_pi.currentDisplay == kAllDisplayValue) {
      return translate('All screens');
    }
    final index = _pi.currentDisplay >= 0 ? _pi.currentDisplay : 0;
    return _displayLabel(index);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ffi.ffiModel,
      builder: (context, _) => _menu(context),
    );
  }

  Widget _menu(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final anchor = widget.anchorRect;
    final entries = _mainEntries();
    final groupOffsets = <int, double>{};
    var y = _headerHeight + 6;
    for (final entry in entries) {
      if (entry.group != null) {
        groupOffsets[entry.group!] = y;
      }
      y += entry.height;
    }
    final panelHeight = y + 6;

    final left = math.max(
        8.0,
        math.min(anchor.center.dx - _panelWidth / 2,
            screen.width - _panelWidth - 8));
    var top = anchor.bottom + 8;
    if (top + panelHeight > screen.height - 8) {
      final above = anchor.top - 8 - panelHeight;
      top = above >= 8 ? above : math.max(8.0, screen.height - panelHeight - 8);
    }

    Widget? subPanel;
    double subLeft = 0;
    double subTop = 0;
    final group = _openGroup;
    if (group != null) {
      final subEntries = _subEntries(group);
      var subHeight = 12.0;
      for (final entry in subEntries) {
        subHeight += entry.height;
      }
      final desired =
          group == 0 ? top + 2 : top + (groupOffsets[group] ?? 0) - 6;
      subTop = math.max(8.0, math.min(desired, screen.height - subHeight - 8));
      final leftCandidate = left - 8 - _subWidth;
      subLeft = leftCandidate >= 8
          ? leftCandidate
          : math.max(8.0,
              math.min(left + _panelWidth + 8, screen.width - _subWidth - 8));
      subPanel = _panel(
        width: _subWidth,
        color: _SessionMenuColors.subPanel,
        borderColor: _SessionMenuColors.subBorder,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final entry in subEntries) entry.builder(context)],
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.of(context).maybePop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: _panelWidth,
              child: _autoHideOnPointerExit(_panel(
                width: _panelWidth,
                color: _SessionMenuColors.panel,
                borderColor: _SessionMenuColors.border,
                header: _header(),
                body: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final entry in entries) entry.builder(context)
                  ],
                ),
              )),
            ),
            if (subPanel != null)
              Positioned(
                left: subLeft,
                top: subTop,
                width: _subWidth,
                child: _autoHideOnPointerExit(subPanel),
              ),
          ],
        ),
      ),
    );
  }

  Widget _panel({
    required double width,
    required Color color,
    required Color borderColor,
    Widget? header,
    required Widget body,
  }) {
    final screenHeight = MediaQuery.of(context).size.height;
    return Container(
      width: width,
      constraints: BoxConstraints(maxHeight: screenHeight - 16),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
        boxShadow: const [
          BoxShadow(
            color: Color(0x2E25415F),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null) header,
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: body,
            ),
          ),
        ],
      ),
    );
  }

  Widget _header() {
    final multi = _pi.displays.length > 1;
    final row = Container(
      height: _headerHeight,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: _SessionMenuColors.header,
      child: Row(
        children: [
          const Icon(Icons.monitor_outlined, size: 17, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _headerLabel(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (multi)
            const Icon(Icons.chevron_right, size: 17, color: Colors.white),
        ],
      ),
    );
    if (!multi) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (_openGroup != 0) setState(() => _openGroup = 0);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _openGroup = _openGroup == 0 ? null : 0),
        child: row,
      ),
    );
  }

  List<_MainEntry> _mainEntries() {
    final multi = _pi.displays.length > 1;
    final fullscreen = stateGlobal.fullscreen.isTrue;
    return [
      if (multi)
        _MainEntry(
          height: _rowHeight,
          builder: (_) => _row(
            icon: Icons.switch_video,
            label: translate('Switch to next display'),
            onTap: _switchNextDisplay,
          ),
        ),
      _MainEntry(
        height: _rowHeight,
        group: 1,
        builder: (_) =>
            _groupRow(Icons.image_outlined, translate('Image Quality'), 1),
      ),
      _MainEntry(
        height: _rowHeight,
        group: 2,
        builder: (_) =>
            _groupRow(Icons.window_outlined, translate('Display mode'), 2),
      ),
      if (_pi.platform == kPeerPlatformMacOS ||
          _pi.platform == kPeerPlatformWindows)
        _MainEntry(
          height: _rowHeight,
          builder: (_) => _row(
            icon: _pi.windowMode.value
                ? Icons.close_fullscreen
                : Icons.window_outlined,
            label: _pi.windowMode.value
                ? translate('Exit window mode')
                : translate('Window mode'),
            onTap: _toggleWindowMode,
          ),
        ),
      _MainEntry(
        height: _rowHeight,
        group: 3,
        builder: (_) =>
            _groupRow(Icons.volume_up_outlined, translate('Sound'), 3),
      ),
      _MainEntry(
        height: _rowHeight,
        group: 4,
        builder: (_) =>
            _groupRow(Icons.shield_outlined, translate('Security'), 4),
      ),
      _MainEntry(
        height: _rowHeight,
        group: 5,
        builder: (_) =>
            _groupRow(Icons.handyman_outlined, translate('Tools'), 5),
      ),
      _MainEntry(height: _dividerHeight, builder: (_) => _divider()),
      _MainEntry(
        height: _rowHeight,
        builder: (_) => _row(
          icon: fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
          label: fullscreen
              ? translate('Exit Fullscreen')
              : translate('Fullscreen'),
          onTap: _toggleFullscreen,
        ),
      ),
      _MainEntry(
        height: _rowHeight,
        builder: (_) => _row(
          icon: Icons.power_settings_new,
          label: translate('Exit session'),
          danger: true,
          onTap: _confirmExit,
        ),
      ),
    ];
  }

  List<_MainEntry> _subEntries(int group) {
    switch (group) {
      case 0:
        final current = _pi.currentDisplay;
        return [
          for (var i = 0; i < _pi.displays.length; i++)
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                _displayLabel(i),
                selected: current == i,
                onTap: () => _switchDisplay(i),
              ),
            ),
        ];
      case 1:
        return [
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Smooth'),
              selected: _quality == kRemoteImageQualityLow,
              onTap: () => _setQuality(kRemoteImageQualityLow),
            ),
          ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Balanced'),
              selected: _quality == kRemoteImageQualityBalanced,
              onTap: () => _setQuality(kRemoteImageQualityBalanced),
            ),
          ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('HD'),
              selected: _quality == kRemoteImageQualityBest,
              onTap: () => _setQuality(kRemoteImageQualityBest),
            ),
          ),
          _MainEntry(height: _dividerHeight, builder: (_) => _divider()),
          for (final value in const [30, 60, 90, 144])
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                '$value FPS',
                selected: _fps == '$value',
                onTap: () => _setFps(value),
              ),
            ),
          _MainEntry(height: _dividerHeight, builder: (_) => _divider()),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              _autoCodecLabel,
              selected: _codec.isEmpty || _codec == 'auto',
              onTap: () => _setCodec('auto'),
            ),
          ),
          if (_codecs.contains('vp8'))
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                'VP8',
                selected: _codec == 'vp8',
                onTap: () => _setCodec('vp8'),
              ),
            ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              'VP9',
              selected: _codec == 'vp9',
              onTap: () => _setCodec('vp9'),
            ),
          ),
          if (_codecs.contains('av1'))
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                'AV1',
                selected: _codec == 'av1',
                onTap: () => _setCodec('av1'),
              ),
            ),
          if (_codecs.contains('h264'))
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                'H264',
                selected: _codec == 'h264',
                onTap: () => _setCodec('h264'),
              ),
            ),
          if (_codecs.contains('h265'))
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                'H265',
                selected: _codec == 'h265',
                onTap: () => _setCodec('h265'),
              ),
            ),
        ];
      case 2:
        final fullscreen = stateGlobal.fullscreen.isTrue;
        final display = _pi.tryGetDisplayIfNotAllDisplay();
        return [
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Fit to window'),
              selected: _viewStyle == kRemoteViewStyleAdaptive,
              onTap: () => _setViewStyle(kRemoteViewStyleAdaptive),
            ),
          ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Original size'),
              selected: _viewStyle == kRemoteViewStyleOriginal,
              onTap: () => _setViewStyle(kRemoteViewStyleOriginal),
            ),
          ),
          _MainEntry(height: _dividerHeight, builder: (_) => _divider()),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              fullscreen
                  ? translate('Exit Fullscreen')
                  : translate('Fullscreen'),
              onTap: _toggleFullscreen,
            ),
          ),
          if (_resolutionSwitchable) ...[
            _MainEntry(height: _dividerHeight, builder: (_) => _divider()),
            if (display != null &&
                display.isOriginalResolutionSet &&
                !display.isOriginalResolution &&
                _pi.resolutions.any((resolution) =>
                    resolution.width == display.originalWidth &&
                    resolution.height == display.originalHeight))
              _MainEntry(
                height: _subRowHeight,
                builder: (_) => _subRow(
                  '${translate('resolution_original_tip')} ${display.originalWidth} × ${display.originalHeight}',
                  onTap: () => _changeResolution(
                      display.originalWidth, display.originalHeight),
                ),
              ),
            for (final resolution in _sortedResolutions)
              _MainEntry(
                height: _subRowHeight,
                builder: (_) => _subRow(
                  '${resolution.width} × ${resolution.height}',
                  selected: display != null &&
                      display.width == resolution.width &&
                      display.height == resolution.height,
                  onTap: () =>
                      _changeResolution(resolution.width, resolution.height),
                ),
              ),
          ],
        ];
      case 3:
        final audioOff = bind.sessionGetToggleOptionSync(
            sessionId: _sessionId, arg: 'disable-audio');
        return [
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Mute'),
              selected: audioOff,
              onTap: () {
                if (!audioOff) _toggleOption('disable-audio');
              },
            ),
          ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Unmute'),
              selected: !audioOff,
              onTap: () {
                if (audioOff) _toggleOption('disable-audio');
              },
            ),
          ),
        ];
      case 4:
        final clipboardOff = bind.sessionGetToggleOptionSync(
            sessionId: _sessionId, arg: 'disable-clipboard');
        final privacyOn = PrivacyModeState.find(widget.page.id).isNotEmpty;
        final ffiModel = _ffi.ffiModel;
        return [
          if (_privacyToggleAvailable)
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                translate('Privacy mode'),
                selected: privacyOn,
                onTap: _togglePrivacy,
              ),
            ),
          if (ffiModel.permissions['clipboard'] != false &&
              ffiModel.keyboard &&
              !ffiModel.viewOnly)
            _MainEntry(
              height: _subRowHeight,
              builder: (_) => _subRow(
                clipboardOff
                    ? translate('Enable clipboard sync')
                    : translate('Disable clipboard sync'),
                onTap: () => _toggleOption('disable-clipboard'),
              ),
            ),
        ];
      case 5:
        return [
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('File transfer'),
              onTap: _openFileTransfer,
            ),
          ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Chat window'),
              onTap: _openChat,
            ),
          ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => _subRow(
              translate('Voice call'),
              onTap: _requestVoiceCall,
            ),
          ),
          _MainEntry(
            height: _subRowHeight,
            builder: (_) => AnimatedBuilder(
              animation: _ffi.recordingModel,
              builder: (_, __) => _subRow(
                translate('Recording'),
                selected: _ffi.recordingModel.start,
                onTap: _toggleRecording,
              ),
            ),
          ),
        ];
      default:
        return const [];
    }
  }

  Widget _row({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool danger = false,
  }) {
    return _MenuRow(
      height: _rowHeight,
      icon: icon,
      label: label,
      danger: danger,
      hoverColor: _SessionMenuColors.hover,
      onTap: onTap,
    );
  }

  Widget _groupRow(IconData icon, String label, int group) {
    return _MenuRow(
      height: _rowHeight,
      icon: icon,
      label: label,
      chevron: true,
      active: _openGroup == group,
      hoverColor: _SessionMenuColors.hover,
      onTap: () =>
          setState(() => _openGroup = _openGroup == group ? null : group),
      onEnter: () {
        if (_openGroup != group) setState(() => _openGroup = group);
      },
    );
  }

  Widget _subRow(
    String label, {
    bool selected = false,
    VoidCallback? onTap,
  }) {
    return _MenuRow(
      height: _subRowHeight,
      label: label,
      selected: selected,
      checkLeading: true,
      hoverColor: _SessionMenuColors.subHover,
      onTap: onTap,
    );
  }

  Widget _divider() {
    return Container(
      height: _dividerHeight,
      alignment: Alignment.center,
      child: Container(
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        color: _SessionMenuColors.divider,
      ),
    );
  }
}

class _MenuRow extends StatefulWidget {
  const _MenuRow({
    required this.label,
    required this.height,
    this.icon,
    this.chevron = false,
    this.danger = false,
    this.active = false,
    this.selected = false,
    this.checkLeading = false,
    this.onTap,
    this.onEnter,
    this.hoverColor = _SessionMenuColors.hover,
  });

  final String label;
  final double height;
  final IconData? icon;
  final bool chevron;
  final bool danger;
  final bool active;
  final bool selected;
  final bool checkLeading;
  final VoidCallback? onTap;
  final VoidCallback? onEnter;
  final Color hoverColor;

  @override
  State<_MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<_MenuRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final labelColor =
        widget.danger ? _SessionMenuColors.danger : _SessionMenuColors.text;
    final iconColor =
        widget.danger ? _SessionMenuColors.danger : _SessionMenuColors.muted;
    final highlighted = _hovered || widget.active;
    return MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
        widget.onEnter?.call();
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: highlighted ? widget.hoverColor : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              if (widget.checkLeading)
                SizedBox(
                  width: 22,
                  child: widget.selected
                      ? const Icon(Icons.check,
                          size: 15, color: XiaColors.primary)
                      : null,
                ),
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 17, color: iconColor),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: labelColor, fontSize: 13),
                ),
              ),
              if (widget.chevron) ...[
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right,
                    size: 16, color: _SessionMenuColors.muted),
              ],
              if (widget.selected && !widget.checkLeading) ...[
                const SizedBox(width: 8),
                const Icon(Icons.check, size: 15, color: XiaColors.primary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
