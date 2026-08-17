import SwiftUI

struct APIKeySettingsView: View {
    @State private var keyInput: String = ""
    @State private var statusMessage: String?
    @State private var isKeyConfigured: Bool = GeminiAPIKeyStore.isConfigured

    var onSaved: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Gemini API Key")
                .font(.title2.bold())

            Text("""
            Command-K uses your own Google Gemini API key to answer questions \
            about what's on your screen. The key is stored in your Mac's Keychain \
            — never in source code, never synced, never sent anywhere except \
            directly to Google's API.
            """)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if isKeyConfigured {
                Label("A key is already saved.", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            }

            SecureField("Paste your Gemini API key", text: $keyInput)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

            if let statusMessage {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if isKeyConfigured {
                    Button("Remove Saved Key", role: .destructive) {
                        removeKey()
                    }
                }

                Spacer()

                Button("Save") {
                    saveKey()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Divider()

            ShortcutRecorderView()
        }
        .padding(28)
        .frame(width: 440)
    }

    private func saveKey() {
        do {
            try GeminiAPIKeyStore.save(keyInput)
            keyInput = ""
            isKeyConfigured = true
            statusMessage = "Saved to Keychain."
            onSaved?()
        } catch {
            statusMessage = "Couldn't save key: \(error.localizedDescription)"
        }
    }

    private func removeKey() {
        do {
            try GeminiAPIKeyStore.clear()
            isKeyConfigured = false
            statusMessage = "Key removed."
        } catch {
            statusMessage = "Couldn't remove key: \(error.localizedDescription)"
        }
    }
}
