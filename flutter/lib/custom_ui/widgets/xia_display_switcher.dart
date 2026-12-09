import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:get/get.dart';

import '../design/xia_tokens.dart';

/// Compact remote-display picker: one segment per display, click to switch.
/// Renders nothing unless the peer reports more than one display.
class XiaDisplaySwitcher extends StatelessWidget {
  const XiaDisplaySwitcher({
    super.key,
    required this.id,
    required this.ffi,
    this.compact = false,
  });

  final String id;
  final FFI ffi;
  final bool compact;

  PeerInfo get _pi => ffi.ffiModel.pi;

  int get _current {
    try {
      return CurrentDisplayState.find(id).value;
    } catch (_) {
      return _pi.currentDisplay;
    }
  }

  void _switchTo(int index) {
    if (_current == index) return;
    openMonitorInTheSameTab(index, ffi, _pi);
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final displays = _pi.displays;
      if (displays.length < 2) return const SizedBox.shrink();
      final current = _current;
      final height = compact ? 22.0 : 24.0;
      return Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: XiaColors.hover,
          borderRadius: BorderRadius.circular(height / 2),
          border: Border.all(color: XiaColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Icon(
                Icons.monitor_outlined,
                size: 13,
                color: XiaColors.textSecondary,
              ),
            ),
            for (var i = 0; i < displays.length; i++)
              _segment(displays[i], i, current == i, height),
          ],
        ),
      );
    });
  }

  Widget _segment(Display display, int index, bool active, double height) {
    final resolution =
        display.width <= 0 ? '' : ' · ${display.width}×${display.height}';
    final radius = (height - 4) / 2;
    return Tooltip(
      message: '${translate('Display')} ${index + 1}$resolution',
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _switchTo(index),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 7),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? XiaColors.primarySoft : Colors.transparent,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Text(
              '${index + 1}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? XiaColors.primary : XiaColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
