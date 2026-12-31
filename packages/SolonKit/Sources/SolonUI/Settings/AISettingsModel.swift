import Foundation
import Observation
import SolonProviders

/// State for Settings → AI: what is connected, which model answers, and tests.
@MainActor
@Observable
public final class AISettingsModel {
    /// The result of the Test button.
    public enum TestResult: Equatable {
        case running
        case passed(seconds: Double)
        case failed(String)
    }

    public private(set) var chatGPT: ChatGPTAccount.Status
    public private(set) var isSigningIn = false
    /// Solon knows an account, so the user may want another one.
    public var canUseAnotherAccount: Bool { account.hasRegistration }
    /// About the ChatGPT connection, such as why signing in failed.
    public private(set) var chatGPTMessage: String?
    /// Shown once, after the first sign-in, as OpenAI's guidelines ask.
    public var showsPlanNotice = false
    public private(set) var tests: [AIConnection: TestResult] = [:]
    public private(set) var models: [AIConnection: [ModelOption]] = [:]
    /// Tools found on this Mac, such as Claude Code. Missing while Solon is still asking.
    public private(set) var tools: [AIConnection: InstalledToolStatus] = [:]
    private var enabledTools: Set<AIConnection> = []
    private var keyStatus: [AIConnection: APIKey.Status] = [:]
    private var availability: [AIConnection: ModelAvailability] = [:]

    public var connection: AIConnection {
        didSet {
            preferences.connection = connection
            chosenModel = preferences.model(for: connection)
            loadModels()
        }
    }
    /// nil is Automatic.
    public var chosenModel: String? {
        didSet { preferences.setModel(chosenModel, for: connection) }
    }

    /// Opens the sign-in page. Set by the app.
    @ObservationIgnored public var openURL: @MainActor (URL) -> Void = { _ in }
    /// Brings Settings back in front of the browser. Set by the app.
    @ObservationIgnored public var returnToSettings: @MainActor () -> Void = {}

    @ObservationIgnored private let preferences: AIPreferences
    @ObservationIgnored private let account: ChatGPTAccount
    @ObservationIgnored private let providers: [AIConnection: any ModelProvider]
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var testTasks: [AIConnection: Task<Void, Never>] = [:]

    public init(
        preferences: AIPreferences, account: ChatGPTAccount,
        providers: [AIConnection: any ModelProvider]
    ) {
        self.preferences = preferences
        self.account = account
        self.providers = providers
        chatGPT = account.status
        connection = preferences.connection
        chosenModel = preferences.model(for: preferences.connection)
    }

    /// Updates everything that can change outside Settings. Call when it opens.
    public func refresh() {
        update()
        checkTools()
        let keys = keyProviders.values.map(\.key).filter { $0.status == .notLoaded }
        guard account.status == .notLoaded || !keys.isEmpty else { return loadModels() }
        Task {
            do { try await account.load() } catch { chatGPTMessage = error.localizedDescription }
            for key in keys { try? await key.load() }
            update()
            loadModels()
        }
    }

    private func update() {
        chatGPT = account.status
        availability = providers.mapValues(\.availability)
        keyStatus = keyProviders.mapValues(\.key.status)
        enabledTools = Set(providers.keys.filter(preferences.isEnabled))
    }

    // MARK: Tools on this Mac

    private func tool(_ connection: AIConnection) -> (any InstalledToolProvider)? {
        providers[connection] as? any InstalledToolProvider
    }

    public func isInstalled(_ connection: AIConnection) -> Bool {
        tool(connection) != nil && availability[connection]?.isAvailable == true
    }

    /// The user chose this tool. Finding it on the Mac is not enough.
    public func isEnabled(_ connection: AIConnection) -> Bool {
        tool(connection) == nil || enabledTools.contains(connection)
    }

    public func use(_ tool: AIConnection) {
        preferences.setEnabled(true, for: tool)
        update()
        connection = tool
    }

    public func stopUsing(_ tool: AIConnection) {
        preferences.setEnabled(false, for: tool)
        clearTest(of: tool)
        // Back to the private default, not to another account.
        if connection == tool { connection = .appleIntelligence }
        update()
    }

    private func checkTools() {
        for connection in providers.keys {
            guard let tool = tool(connection), tool.availability.isAvailable else { continue }
            Task {
                // Without an answer, the row still offers Test, which explains the problem.
                tools[connection] = try? await tool.status()
            }
        }
    }

    // MARK: Connections

    public func name(of connection: AIConnection) -> String {
        providers[connection]?.displayName ?? connection.rawValue
    }

