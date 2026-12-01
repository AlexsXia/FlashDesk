import 'dart:async';

import 'package:flutter/material.dart';

import '../../desktop/pages/remote_page.dart';
import '../design/xia_tokens.dart';
import '../widgets/xia_quality_pill.dart';
import 'xia_remote_tab_bar.dart';

/// Floating tab-bar replacement while a remote window is fullscreen: reveals
/// when the mouse reaches the top edge and hides itself again after idle.
class XiaFullscreenTopBar extends StatefulWidget {
  const XiaFullscreenTopBar({
    super.key,
    required this.page,
    required this.onExit,
  });

  final RemotePage page;
  final VoidCallback onExit;

  @override
  State<XiaFullscreenTopBar> createState() => _XiaFullscreenTopBarState();
}

class _XiaFullscreenTopBarState extends State<XiaFullscreenTopBar> {
  static const _visibleDuration = Duration(seconds: 3);
  static const _hideDelay = Duration(milliseconds: 600);

  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _reveal() {
    if (!mounted) return;
    if (!_visible) setState(() => _visible = true);
    _restartTimer(_visibleDuration);
  }

  void _restartTimer(Duration duration) {
    _timer?.cancel();
    _timer = Timer(duration, () {
      if (mounted && _visible) setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bar = Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: XiaColors.surface.withOpacity(0.95),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: XiaColors.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x2418212B),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              XiaQualityPill(
                ffi: widget.page.ffi,
                light: true,
                margin: const EdgeInsets.only(left: 6, right: 4),
              ),
              XiaControlMenu(page: widget.page, onExit: widget.onExit),
            ],
          ),
        ),
      ),
    );
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: MouseRegion(
        onHover: (_) {
          if (!_visible) {
            setState(() => _visible = true);
          }
          _restartTimer(_visibleDuration);
        },
        onExit: (_) => _restartTimer(_hideDelay),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: _visible
              ? bar
              : const SizedBox(height: 6, width: double.infinity),
        ),
      ),
    );
  }
}
