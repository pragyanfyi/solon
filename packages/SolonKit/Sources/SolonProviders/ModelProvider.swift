import SolonCore

/// A source of model output: Apple Intelligence on-device, a cloud API, or an agent CLI.
///
/// Solon tries providers in tiers (on-device first) and the user can pick one explicitly.
/// See `docs/adr/0004-model-provider-tiers.md`.
public protocol ModelProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var availability: ModelAvailability { get }

    /// Streams the response. Each element is the **full text so far**, not a delta,
    /// so the UI can simply show the latest value.
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error>
}

public enum ModelAvailability: Sendable, Equatable {
    case available
    /// Not usable right now. `reason` is shown to the user, so write it as advice.
    case unavailable(reason: String)

    public var isAvailable: Bool { self == .available }
}

public struct ModelRequest: Sendable, Equatable {
    /// How the model should behave, such as "Rewrite the user's text. Reply with the text only."
    public var instructions: String?
    public var prompt: String

    public init(instructions: String? = nil, prompt: String) {
        self.instructions = instructions
        self.prompt = prompt
    }
}

/// One model a provider offers.
public struct ModelOption: Sendable, Equatable, Identifiable {
    /// What the service calls it, such as "gpt-6.2-sol".
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// A provider that lets the user pick one of several models.
public protocol ModelListing: Sendable {
    /// The models the user can choose, best first.
    func models() async throws -> [ModelOption]
}

/// A provider that runs a command-line tool the user installed and signed in to themselves.
/// Solon uses it only after the user turned it on in Settings.
public protocol InstalledToolProvider: ModelProvider {
    /// Asks the tool whether it is signed in. Can take seconds.
    func status() async throws -> InstalledToolStatus
}

/// What Settings shows about an installed tool.
public enum InstalledToolStatus: Sendable, Equatable {
    case notInstalled
    case signedOut
    /// `authMethod` is the tool's own name for it, such as `claude.ai` or `api_key`.
    case ready(authMethod: String?)
}