    /// Why a connection cannot be used now, or nil if it can.
    public func problem(with connection: AIConnection) -> String? {
        if case .unavailable(let reason) = availability[connection] { reason } else { nil }
    }

    /// What the default picker offers. The current choice stays in the list while it is not
    /// connected, so that the picker never shows something else than what Solon does.
    public var choices: [AIConnection] {
        AIConnection.allCases.filter {
            $0 == connection || (availability[$0]?.isAvailable == true && isEnabled($0))
        }
    }

    public func test(_ connection: AIConnection) {
        guard let provider = providers[connection], tests[connection] != .running else { return }
        tests[connection] = .running
        testTasks[connection] = Task {
            let start = ContinuousClock.now
            do {
                var answer = ""
                for try await text in provider.stream(
                    ModelRequest(prompt: "Reply with the single word OK."))
                {
                    answer = text
                }
                guard answer.contains(where: { !$0.isWhitespace }) else {
                    throw ModelError.emptyReply
                }
                try Task.checkCancellation()
                let time = (ContinuousClock.now - start) / .seconds(1)
                tests[connection] = .passed(seconds: time)
            } catch {
                guard !Task.isCancelled else { return }
                tests[connection] = .failed(error.localizedDescription)
            }
            refresh()
        }
    }

    /// Forgets a result, and a test that still runs, because the connection changed.
    private func clearTest(of connection: AIConnection) {
        testTasks.removeValue(forKey: connection)?.cancel()
        tests[connection] = nil
    }

    private func loadModels() {
        let connection = connection
        guard let provider = providers[connection], provider.availability.isAvailable,
            let listing = provider as? any ModelListing
        else { return }
        Task {
            // Without a list, Automatic still works.
            if let list = try? await listing.models() { models[connection] = list }
        }
    }

    // MARK: API keys

    private var keyProviders: [AIConnection: any APIKeyProvider] {
        providers.compactMapValues { $0 as? any APIKeyProvider }
    }

    public func keyStatus(of connection: AIConnection) -> APIKey.Status {
        keyStatus[connection] ?? .missing
    }

    /// Checks the key with the service, then saves it. Returns why that failed, if it did.
    public func addKey(_ text: String, for connection: AIConnection) async -> String? {
        guard let provider = keyProviders[connection] else { return nil }
        do {
            try await provider.connect(text)
        } catch {
            return error.localizedDescription
        }
        clearTest(of: connection)
        update()
        // Cancelled too late to stop the key from being saved, but not to stop using it.
        guard !Task.isCancelled else { return nil }
        // The user just connected it, so new requests use it.
        self.connection = connection
        return nil
    }

    public func removeKey(for connection: AIConnection) {
        guard let provider = keyProviders[connection] else { return }
        Task {
            do {
                try await provider.key.remove()
                clearTest(of: connection)
                models[connection] = nil
            } catch {
                tests[connection] = .failed(error.localizedDescription)
            }
            update()
        }
    }

    // MARK: ChatGPT

    public func signIn(useAnotherAccount: Bool = false) {
        guard signInTask == nil else { return }
        isSigningIn = true
        chatGPTMessage = nil
        signInTask = Task {
            do {
                try await account.signIn(useAnotherAccount: useAnotherAccount) {
                    await self.openURL($0)
                }
                finishSignIn()
            } catch is CancellationError {
                // The user pressed Cancel.
            } catch {
                chatGPTMessage = error.localizedDescription
                returnToSettings()
            }
            isSigningIn = false
            signInTask = nil
            clearTest(of: .chatGPT)
            refresh()
        }
    }

    public func cancelSignIn() {
        signInTask?.cancel()
    }

    private func finishSignIn() {
        guard case .ready = account.status else { return returnToSettings() }
        // The user just asked for it, so new requests use it.
        connection = .chatGPT
        if !preferences.hasSeenPlanNotice {
            preferences.hasSeenPlanNotice = true
            showsPlanNotice = true
        }
        returnToSettings()
    }

    public func signOut() {
        chatGPTMessage = nil
        chatGPT = .signedOut
        Task {
            do {
                if try await !account.signOut() {
                    chatGPTMessage =
                        "Signed out on this Mac, but OpenAI did not confirm it. You can also disconnect Solon in ChatGPT settings."
                }
                models[.chatGPT] = nil
                clearTest(of: .chatGPT)
            } catch {
                chatGPTMessage = error.localizedDescription
            }
            refresh()
        }
    }
}
