import SwiftUI

@main
struct SolonApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Solon", systemImage: "command") {
            Button("Show Solon") { appDelegate.panel.toggle() }
                .keyboardShortcut(" ", modifiers: .option)
            Divider()
            Button("Quit Solon") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
