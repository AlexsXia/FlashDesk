import 'dart:io';

/// LaunchAgent that reopens the running app bundle at login. Only the plist
/// file is managed: loginwindow loads everything in ~/Library/LaunchAgents,
/// so no launchctl bootstrap is needed.
const _autostartLabel = 'com.xiashisong.flashdesk.autostart';

File _plistFile() {
  final home = Platform.environment['HOME'] ?? '';
  return File('$home/Library/LaunchAgents/$_autostartLabel.plist');
}

/// The .app bundle containing the current executable.
String xiaAppBundlePath() {
  final exe = Platform.resolvedExecutable;
  final idx = exe.indexOf('.app/');
  return idx < 0 ? exe : exe.substring(0, idx + 4);
}

bool xiaAutostartEnabled() => _plistFile().existsSync();

/// Enables or disables launching at login. When enabled the current bundle
/// path is written, so a moved or rebuilt app keeps starting from where the
/// user toggled it.
Future<void> xiaSetAutostart(bool enabled) async {
  final file = _plistFile();
  if (!enabled) {
    if (file.existsSync()) {
      await file.delete();
    }
    return;
  }
  await file.parent.create(recursive: true);
  await file.writeAsString(_plistContent(xiaAppBundlePath()));
}

String _plistContent(String appBundle) => '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>Label</key>
\t<string>$_autostartLabel</string>
\t<key>ProgramArguments</key>
\t<array>
\t\t<string>/usr/bin/open</string>
\t\t<string>-a</string>
\t\t<string>${_xmlEscape(appBundle)}</string>
\t</array>
\t<key>RunAtLoad</key>
\t<true/>
</dict>
</plist>
''';

String _xmlEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
