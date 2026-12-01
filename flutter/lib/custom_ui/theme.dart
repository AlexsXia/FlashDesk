import 'package:flutter/material.dart';

import 'design/xia_tokens.dart';

/// Shared colors and dimensions for the custom Xia-style UI.
class XiaTheme {
  XiaTheme._();

  static const Color accent = XiaColors.primary;
  static Color get accentSoft => XiaColors.primarySoft;
  static Color get background => XiaColors.background;
  static Color get surface => XiaColors.surface;
  static Color get textPrimary => XiaColors.textPrimary;
  static Color get textSecondary => XiaColors.textSecondary;
  static Color get divider => XiaColors.divider;
  static const Color online = XiaColors.success;
  static Color get offline => XiaColors.offline;

  static const double cardRadius = XiaRadius.lg;
  static const double pagePadding = XiaSpace.xl;

  static const List<BoxShadow> cardShadow = [
    BoxShadow(
      color: Color(0x0F18212B),
      blurRadius: 20,
      offset: Offset(0, 6),
    ),
  ];
}
