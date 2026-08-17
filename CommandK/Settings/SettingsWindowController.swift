import AppKit
import SwiftUI

/// Owns the plain settings window used to enter/remove the Gemini API key.
/// Same pattern as `PermissionsWindowController` — a real titled window,
/// not the borderless palette panel.
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Command-K Settings"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)

        let view = APIKeySettingsView(onSaved: { [weak self] in
            self?.window?.close()
        })
        window.contentView = NSHostingView(rootView: view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
