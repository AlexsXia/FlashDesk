import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
    var launched = false;

    // The custom client's --server process runs without a window or tray, so
    // opening the app has to start the GUI in a new process instead.
    private var isServerProcess: Bool {
        CommandLine.arguments.contains("--server")
    }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
      dummy_method_to_enforce_bundling()
    // https://github.com/leanflutter/window_manager/issues/214
    return false
  }

    // window_manager hides the main window instead of closing it, so the
    // window must be brought back when the user clicks the Dock icon.
    override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isServerProcess {
            // The --server process has no window to restore; opening the app is
            // handled by applicationShouldOpenUntitledFile without turning the
            // background process into a Dock app.
            return true
        }
        // Reopening the window from Launchpad/Finder restores the Dock icon
        // after the window had been closed to the menu bar.
        _ = sender.setActivationPolicy(.regular)
        if !flag {
            for window in sender.windows where window is MainFlutterWindow {
                window.deminiaturize(nil)
                window.makeKeyAndOrderFront(nil)
            }
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }

    override func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if (launched) {
            handle_applicationShouldOpenUntitledFile();
        }
        return true
    }
    
    override func applicationDidFinishLaunching(_ aNotification: Notification) {
        launched = true;
        if (!isServerProcess) {
            NSApplication.shared.activate(ignoringOtherApps: true);
        }
    }
}
