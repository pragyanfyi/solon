import Foundation

/// Why a model could not answer, worded for the user.
public enum ModelError: LocalizedError, Equatable {
    /// `reason` comes from `ModelAvailability.unavailable`.
    case unavailable(reason: String)
    case inputTooLong
    case declined
    case unsupportedLanguage
    case busy
    case emptyReply
    /// The connection is missing or no longer valid. `service` is a name such as "ChatGPT".
    case signInNeeded(service: String)
    /// The user's plan or credit is used up. Solon never switches to another service by itself.
    case usageLimit(service: String)
    /// The account cannot use the model that was asked for.
    case modelUnavailable
    case offline
    /// The answer stopped before the model finished it.
    case interrupted
    /// Anything else. `reason` is a full sentence, without raw server output.
    case failed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason), .failed(let reason): reason
        case .inputTooLong: "The text is too long for this model. Select less text."
        case .declined: "The model declined this request. Try wording it differently."
        case .unsupportedLanguage: "The model does not support this language."
        case .busy: "The model is busy. Try again in a moment."
        case .emptyReply: "The model returned nothing. Try again."
        case .signInNeeded(let service): "Connect \(service) again in Settings → AI."
        case .usageLimit(let service):
            "You reached a usage limit for \(service). Check your usage, or choose another model in Settings → AI."
        case .modelUnavailable:
            "Your account cannot use this model. Choose another in Settings → AI."
        case .offline: "Solon could not connect. Check your internet connection."
        case .interrupted: "The answer was cut off. Try again."
        }
    }

    /// Where the user can fix it, outside Solon.
    public var link: (title: String, url: URL)? {
        switch self {
        case .usageLimit("ChatGPT"): ("Manage Usage", ChatGPTAccount.usageURL)
        case .usageLimit("OpenAI API"):
            ("Billing", URL(known: "https://platform.openai.com/settings/organization/billing"))
        case .usageLimit("Claude API"):
            ("Billing", URL(known: "https://platform.claude.com/settings/billing"))
        default: nil
        }
    }
}
