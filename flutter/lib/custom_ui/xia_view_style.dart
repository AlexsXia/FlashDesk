import 'package:flutter_hbb/consts.dart';

/// The custom UI starts every session fitted to the window. The platform
/// default on desktop is `original`, which shows a Retina screen at half size
/// with wide black borders; a larger manual resolution then overflows the
/// window. A style picked from the custom menu applies to the current session.
String xiaInitialViewStyle(String sessionStyle) {
  if (sessionStyle.isEmpty || sessionStyle == kRemoteViewStyleOriginal) {
    return kRemoteViewStyleAdaptive;
  }
  return sessionStyle;
}
