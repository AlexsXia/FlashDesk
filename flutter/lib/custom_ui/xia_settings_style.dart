/// Enables the Xia row style in the shared desktop setting widgets while the
/// custom client's settings dialog is on screen. The classic settings page
/// keeps its own layout because the flag is only set while the dialog builds.
class XiaSettingsStyle {
  XiaSettingsStyle._();

  static bool active = false;
}
