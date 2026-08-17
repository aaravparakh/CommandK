import SwiftUI
import AppKit
import Carbon.HIToolbox

struct ShortcutRecorderView: View {
    @State private var preference: HotKeyPreference = HotKeyPreference.load()
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Global Hotkey")
                    .font(.callout)
                Text("Opens Command-K from anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(isRecording ? "Press a key combo…" : preference.displayString) {
                startRecording()
            }
            .disabled(isRecording)
            .font(.system(.body, design: .monospaced))

            if preference != .default {
                Button("Reset") {
                    preference = .default
                    applyAndSave()
                }
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let carbonModifiers = Self.carbonModifiers(from: event.modifierFlags)
            // Require at least one modifier — otherwise we'd capture plain
            // letter keys and break normal typing everywhere else.
            guard carbonModifiers != 0 else { return event }

            preference = HotKeyPreference(keyCode: UInt32(event.keyCode), carbonModifiers: carbonModifiers)
            applyAndSave()
            stopRecording()
            return nil // swallow so it doesn't also type into whatever's focused
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        isRecording = false
    }

    private func applyAndSave() {
        preference.save()
        HotKeyManager.shared.register() // re-reads the saved preference
    }

    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }
}
