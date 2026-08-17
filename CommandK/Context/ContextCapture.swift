import AppKit
import ApplicationServices

/// A snapshot of "what the user was looking at" the moment the palette opened.
struct CapturedContext {
    let appName: String?
    let bundleIdentifier: String?
    let focusedRole: String?
    let focusedValue: String?
    let selectedText: String?
    let source: Source

    enum Source: String {
        case axSelection = "AX selection"
        case pasteboard = "Pasteboard fallback"
        case none = "No context found"
    }
}

/// Captures context via the Accessibility API, falling back to the pasteboard
/// when there's no AX-reported selection (e.g. the frontmost app doesn't
/// expose one, or Accessibility access hasn't been granted).
enum ContextCapture {

    /// Chromium-based browsers lazily build their internal accessibility
    /// tree — unlike Safari or native apps, they don't expose focused
    /// elements/selected text to other apps until they detect an actual
    /// assistive-technology client requesting "enhanced" UI. Without this,
    /// reads against Chrome/Arc/etc. silently come back empty even though
    /// the exact same code works fine in Safari or Notes.
    private static let knownChromiumBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.google.Chrome.canary",
        "company.thebrowser.Browser",   // Arc
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera"
    ]

    /// PIDs we've already force-enabled this launch, so we don't re-set the
    /// attribute on every single capture — just once per process is enough.
    private static var enhancedUIEnabledPIDs = Set<pid_t>()

    static func capture() -> CapturedContext {
        let frontmostApp = NSWorkspace.shared.frontmostApplication
        let appName = frontmostApp?.localizedName
        let bundleID = frontmostApp?.bundleIdentifier

        guard AccessibilityPermission.isTrusted, let pid = frontmostApp?.processIdentifier else {
            return fallback(appName: appName, bundleID: bundleID, role: nil, value: nil)
        }

        let appElement = AXUIElementCreateApplication(pid)
        let isChromiumBrowser = bundleID.map(knownChromiumBundleIDs.contains) ?? false

        if isChromiumBrowser {
            forceEnableAccessibilityIfNeeded(appElement: appElement, pid: pid)
        }

        // First attempt.
        var reading = readFocusedSelection(from: appElement)

        // Chromium browsers: if this is the very first time we've enabled
        // enhanced UI for this process, the accessibility tree may still be
        // initializing — retry a few times with tiny delays before falling
        // back. This blocks the main thread briefly (worst case ~150ms),
        // which is imperceptible and simpler than making capture() async.
        if isChromiumBrowser, reading.selectedText == nil || reading.selectedText?.isEmpty == true {
            for _ in 0..<3 {
                usleep(50_000) // 50ms
                reading = readFocusedSelection(from: appElement)
                if let text = reading.selectedText, !text.isEmpty {
                    break
                }
            }
        }

        if let selectedText = reading.selectedText, !selectedText.isEmpty {
            return CapturedContext(
                appName: appName,
                bundleIdentifier: bundleID,
                focusedRole: reading.role,
                focusedValue: reading.value,
                selectedText: selectedText,
                source: .axSelection
            )
        }

        return fallback(appName: appName, bundleID: bundleID, role: reading.role, value: reading.value)
    }

    // MARK: - Private

    /// Sets AXEnhancedUserInterface = true on the browser's top-level AX
    /// element. This is the standard trick assistive/automation tools use
    /// to force Chromium into fully building out its accessibility tree.
    private static func forceEnableAccessibilityIfNeeded(appElement: AXUIElement, pid: pid_t) {
        guard !enhancedUIEnabledPIDs.contains(pid) else { return }
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        enhancedUIEnabledPIDs.insert(pid)
    }

    private static func readFocusedSelection(
        from appElement: AXUIElement
    ) -> (role: String?, value: String?, selectedText: String?) {
        var focusedRef: CFTypeRef?
        let focusedResult = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )

        guard focusedResult == .success, let focusedRef else {
            return (nil, nil, nil)
        }

        // Safe: on .success, kAXFocusedUIElementAttribute always yields an AXUIElement.
        let focusedElement = focusedRef as! AXUIElement

        let role = stringAttribute(focusedElement, kAXRoleAttribute)
        let value = stringAttribute(focusedElement, kAXValueAttribute)
        let selectedText = stringAttribute(focusedElement, kAXSelectedTextAttribute)
        return (role, value, selectedText)
    }

    private static func fallback(
        appName: String?,
        bundleID: String?,
        role: String?,
        value: String?
    ) -> CapturedContext {
        let pasteboardText = NSPasteboard.general.string(forType: .string)
        let hasPasteboardText = (pasteboardText?.isEmpty == false)

        return CapturedContext(
            appName: appName,
            bundleIdentifier: bundleID,
            focusedRole: role,
            focusedValue: value,
            selectedText: pasteboardText,
            source: hasPasteboardText ? .pasteboard : .none
        )
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &ref)
        guard result == .success else { return nil }
        return ref as? String
    }
}

// MARK: - Console logging

extension CapturedContext {
    /// Human-readable dump for verifying capture accuracy.
    func logDescription() -> String {
        """
        ── Captured Context ──────────────────────────────
        App:      \(appName ?? "Unknown") (\(bundleIdentifier ?? "no bundle id"))
        Focused:  role=\(focusedRole ?? "nil"), value=\(Self.truncate(focusedValue))
        Selected: \(Self.truncate(selectedText))
        Source:   \(source.rawValue)
        ───────────────────────────────────────────────────
        """
    }

    private static func truncate(_ text: String?, limit: Int = 200) -> String {
        guard let text, !text.isEmpty else { return "(none)" }
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "…"
    }
}
