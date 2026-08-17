import AppKit
import SwiftUI

/// Same pattern as SettingsWindowController/PermissionsWindowController —
/// a real titled window, not the borderless palette panel, since this is
/// meant to stay open and be browsed rather than dismissed instantly.
final class RecentActionsWindowController: NSWindowController {
    static let shared = RecentActionsWindowController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Recent Actions"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)

        window.contentView = NSHostingView(rootView: RecentActionsView())
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
