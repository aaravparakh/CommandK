import AppKit
import SwiftUI

/// Owns the floating palette panel, monitors Escape / outside clicks, and toggles visibility.
final class CommandPaletteController {
    static let shared = CommandPaletteController()

    private var panel: CommandPalettePanel?
    private var query = ""
    private var localKeyMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?

    /// Phase 2: captured once per `show()`, logged to console, and kept
    /// around so Phase 3 can hand it to the LLM without re-capturing (the
    /// frontmost app will have changed by then, since our panel is now key).
    private(set) var lastCapturedContext: CapturedContext?

    private init() {}

    func toggle() {
        guard AccessibilityPermission.isTrusted else {
            PermissionsWindowController.shared.show()
            return
        }

        guard GeminiAPIKeyStore.isConfigured else {
            SettingsWindowController.shared.show()
            return
        }

        if let panel, panel.isVisible {
            dismiss()
        } else {
            show()
        }
    }

    func show() {
        // Capture BEFORE creating/activating our own panel — once we call
        // NSApp.activate(), Command-K itself becomes frontmost and we'd
        // capture our own UI instead of the app the user was just in.
        let context = ContextCapture.capture()
        lastCapturedContext = context
        print(context.logDescription())

        // Fixed height that comfortably fits a response; the response box
        // only renders (and only takes visible/background space) once
        // there's actually content, since the panel background is clear.
        let panelSize = NSSize(width: 640, height: 420)
        let origin = centeredOrigin(for: panelSize)
        let contentRect = NSRect(origin: origin, size: panelSize)

        let panel = CommandPalettePanel(contentRect: contentRect)
        self.panel = panel

        let hostingView = NSHostingView(
            rootView: CommandPaletteView(
                query: Binding(
                    get: { [weak self] in self?.query ?? "" },
                    set: { [weak self] in self?.query = $0 }
                ),
                context: context
            )
        )
        hostingView.frame = NSRect(origin: .zero, size: panelSize)
        panel.contentView = hostingView

        installDismissMonitors(for: panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        removeDismissMonitors()
        query = ""
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: - Private

    private func centeredOrigin(for size: NSSize) -> NSPoint {
        guard let screen = NSScreen.main else {
            return NSPoint(x: 200, y: 200)
        }
        let frame = screen.visibleFrame
        return NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - size.height / 2 + 80
        )
    }

    private func installDismissMonitors(for panel: NSPanel) {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.dismiss()
                return nil
            }
            return event
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            if let panel = self?.panel, !panel.frame.contains(NSEvent.mouseLocation) {
                self?.dismiss()
                return nil
            }
            return event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, let panel = self.panel else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) {
                self.dismiss()
            }
        }
    }

    private func removeDismissMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
    }
}
