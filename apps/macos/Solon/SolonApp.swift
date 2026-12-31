import SwiftUI

@main
struct SolonApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Solon", image: "MenuBarIcon") {
            Button("Show Solon") { appDelegate.togglePanel() }
                .keyboardShortcut(" ", modifiers: .option)
            Button("Settings…") { appDelegate.showSettings() }
                .keyboardShortcut(",")
            Divider()
            Button("Quit Solon") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .commands {
            // ⌘, in Solon's own windows. The app menu is not visible, but its shortcuts work.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { appDelegate.showSettings() }
                    .keyboardShortcut(",")
            }
        }
    }
}
