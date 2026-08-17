import SwiftUI

/// Instruction screen shown when Command-K doesn't have Accessibility access
/// yet. Presented in its own real window (not the floating palette) so it's
/// discoverable even before the user has successfully triggered anything.
struct PermissionsView: View {
    var onOpenSettings: () -> Void
    var onRecheck: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 40))
                .foregroundStyle(.orange)

            Text("Accessibility Access Needed")
                .font(.title2.bold())

            Text("""
            Command-K reads the focused app, window, and selected text so it \
            can understand what you're working on. Grant Accessibility access \
            below, then come back and click Check Again.
            """)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 360)

            Text("System Settings → Privacy & Security → Accessibility")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary))

            HStack(spacing: 12) {
                Button("Open System Settings") {
                    onOpenSettings()
                }
                .keyboardShortcut(.defaultAction)

                Button("I've Granted It — Check Again") {
                    onRecheck()
                }
            }
        }
        .padding(32)
        .frame(width: 460, height: 340)
    }
}
