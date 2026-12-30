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
        guard account.status == .notLoaded else { return loadModels() }
        Task {
            do { try await account.load() } catch { chatGPTMessage = error.localizedDescription }
            update()
            loadModels()
        }
    }

    private func update() {
        chatGPT = account.status
        availability = providers.mapValues(\.availability)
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
            $0 == connection || availability[$0]?.isAvailable == true
        }
    }

    public func test(_ connection: AIConnection) {
        guard let provider = providers[connection], tests[connection] != .running else { return }
        tests[connection] = .running
        Task {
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
                let time = (ContinuousClock.now - start) / .seconds(1)
                tests[connection] = .passed(seconds: time)
            } catch {
                tests[connection] = .failed(error.localizedDescription)
            }
            refresh()
        }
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
            tests[.chatGPT] = nil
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
                tests[.chatGPT] = nil
            } catch {
                chatGPTMessage = error.localizedDescription
            }
            refresh()
        }
    }
}
