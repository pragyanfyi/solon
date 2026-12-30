import FoundationModels

/// Apple's on-device model, through the Foundation Models framework.
///
/// Free, private and offline. Best for short tasks: routing, rewrites, summaries,
/// extraction. Its context window is small, so long inputs belong to a cloud provider.
public struct AppleIntelligenceProvider: StructuredModelProvider {
    public init() {}

    public var id: String { "apple-intelligence" }
    public var displayName: String { "Apple Intelligence" }

    public var availability: ModelAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.deviceNotEligible):
            return .unavailable(reason: "This Mac does not support Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable(
                reason: "Turn on Apple Intelligence in System Settings to use on-device AI.")
        case .unavailable(.modelNotReady):
            return .unavailable(
                reason: "The on-device model is still downloading. Try again in a few minutes.")
        case .unavailable:
            return .unavailable(reason: "Apple Intelligence is not available right now.")
        }
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        reply { continuation in
            for try await snapshot in Self.session(for: request).streamResponse(to: request.prompt)
            {
                continuation.yield(snapshot.content)
            }
        }
    }

    public func stream(
        _ request: ModelRequest, shape: ReplyShape
    ) -> AsyncThrowingStream<String, any Error> {
        reply { continuation in
            var names = 0
            let schema = try GenerationSchema(
                root: Self.schema(for: shape, names: &names), dependencies: [])
            // The most likely answer every time: a plan should not depend on chance.
            let stream = Self.session(for: request).streamResponse(
                to: request.prompt, schema: schema,
                options: GenerationOptions(samplingMode: .greedy))
            for try await snapshot in stream { continuation.yield(snapshot.content.jsonString) }
        }
    }

    private static func session(for request: ModelRequest) -> LanguageModelSession {
        if let instructions = request.instructions {
            LanguageModelSession(instructions: instructions)
        } else {
            LanguageModelSession()
        }
    }

    private func reply(
        _ work:
            @escaping @Sendable (AsyncThrowingStream<String, any Error>.Continuation)
            async throws -> Void
    ) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await work(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.userFacing(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// `names` counts the parts, because the framework wants a different name for each.
    private static func schema(
        for shape: ReplyShape, names: inout Int
    ) -> DynamicGenerationSchema {
        names += 1
        let name = "Part\(names)"
        switch shape {
        case .text:
            return DynamicGenerationSchema(type: String.self)
        case .choice(let options):
            return DynamicGenerationSchema(name: name, anyOf: options)
        case .list(let element):
            return DynamicGenerationSchema(arrayOf: schema(for: element, names: &names))
        case .either(let shapes):
            var parts: [DynamicGenerationSchema] = []
            for shape in shapes { parts.append(schema(for: shape, names: &names)) }
            return DynamicGenerationSchema(name: name, anyOf: parts)
        case .object(let fields):
            var properties: [DynamicGenerationSchema.Property] = []
            for field in fields {
                properties.append(
                    DynamicGenerationSchema.Property(
                        name: field.name, schema: schema(for: field.shape, names: &names),
                        isOptional: !field.isRequired))
            }
            return DynamicGenerationSchema(name: name, properties: properties)
        }
    }

    /// The framework's own messages mention transcripts and context sizes. macOS 27 throws
    /// `LanguageModelError`; macOS 26 throws `GenerationError`.
    private static func userFacing(_ error: any Error) -> any Error {
        if #available(macOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return ModelError.inputTooLong
            case .guardrailViolation, .refusal: return ModelError.declined
            case .unsupportedLanguageOrLocale: return ModelError.unsupportedLanguage
            case .rateLimited: return ModelError.busy
            default: return error
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return ModelError.inputTooLong
            case .guardrailViolation, .refusal: return ModelError.declined
            case .unsupportedLanguageOrLocale: return ModelError.unsupportedLanguage
            case .rateLimited, .concurrentRequests: return ModelError.busy
            default: return error
            }
        }
        return error
    }
}
