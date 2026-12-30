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

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        case .inputTooLong: "The text is too long for the on-device model. Select less text."
        case .declined: "The model declined this request. Try wording it differently."
        case .unsupportedLanguage: "The on-device model does not support this language."
        case .busy: "The model is busy. Try again in a moment."
        case .emptyReply: "The model returned nothing. Try again."
        }
    }
}
