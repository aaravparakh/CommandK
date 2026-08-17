import AppKit
import ApplicationServices

/// Thin wrapper around the Accessibility trust APIs.
///
/// Command-K needs Accessibility access to read the focused UI element and
/// selected text of whatever app is frontmost (Phase 2), and later to drive
/// AppleScript-based actions (Phase 6). Without it, `capture()` in
/// `ContextCapture` silently falls back to pasteboard-only context.
enum AccessibilityPermission {

    /// True if this app is currently trusted for Accessibility access.
    /// Cheap to call — safe to check on every hotkey press.
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Triggers macOS's own "Command-K would like to control this computer"
    /// system prompt. macOS only shows this dialog once per install; if the
    /// user previously dismissed it, this call does nothing visible and you
    /// must direct them to System Settings instead (see `openSystemSettings`).
    @discardableResult
    static func requestWithSystemPrompt() -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options: NSDictionary = [promptKey: true]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Opens System Settings directly to the Accessibility pane.
    static func openSystemSettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}
