import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:get/get.dart';

import '../design/uu_tokens.dart';
import 'uu_session_menu.dart';

/// Session chrome for UU mode: a small pill that expands into a status strip
/// with the session settings button.
class UuSessionCapsule extends StatefulWidget {
  const UuSessionCapsule({
    super.key,
    required this.page,
    required this.onExit,
  });

  final RemotePage page;
  final VoidCallback onExit;

  @override
  State<UuSessionCapsule> createState() => _UuSessionCapsuleState();
}

class _UuSessionCapsuleState extends State<UuSessionCapsule> {
  bool _expanded = false;
  final GlobalKey _menuKey = GlobalKey();

  FFI get _ffi => widget.page.ffi;

  void _openMenu() {
    final box = _menuKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    unawaited(showUuSessionMenu(
      context,
      page: widget.page,
      anchorRect: rect,
      onExit: widget.onExit,
    ));
  }

  @override
  Widget build(BuildContext context) {
    UuColors.apply(context);
    return AnimatedSize(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedBuilder(
        animation: Listenable.merge([_ffi.qualityMonitorModel, _ffi.ffiModel]),
        builder: (context, _) =>
            _expanded ? _expandedPill(context) : _collapsedPill(context),
      ),
    );
  }

  Color _dotColor() {
    if (!_ffi.ffiModel.pi.isSet.isTrue) return UuColors.offline;
    final delayMs = int.tryParse(_ffi.qualityMonitorModel.data.delay ?? '');
    if (delayMs == null || delayMs <= 80) return UuColors.success;
    if (delayMs <= 160) return UuColors.warning;
    return UuColors.danger;
  }

  String _qualityText() {
    final data = _ffi.qualityMonitorModel.data;
    final fps = data.fps?.split(' ').first;
    final delay = data.delay;
    return [
      if (fps != null && fps.isNotEmpty && fps != '0') '${fps}fps',
      if (delay != null && delay.isNotEmpty) '${delay}ms',
    ].join(' · ');
  }

  String _statusText() {
    return _ffi.ffiModel.pi.isSet.isTrue
        ? translate('Connected')
        : translate('Connecting...');
  }

  BoxDecoration _decoration(double radius) {
    return BoxDecoration(
      color: UuColors.surface.withOpacity(0.97),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: UuColors.border),
      boxShadow: const [
        BoxShadow(
          color: Color(0x2410181E),
          blurRadius: 18,
          offset: Offset(0, 6),
        ),
      ],
    );
  }

  Widget _dot() {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: _dotColor(), shape: BoxShape.circle),
    );
  }

  Widget _collapsedPill(BuildContext context) {
    return Tooltip(
      message: translate('Show Toolbar'),
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _expanded = true),
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: _decoration(14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _dot(),
                const SizedBox(width: 5),
                Icon(Icons.unfold_more,
                    size: 13, color: UuColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _expandedPill(BuildContext context) {
    final quality = _qualityText();
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: _decoration(16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _dot(),
          const SizedBox(width: 7),
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                  text: _statusText(),
                  style: TextStyle(
                    color: UuColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (quality.isNotEmpty)
                  TextSpan(
                    text: ' · $quality',
                    style: TextStyle(color: UuColors.textSecondary),
                  ),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
          Container(
            width: 1,
            height: 16,
            margin: const EdgeInsets.only(left: 9, right: 5),
            color: UuColors.divider,
          ),
          _iconButton(
            key: _menuKey,
            icon: Icons.tune,
            tooltip: translate('Settings'),
            onTap: _openMenu,
          ),
          _iconButton(
            icon: Icons.keyboard_arrow_up,
            tooltip: translate('Hide Toolbar'),
            onTap: () => setState(() => _expanded = false),
          ),
        ],
      ),
    );
  }

  Widget _iconButton({
    Key? key,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          hoverColor: UuColors.hoverTint,
          child: SizedBox(
            key: key,
            width: 28,
            height: 28,
            child: Icon(icon, size: 17, color: UuColors.textSecondary),
          ),
        ),
      ),
    );
  }
}
