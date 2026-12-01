import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import '../widgets/xia_quality_pill.dart';

/// Auto-hiding status bar over the custom UI mobile session: back, device name,
/// link quality, display switch and the more menu.
class XiaSessionTopBar extends StatefulWidget {
  const XiaSessionTopBar({
    super.key,
    required this.id,
    required this.ffi,
    required this.onExit,
    required this.onMore,
  });

  final String id;
  final FFI ffi;
  final VoidCallback onExit;
  final VoidCallback onMore;

  @override
  State<XiaSessionTopBar> createState() => _XiaSessionTopBarState();
}

class _XiaSessionTopBarState extends State<XiaSessionTopBar> {
  static const _autoHideDelay = Duration(seconds: 3);

  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _show() {
    if (!mounted) return;
    setState(() => _visible = true);
    _timer?.cancel();
    _timer = Timer(_autoHideDelay, () {
      if (mounted) setState(() => _visible = false);
    });
  }

  void _hide() {
    _timer?.cancel();
    if (mounted) setState(() => _visible = false);
  }

  String get _name {
    final alias = bind.mainGetPeerOptionSync(id: widget.id, key: 'alias');
    return alias.isNotEmpty ? alias : widget.id;
  }

  void _switchDisplay() {
    final pi = widget.ffi.ffiModel.pi;
    if (pi.displays.length < 2 || pi.currentDisplay < 0) return;
    final next = (pi.currentDisplay + 1) % pi.displays.length;
    openMonitorInTheSameTab(next, widget.ffi, pi, updateCursorPos: false);
    _show();
  }

  Widget _iconButton(Widget icon, String tooltip, VoidCallback onPressed) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.10),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withOpacity(0.12)),
      ),
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        onPressed: onPressed,
        icon: icon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hidden = SafeArea(
      key: const ValueKey('xia-session-bar-hidden'),
      bottom: false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _show,
        onVerticalDragDown: (_) => _show(),
        child: const SizedBox(height: 28, width: double.infinity),
      ),
    );
    final bar = SafeArea(
      key: const ValueKey('xia-session-bar'),
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _show,
          child: AnimatedBuilder(
            animation: widget.ffi.ffiModel,
            builder: (context, _) {
              final pi = widget.ffi.ffiModel.pi;
              final displayCount = pi.displays.length;
              final displayIndex = pi.currentDisplay;
              return Row(
                children: [
                  _iconButton(
                    const Icon(Icons.arrow_back_rounded,
                        size: 18, color: Colors.white),
                    translate('Exit session'),
                    widget.onExit,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.10),
                          borderRadius: BorderRadius.circular(17),
                          border:
                              Border.all(color: Colors.white.withOpacity(0.12)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                _name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            XiaQualityPill(
                              ffi: widget.ffi,
                              height: 20,
                              margin: EdgeInsets.zero,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (displayCount > 1) ...[
                    _iconButton(
                      Text(
                        displayIndex >= 0
                            ? '${displayIndex + 1}/$displayCount'
                            : translate('All'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                      ),
                      translate('Switch display'),
                      _switchDisplay,
                    ),
                    const SizedBox(width: 8),
                  ],
                  _iconButton(
                    const Icon(Icons.grid_view_rounded,
                        size: 18, color: Colors.white),
                    translate('More'),
                    () {
                      _hide();
                      widget.onMore();
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: _visible ? bar : hidden,
    );
  }
}
