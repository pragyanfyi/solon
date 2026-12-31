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
    private let preferences = AIPreferences()
    private let files = FilePreferences()
    private let chatGPT = ChatGPTAccount()
    private lazy var providers: [AIConnection: any ModelProvider] = [
        .appleIntelligence: AppleIntelligenceProvider(),
        .chatGPT: ChatGPTProvider(account: chatGPT) { [preferences] in
            preferences.model(for: .chatGPT)
        },
        .claudeCode: ClaudeCodeProvider { [preferences] in preferences.model(for: .claudeCode) },
        .openAIKey: OpenAIKeyProvider { [preferences] in preferences.model(for: .openAIKey) },
        .claudeKey: ClaudeAPIProvider { [preferences] in preferences.model(for: .claudeKey) },
    ]
    private lazy var settings = makeSettings()
    private var toggleHotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        selection.yieldFocus = { [weak self] in self?.panel.yieldFocus() }
        var registry = ActionRegistry(ApplicationCatalog().applications())
        registry.register(UppercaseSelectionAction(selection: selection))
        model.registry = registry
        let provider = ChosenProvider(preferences: preferences, providers: providers)
        model.fallbacks = [
            .init(
                RewriteSelectionAction(selection: selection, provider: provider),
                needsSelection: true),
            .init(AskAction(provider: provider, selection: selection), needsSelection: true),
            .init(AskAction(provider: provider)),
        ]
        model.source = FileSource(preferences: files)
        model.onCopy = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        model.onResult = { [weak self] result in self?.handle(result) }
        model.onFailure = { [weak self] _ in
            // The model already shows the message. Solon may have hidden the panel.
            self?.panel.reveal()
        }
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
        panel.openSettings = { [weak self] in self?.showSettings() }

        // Reading the Keychain can wait for the user, so not on the main actor.
        Task.detached { [chatGPT, providers] in
            do { try await chatGPT.load() } catch {
                NSLog("Solon: could not read the ChatGPT sign-in from the Keychain.")
            }
            // A failure shows when the key is used, with advice.
            for case let provider as any APIKeyProvider in providers.values {
                try? await provider.key.load()
            }
        }
    }

    func showSettings() {
        panel.hide()
        settings.show()
    }

    private func makeSettings() -> SettingsWindowController {
        let ai = AISettingsModel(
            preferences: preferences, account: chatGPT, providers: providers)
        ai.openURL = { NSWorkspace.shared.open($0) }
        ai.returnToSettings = { [weak self] in self?.settings.show() }
        return SettingsWindowController(ai: ai)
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
        case .proposedReplacement, .answer, .message, .text:
            // The model shows it. Reading the selection may have hidden the panel.
            panel.reveal()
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
