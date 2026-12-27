import Foundation

/// What the user was looking at when they opened the panel.
///
/// Captured once, before the panel appears, by the providers in `SolonContext`.
/// Every field is optional: a provider that cannot read something leaves it empty.
public struct ContextSnapshot: Sendable, Equatable {
    public struct App: Sendable, Equatable {
        public var bundleIdentifier: String?
        public var name: String?
        public var processIdentifier: Int32

        public init(bundleIdentifier: String?, name: String?, processIdentifier: Int32) {
            self.bundleIdentifier = bundleIdentifier
            self.name = name
            self.processIdentifier = processIdentifier
        }
    }

    /// What is known about the selected text.
    public enum Selection: Sendable, Equatable {
        /// The app does not report its selection. There may still be one.
        case unknown
        /// Nothing is selected.
        case none
        case text(String)
    }

    public var frontmostApp: App?
    public var selection: Selection
    public var finderSelection: [URL]
    public var browserURL: URL?
    public var capturedAt: Date

    public init(
        frontmostApp: App? = nil,
        selection: Selection = .unknown,
        finderSelection: [URL] = [],
        browserURL: URL? = nil,
        capturedAt: Date = .now
    ) {
        self.frontmostApp = frontmostApp
        self.selection = selection
        self.finderSelection = finderSelection
        self.browserURL = browserURL
        self.capturedAt = capturedAt
    }

    public var selectedText: String? {
        if case .text(let text) = selection { text } else { nil }
    }

    public static var empty: ContextSnapshot { ContextSnapshot() }
}
