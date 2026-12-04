import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/model.dart';

import '../design/xia_tokens.dart';

/// Compact FPS / latency indicator fed by the session quality events.
class XiaQualityPill extends StatelessWidget {
  const XiaQualityPill({
    super.key,
    required this.ffi,
    this.height = 22,
    this.margin = const EdgeInsets.only(right: 8),
    this.light = false,
  });

  final FFI ffi;
  final double height;
  final EdgeInsetsGeometry margin;
  final bool light;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ffi.qualityMonitorModel,
      builder: (context, _) {
        final data = ffi.qualityMonitorModel.data;
        final fps = data.fps?.split(' ').first;
        final delay = data.delay;
        final parts = <String>[
          if (fps != null && fps.isNotEmpty && fps != '0') '${fps}fps',
          if (delay != null && delay.isNotEmpty) '${delay}ms',
        ];
        if (parts.isEmpty) {
          return const SizedBox.shrink();
        }
        final delayMs = int.tryParse(delay ?? '');
        final color = delayMs == null
            ? (light ? XiaColors.textSecondary : XiaColors.sessionTextSecondary)
            : delayMs <= 80
                ? XiaColors.success
                : delayMs <= 160
                    ? XiaColors.warning
                    : XiaColors.danger;
        return Padding(
          padding: margin,
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: light ? XiaColors.hover : XiaColors.sessionHover,
              borderRadius: BorderRadius.circular(height / 2),
              border: light ? Border.all(color: XiaColors.border) : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                Text(
                  parts.join(' · '),
                  style: TextStyle(
                    color: light
                        ? XiaColors.textSecondary
                        : XiaColors.sessionTextSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
