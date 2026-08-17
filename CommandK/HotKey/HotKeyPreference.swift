import Foundation
import Carbon.HIToolbox

/// Persisted global hotkey preference. Defaults to ⌘K to match the
/// original hardcoded behavior — existing users see no change unless they
/// explicitly remap it in Settings.
struct HotKeyPreference: Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let `default` = HotKeyPreference(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(cmdKey))

    private enum DefaultsKey {
        static let keyCode = "CommandK.hotkey.keyCode"
        static let modifiers = "CommandK.hotkey.modifiers"
    }

    static func load() -> HotKeyPreference {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: DefaultsKey.keyCode) != nil else {
            return .default
        }
        return HotKeyPreference(
            keyCode: UInt32(defaults.integer(forKey: DefaultsKey.keyCode)),
            carbonModifiers: UInt32(defaults.integer(forKey: DefaultsKey.modifiers))
        )
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(Int(keyCode), forKey: DefaultsKey.keyCode)
        defaults.set(Int(carbonModifiers), forKey: DefaultsKey.modifiers)
    }

    /// Human-readable label like "⌘K" or "⌃⌥Space".
    var displayString: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        result += Self.characterForKeyCode(keyCode) ?? "Key \(keyCode)"
        return result
    }

    /// Converts a virtual keycode to its current-keyboard-layout character
    /// via Carbon's UCKeyTranslate — the standard approach, since a
    /// hardcoded keycode table would be wrong on non-US layouts.
    static func characterForKeyCode(_ keyCode: UInt32) -> String? {
        guard let sourceUnmanaged = TISCopyCurrentKeyboardLayoutInputSource() else { return nil }
        let source = sourceUnmanaged.takeRetainedValue()
        guard let layoutDataPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutDataPointer).takeUnretainedValue() as Data

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0

        let status = layoutData.withUnsafeBytes { rawBufferPointer -> OSStatus in
            guard let keyboardLayoutPtr = rawBufferPointer.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(
                keyboardLayoutPtr,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                UInt32(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
        }

        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}
