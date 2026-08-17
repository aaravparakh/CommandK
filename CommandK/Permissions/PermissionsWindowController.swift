import AppKit
import SwiftUI

/// Owns a plain, real NSWindow (titled, closable — not the borderless
/// palette panel) that walks the user through granting Accessibility access.
final class PermissionsWindowController: NSWindowController {
    static let shared = PermissionsWindowController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Command-K Setup"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)

        let view = PermissionsView(
            onOpenSettings: {
                AccessibilityPermission.openSystemSettings()
            },
            onRecheck: { [weak self] in
                self?.recheckAndCloseIfTrusted()
            }
        )
        window.contentView = NSHostingView(rootView: view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func recheckAndCloseIfTrusted() {
        if AccessibilityPermission.isTrusted {
            window?.close()
        } else {
            // Not trusted yet. If the user hasn't seen the system dialog
            // (e.g. it was dismissed before they read the instructions),
            // firing it again doesn't hurt; otherwise this is a no-op and
            // they simply need to flip the toggle in System Settings.
            AccessibilityPermission.requestWithSystemPrompt()
        }
    }
}
