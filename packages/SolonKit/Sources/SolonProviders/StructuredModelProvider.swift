/// A provider that can force the reply to be JSON of a given shape.
///
/// Optional: `ModelProvider` stays free of it, and callers must read the reply as strictly as
/// any other. The shape rules out malformed JSON, not a wrong answer.
public protocol StructuredModelProvider: ModelProvider {
    /// Like `stream(_:)`, but the full text is JSON that matches `shape`.
    func stream(
        _ request: ModelRequest, shape: ReplyShape
    ) -> AsyncThrowingStream<String, any Error>
}

/// What a JSON reply may look like.
public indirect enum ReplyShape: Sendable, Equatable {
    case text
    /// Exactly one of these texts.
    case choice([String])
    case list(of: ReplyShape)
    case object([Field])
    case either([ReplyShape])

    public struct Field: Sendable, Equatable {
        public var name: String
        public var shape: ReplyShape
        public var isRequired: Bool

        public init(_ name: String, _ shape: ReplyShape, isRequired: Bool = true) {
            self.name = name
            self.shape = shape
            self.isRequired = isRequired
        }
    }
}
