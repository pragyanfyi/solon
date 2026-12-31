import Foundation

/// A way to reach a model. The raw values are saved, so do not change them.
public enum AIConnection: String, Sendable, CaseIterable, Identifiable {
    case appleIntelligence = "apple-intelligence"
    case chatGPT = "chatgpt"
    case claudeCode = "claude-code"
    case codex
    case openAIKey = "openai-key"
    case claudeKey = "claude-key"

    public var id: String { rawValue }
}

/// Which connection and model the user chose.
///
/// Solon never changes this because something is installed or fails: only the user does.
public final class AIPreferences: Sendable {
    // Documented as thread-safe, but not marked Sendable.
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Apple Intelligence until the user chooses, because it is private and free.
    public var connection: AIConnection {
        get {
            defaults.string(forKey: "ai.connection").flatMap(AIConnection.init)
                ?? .appleIntelligence
        }
        set { defaults.set(newValue.rawValue, forKey: "ai.connection") }
    }

    /// The model picked for a connection, or nil to let the service decide.
    public func model(for connection: AIConnection) -> String? {
        defaults.string(forKey: "ai.model.\(connection.rawValue)")
    }

    public func setModel(_ model: String?, for connection: AIConnection) {
        defaults.set(model, forKey: "ai.model.\(connection.rawValue)")
    }

    /// Whether the user chose to use a tool that Solon found on this Mac.
    public func isEnabled(_ tool: AIConnection) -> Bool {
        defaults.bool(forKey: "ai.enabled.\(tool.rawValue)")
    }

    public func setEnabled(_ isEnabled: Bool, for tool: AIConnection) {
        defaults.set(isEnabled, forKey: "ai.enabled.\(tool.rawValue)")
    }

    /// The user was told that requests use their ChatGPT plan.
    public var hasSeenPlanNotice: Bool {
        get { defaults.bool(forKey: "ai.chatgpt.planNotice") }
        set { defaults.set(newValue, forKey: "ai.chatgpt.planNotice") }
    }
}

/// Sends each request to the connection the user chose. It never falls back to another one,
/// because that could send text to a service the user did not expect.
public struct ChosenProvider: ModelProvider {
    private let preferences: AIPreferences
    private let providers: [AIConnection: any ModelProvider]

    public init(preferences: AIPreferences, providers: [AIConnection: any ModelProvider]) {
        self.preferences = preferences
        self.providers = providers
    }

    private var current: (any ModelProvider)? { providers[preferences.connection] }

    public var id: String { "chosen" }
    public var displayName: String { current?.displayName ?? "AI" }
    public var availability: ModelAvailability {
        current?.availability ?? .unavailable(reason: "Choose a model in Settings → AI.")
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        guard let current else {
            return AsyncThrowingStream {
                $0.finish(
                    throwing: ModelError.unavailable(reason: "Choose a model in Settings → AI."))
            }
        }
        return current.stream(request)
    }
}

extension ChosenProvider: StructuredModelProvider {
    /// Services that cannot enforce a shape get the plain request, so its prompt has to describe
    /// the reply as well.
    public func stream(
        _ request: ModelRequest, shape: ReplyShape
    ) -> AsyncThrowingStream<String, any Error> {
        (current as? any StructuredModelProvider)?.stream(request, shape: shape) ?? stream(request)
    }
}
