import 'package:flutter_hbb/consts.dart';

/// Local option remembering the view style chosen from the custom UI menu.
const xiaViewStyleOption = 'xia-view-style';

/// The custom UI fits the remote screen to the window by default. The platform
/// default on desktop is `original`, which would show a Retina screen at half
/// size with wide black borders, so it is treated as "not chosen". A style
/// picked from the custom menu is stored in [xiaViewStyleOption] and wins.
String xiaResolveViewStyle(String preferred, String sessionStyle) {
  if (preferred.isNotEmpty) return preferred;
  if (sessionStyle.isEmpty || sessionStyle == kRemoteViewStyleOriginal) {
    return kRemoteViewStyleAdaptive;
  }
  return sessionStyle;
}
