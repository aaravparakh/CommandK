import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        HotKeyManager.shared.onHotKeyPressed = {
            CommandPaletteController.shared.toggle()
        }
        HotKeyManager.shared.register()

        if !AccessibilityPermission.isTrusted {
            // Fires the system's one-time "would like to control this
            // computer" dialog, then shows our own instructions in case
            // the user misses it or already dismissed it previously.
            AccessibilityPermission.requestWithSystemPrompt()
            PermissionsWindowController.shared.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyManager.shared.unregister()
    }
}
