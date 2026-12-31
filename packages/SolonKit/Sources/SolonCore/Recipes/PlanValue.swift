import Foundation

/// A value passed into or out of a capability.
public enum PlanValue: Sendable, Equatable {
    case text(String)
    case url(URL)
    case file(URL)
    case app(String)
    case choice(String)

    /// The value as text. Every value has one, so any output can fill a text input.
    public var text: String {
        switch self {
        case .text(let text), .app(let text), .choice(let text): text
        case .url(let url): url.absoluteString
        case .file(let url): url.path(percentEncoded: false)
        }
    }

    /// The web address or file, for values that have one.
    public var url: URL? {
        switch self {
        case .url(let url), .file(let url): url
        case .text, .app, .choice: nil
        }
    }
}

/// The kind of value an input takes or a capability returns.
public enum ValueType: Sendable, Equatable {
    case text
    /// A web address or a link into an app, such as `linear://`. Files have their own type.
    case url
    /// An absolute path. The file does not have to exist yet.
    case file
    /// The name of an app, such as `Linear`.
    case app
    case choice([String])

    /// Whether every value of `other` can be used here.
    ///
    /// Anything can become text, but text is never guessed to be a URL, file or app. That
    /// keeps mistakes visible before a plan runs, and stops stray content from being opened.
    public func accepts(_ other: ValueType) -> Bool {
        switch (self, other) {
        case (.text, _), (.url, .url), (.file, .file), (.app, .app): true
        case (.choice(let options), .choice(let others)): Set(others).isSubset(of: options)
        default: false
        }
    }

    /// Reads what a user or model wrote. Returns `nil` if it is not a value of this type.
    public func value(from string: String) -> PlanValue? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .text:
            return .text(string)
        case .url:
            return Self.url(from: trimmed).map(PlanValue.url)
        case .file:
            // Not trimmed: a file name may end with a space, and "a" is not "a ".
            let path = (string as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
            // Resolves "..", so that a preview shows the file that is really used.
            return .file(URL(filePath: path).standardizedFileURL)
        case .app:
            guard !trimmed.isEmpty, !trimmed.contains(where: \.isNewline) else { return nil }
            return .app(trimmed)
        case .choice(let options):
            return options.contains(string) ? .choice(string) : nil
        }
    }

    /// Turns a value from the context or an earlier step into this type, or returns `nil`.
    func converting(_ value: PlanValue) -> PlanValue? {
        switch (self, value) {
        case (.text, _): .text(value.text)
        case (.file, .file): value
        case (.url, .url), (.app, .app), (.choice, .choice): self.value(from: value.text)
        default: nil
        }
    }

    private static func url(from string: String) -> URL? {
        guard !string.contains(where: \.isWhitespace), let url = URL(string: string),
            let scheme = url.scheme?.lowercased(), scheme != "file"
        else { return nil }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host(), !host.isEmpty else { return nil }
        }
        // "localhost:3000" and "example.com:80" lack a scheme, but parse as if the host were one.
        if scheme == "localhost" || scheme.contains(".") {
            let rest = string.dropFirst(scheme.count + 1)
            guard rest.first?.isNumber != true else { return nil }
        }
        return url
    }

    /// Completes "must be …" in messages for the user.
    var userDescription: String {
        switch self {
        case .text: "text"
        case .url: "a full web address, such as https://example.com"
        case .file: "a file with its full path"
        case .app: "the name of an app"
        case .choice(let options):
            "one of: \(options.prefix(10).map(shortened).joined(separator: ", "))"
                + (options.count > 10 ? ", …" : "")
        }
    }
}

/// Describes one input of a capability or a recipe.
public struct InputDefinition: Sendable, Equatable {
    public var name: String
    public var type: ValueType
    public var isRequired: Bool
    /// Tells the user and the planner what to fill in.
    public var description: String

    public init(
        _ name: String, _ type: ValueType, isRequired: Bool = true, description: String = ""
    ) {
        self.name = name
        self.type = type
        self.isRequired = isRequired
        self.description = description
    }
}

/// Shortens text from a recipe or a model for use in a message. It may be very long or
/// contain line breaks.
func shortened(_ text: String) -> String {
    let line = String(text.prefix(61).map { $0.isNewline ? " " : $0 })
    return line.count > 60 ? line.prefix(60) + "…" : line
}

package func quoted(_ text: String) -> String { "“\(shortened(text))”" }
