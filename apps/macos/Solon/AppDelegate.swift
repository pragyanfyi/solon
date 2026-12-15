import AppKit
import Carbon.HIToolbox
import SolonActions
import SolonCore
import SolonUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = PanelModel()
    private(set) lazy var panel = PanelController(model: model)
    private var toggleHotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.registry = ActionRegistry(ApplicationCatalog().applications())
        model.onResult = { [weak self] result in self?.handle(result) }

        // ⌥Space by default. Configurable hotkeys arrive with Make mode.
        toggleHotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) {
            [weak self] in self?.panel.toggle()
        }
        if toggleHotKey == nil {
            NSLog("Solon: could not register ⌥Space; another app may already use it.")
        }

        // Build the panel now so the first show is as fast as later ones.
        panel.prewarm()
    }

    private func handle(_ result: ActionResult) {
        switch result {
        case .dismiss, .replaceSelection:
            // Replacing the selection lands with issue #3.
            panel.hide()
        case .message, .text:
            break
        }
    }
}
