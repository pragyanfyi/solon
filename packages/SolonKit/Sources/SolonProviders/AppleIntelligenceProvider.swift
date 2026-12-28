import FoundationModels

/// Apple's on-device model, through the Foundation Models framework.
///
/// Free, private and offline. Best for short tasks: routing, rewrites, summaries,
/// extraction. Its context window is small, so long inputs belong to a cloud provider.
public struct AppleIntelligenceProvider: ModelProvider {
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
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session: LanguageModelSession =
                        if let instructions = request.instructions {
                            LanguageModelSession(instructions: instructions)
                        } else {
                            LanguageModelSession()
                        }
                    for try await snapshot in session.streamResponse(to: request.prompt) {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.userFacing(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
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
