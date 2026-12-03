import 'package:flutter/material.dart';

/// Shared design tokens for the Xia-style UI.
///
/// Accent and session colors are fixed; surface and text colors resolve from
/// the active Material theme. Call [apply] at the start of a page build so the
/// palette follows the app's light/dark setting and the page rebuilds when the
/// theme changes.
class XiaColors {
  XiaColors._();

  static bool _dark = false;

  static bool get isDark => _dark;

  static void apply(BuildContext context) {
    _dark = Theme.of(context).brightness == Brightness.dark;
  }

  static const primary = Color(0xFF2F6BFF);
  static const primaryDeep = Color(0xFF2457D6);
  static const success = Color(0xFF12B76A);
  static const warning = Color(0xFFF59E0B);
  static const danger = Color(0xFFEF4444);

  /// Readable amber for warning icons and accents on [warningSoft].
  static const warningInk = Color(0xFFD97706);

  static Color get primarySoft =>
      _dark ? const Color(0xFF1D2E52) : const Color(0xFFEAF0FF);

  /// Brand-blue wash for interactive hover states; one hue everywhere so a
  /// hovered row never reads as a different grey from its neighbours.
  static Color get hoverTint => primarySoft;

  static Color get textPrimary =>
      _dark ? const Color(0xFFF2F5FA) : const Color(0xFF18212B);
  static Color get textSecondary =>
      _dark ? const Color(0xFFA6AEBB) : const Color(0xFF68737F);
  static Color get textTertiary =>
      _dark ? const Color(0xFF737C8C) : const Color(0xFF8A94A0);

  static Color get background =>
      _dark ? const Color(0xFF101216) : const Color(0xFFF4F7FB);
  static Color get surface => _dark ? const Color(0xFF1A1D23) : Colors.white;

  /// Page and card pair of the settings surface: unlike the regular chrome
  /// (white cards on grey), the custom settings dialog follows the reference
  /// design with near-white cards on a white page.
  static Color get settingsPage => _dark ? background : Colors.white;
  static Color get settingsCard =>
      _dark ? surface : const Color(0xFFFAFAFA);
  static Color get settingsButton =>
      _dark ? hoverStrong : const Color(0xFFEBEBED);
  static Color get surfaceAlt =>
      _dark ? const Color(0xFF15181D) : const Color(0xFFF8FAFD);
  static Color get divider =>
      _dark ? const Color(0xFF292D35) : const Color(0xFFEDF1F6);
  static Color get border =>
      _dark ? const Color(0xFF343943) : const Color(0xFFE6EBF2);
  static Color get hover =>
      _dark ? const Color(0xFF23272F) : const Color(0xFFF7F9FC);
  static Color get hoverStrong =>
      _dark ? const Color(0xFF2B303A) : const Color(0xFFEEF3F9);
  static Color get offline =>
      _dark ? const Color(0xFF596273) : const Color(0xFFC3CAD4);
  static Color get warningSoft =>
      _dark ? const Color(0xFF2E2413) : const Color(0xFFFFF7E6);
  static Color get warningBorder =>
      _dark ? const Color(0xFF4A3A18) : const Color(0xFFFFE0A3);

  // Dark session chrome.
  static const sessionBar = Color(0xFF141416);
  static const sessionSheet = Color(0xFF2C2C2E);
  static const sessionCard = Color(0xFF3A3A3C);
  static const sessionTile = Color(0xFF48484A);
  static const sessionInner = Color(0xFF232325);
  static const sessionLine = Color(0xFF2C2C2E);
  static const sessionDivider = Color(0xFF48484A);
  static const sessionText = Color(0xFFF2F2F7);
  static const sessionTextSecondary = Color(0xFFB4B4BA);
  static const sessionMuted = Color(0xFF9A9AA2);
  static const sessionPrimary = Color(0xFF2F6BFF);
  static const sessionHover = Color(0xFF232327);
  static const sessionHoverTint = Color(0xFF223052);
  static const sessionMenu = Color(0xFF1C1C1E);
  static const dangerOnDark = Color(0xFFFF5A5F);
  static const toastBackground = Color(0xF21F1F24);
}

class XiaTextSize {
  XiaTextSize._();

  static const display = 28.0;
  static const title = 22.0;
  static const headline = 18.0;
  static const body = 16.0;
  static const label = 14.0;
  static const caption = 12.0;
}

class XiaSpace {
  XiaSpace._();

  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

class XiaRadius {
  XiaRadius._();

  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 14.0;
  static const hero = 18.0;
  static const xl = 20.0;
  static const pill = 999.0;
}
