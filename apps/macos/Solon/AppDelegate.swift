import AppKit
import Carbon.HIToolbox
import SolonActions
import SolonContext
import SolonCore
import SolonProviders
import SolonUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = PanelModel()
    private(set) lazy var panel = PanelController(model: model)
    private let selection = SelectionEditor()
    private var toggleHotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        selection.yieldFocus = { [weak self] in self?.panel.yieldFocus() }
        var registry = ActionRegistry(ApplicationCatalog().applications())
        registry.register(UppercaseSelectionAction(selection: selection))
        model.registry = registry
        model.fallback = RewriteSelectionAction(
            selection: selection, provider: AppleIntelligenceProvider())
        model.onResult = { [weak self] result in self?.handle(result) }
        model.onFailure = { [weak self] message in self?.showFailure(message) }
        model.onOutdated = { [weak self] in self?.panel.reveal() }

        // ⌥Space by default. Configurable hotkeys arrive with Make mode.
        toggleHotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) {
            [weak self] in self?.togglePanel()
        }
        if toggleHotKey == nil {
            NSLog("Solon: could not register ⌥Space; another app may already use it.")
        }

        // Build the panel now so the first show is as fast as later ones.
        panel.prewarm()
    }

    func togglePanel() {
        // The panel would take the keyboard while Solon presses ⌘C or ⌘V in the app behind it.
        guard !selection.isBusy else { return }
        panel.toggle()
    }

    private func handle(_ result: ActionResult) {
        switch result {
        case .dismiss:
            panel.hide()
        case .replaceSelection(let text):
            replaceSelection(with: text, in: model.context)
        case .proposedReplacement:
            // Reading the selection may have hidden the panel.
            panel.reveal()
        case .message, .text:
            break
        }
    }

    private func replaceSelection(with text: String, in context: ContextSnapshot) {
        Task {
            do {
                try await selection.replaceSelection(with: text, in: context)
                panel.hide()
            } catch {
                showFailure(error.localizedDescription)
            }
        }
    }

    private func showFailure(_ message: String) {
        // Solon may have hidden the panel. Bring it back as it was, with what the user typed.
        panel.reveal()
        model.report(message)
    }
}
