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
