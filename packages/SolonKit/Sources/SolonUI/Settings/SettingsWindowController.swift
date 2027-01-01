import AppKit
import SolonActions
import SwiftUI

/// The Settings window, with one toolbar item per pane as in Apple's apps.
///
/// SwiftUI's `Settings` scene can only be opened from a SwiftUI view, but Solon also opens it
/// from the panel, which is an AppKit window.
@MainActor
public final class SettingsWindowController: NSWindowController {
    private let ai: AISettingsModel

    /// - Parameter recording: called with true while the user records a shortcut, when Solon's
    ///   own shortcuts must not run.
    public init(
        general: GeneralSettingsModel, ai: AISettingsModel, commands: CommandLibrary,
        make: MakeCommandAction, files: FilePreferences, recording: @escaping (Bool) -> Void
    ) {
        self.ai = ai
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.tabViewItems = [
            Self.pane("General", symbol: "gearshape", height: 270) {
                GeneralSettingsView(model: general, recording: recording)
            },
            Self.pane("AI", symbol: "sparkles", height: 580) { AISettingsView(model: ai) },
            Self.pane("Commands", symbol: "bolt", height: 420) {
                CommandsSettingsView(library: commands, make: make, recording: recording)
            },
            Self.pane("Files", symbol: "folder", height: 360) {
                FilesSettingsView(preferences: files)
            },
            Self.pane("Permissions", symbol: "hand.raised", height: 260) {
                PermissionsSettingsView()
            },
            Self.pane("About", symbol: "info.circle", height: 300) { AboutSettingsView() },
        ]

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        // Follows the user to the Space they opened it from.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    public func show() {
        guard let window else { return }
        if !window.isVisible { window.center() }
        ai.refresh()
        // Solon has no Dock icon, so nothing else would bring it to the front. Plain `activate()`
        // is only a request, and macOS refuses it when Settings is opened from the panel.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private static func pane(
        _ title: String, symbol: String, height: CGFloat, @ViewBuilder content: () -> some View
    ) -> NSTabViewItem {
        let controller = NSHostingController(
            rootView: content().frame(width: 540, height: height))
        controller.sizingOptions = [.preferredContentSize]
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }
}
