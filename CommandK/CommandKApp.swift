import SwiftUI

@main
struct CommandKApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Command-K", systemImage: "command") {
            Button("Show Palette (\(HotKeyPreference.load().displayString))") {
                CommandPaletteController.shared.toggle()
            }
            Divider()
            Button("Recent Actions…") {
                RecentActionsWindowController.shared.show()
            }
            Button("Settings…") {
                SettingsWindowController.shared.show()
            }
            Divider()
            Button("Quit Command-K") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .menuBarExtraStyle(.menu)
    }
}
