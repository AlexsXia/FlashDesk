import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

Future<void> setWindowsCmWindowBounds(
  Size size, {
  bool keepPosition = false,
  double margin = 0,
}) async {
  window_size.PlatformWindow? window;
  try {
    window = await window_size.getWindowInfo();
  } catch (e) {
    debugPrint('Failed to get the CM window screen: $e');
  }
  final screen = window?.screen;
  if (window == null || screen == null) {
    await windowManager.setSizeAlignment(size, Alignment.topRight);
    return;
  }

  // Keep monitor coordinates and window dimensions in physical pixels.
  final scaledSize = size * window.scaleFactor;
  final work = screen.visibleFrame;
  final edge = margin * window.scaleFactor;
  double left;
  double top;
  if (keepPosition) {
    // A dragged capsule keeps the edge the user left it at; resizing grows or
    // shrinks towards the opposite side instead of jumping back to the corner.
    left = window.frame.right - scaledSize.width;
    top = window.frame.top;
    if (left < work.left) left = work.left;
    if (left + scaledSize.width > work.right) {
      left = work.right - scaledSize.width;
    }
    if (top < work.top) top = work.top;
    if (top + scaledSize.height > work.bottom) {
      top = work.bottom - scaledSize.height;
    }
  } else {
    left = work.right - scaledSize.width - edge;
    top = work.top + edge;
  }
  await windowManager.setBounds(
    Rect.fromLTWH(left, top, scaledSize.width, scaledSize.height),
    ignoreDevicePixelRatio: true,
  );
}
