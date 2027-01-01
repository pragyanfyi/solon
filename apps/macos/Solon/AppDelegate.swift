import AppKit
import SolonActions
import SolonContext
import SolonCore
import SolonProviders
import SolonUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = PanelModel()
    private(set) lazy var panel = PanelController(model: model, settings: general)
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
        .codex: CodexProvider { [preferences] in preferences.model(for: .codex) },
        .openAIKey: OpenAIKeyProvider { [preferences] in preferences.model(for: .openAIKey) },
        .claudeKey: ClaudeAPIProvider { [preferences] in preferences.model(for: .claudeKey) },
    ]
    private let windows = WindowMover()
    private lazy var capabilities = CapabilityRegistry.builtIn(windows: windows)
    private lazy var commands = CommandLibrary(
        folder: URL.applicationSupportDirectory.appending(path: "Solon/Recipes"),
        capabilities: capabilities, runner: PlanRunner(selection: selection))
    private lazy var provider = ChosenProvider(preferences: preferences, providers: providers)
    private lazy var make = MakeCommandAction(capabilities: capabilities, provider: provider) {
        [commands] in _ = try await commands.add($0)
    }
    private var builtIn: [any Action] = []
    private var commandHotKeys: [HotKey] = []
    private lazy var settings = makeSettings()
    private var toggleHotKey: HotKey?

    private let general = GeneralSettingsModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        selection.yieldFocus = { [weak self] in self?.panel.yieldFocus() }

        builtIn =
            ApplicationCatalog().applications() + MoveWindowAction.all(windows: windows)
            + [UppercaseSelectionAction(selection: selection), make]
        model.registry = ActionRegistry(builtIn)
        commands.onChange = { [weak self] in self?.useCommands() }
        loadCommands()
        model.fallbacks = [
            .init(make, isExactly: MakeCommandAction.isDescription),
            .init(
                RewriteSelectionAction(selection: selection, provider: provider),
                needsSelection: true),
            .init(
                AskAction(provider: provider, selection: selection), needsSelection: true,
                isQuestion: true),
            .init(AskAction(provider: provider), isQuestion: true),
        ]
        model.source = FileSource(preferences: files)
        let copy: @MainActor @Sendable (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        model.onCopy = copy
        model.instant = { CalculateAction($0, copy: copy) }
        model.onResult = { [weak self] result in self?.handle(result) }
        model.onFailure = { [weak self] _ in
            // The model already shows the message. Solon may have hidden the panel.
            self?.panel.reveal()
        }
        model.onConfirmationNeeded = { [weak self] in self?.panel.reveal() }
        model.onOutdated = { [weak self] in self?.panel.reveal() }

        general.register = { [weak self] in self?.registerPanelHotKey($0) ?? false }
        general.start()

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

    /// Keeps the last shortcut if macOS refuses the new one.
    private func registerPanelHotKey(_ hotkey: HotkeyCombination) -> Bool {
        guard let new = HotKey(hotkey, action: { [weak self] in self?.togglePanel() }) else {
            NSLog("Solon: could not register the shortcut; another app may already use it.")
            return false
        }
        toggleHotKey = new
        return true
    }

    /// While the user records a shortcut, so that pressing one of Solon's records it too.
    private func setShortcutsPaused(_ isPaused: Bool) {
        if isPaused {
            toggleHotKey = nil
            commandHotKeys = []
        } else {
            general.start()
            useCommands()
        }
    }

    private func loadCommands() {
        Task {
            do { try await commands.load() } catch {
                NSLog("Solon: could not read the folder with saved commands.")
            }
        }
    }

    /// Offers the user's commands in the panel, and registers their shortcuts.
    private func useCommands() {
        model.registry = ActionRegistry(commands.actions + builtIn)
        // Frees the old shortcuts first, or the same ones could not be registered again.
        commandHotKeys = []
        var refused: Set<StoredRecipe.ID> = []
        for command in commands.commands {
            guard let hotkey = command.hotkey, let action = commands.action(for: command.id)
            else { continue }
            if let key = HotKey(hotkey, action: { [weak self] in self?.run(action) }) {
                commandHotKeys.append(key)
            } else {
                refused.insert(command.id)
            }
        }
        commands.withoutHotkey = refused
    }

    private func run(_ action: any Action) {
        guard !selection.isBusy else { return }
        panel.run(action)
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
        return SettingsWindowController(
            general: general, ai: ai, commands: commands, make: make, files: files
        ) { [weak self] in self?.setShortcutsPaused($0) }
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
        case .proposedReplacement, .answer, .review, .message, .text:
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
