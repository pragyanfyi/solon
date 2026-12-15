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

    public var frontmostApp: App?
    public var selectedText: String?
    public var finderSelection: [URL]
    public var browserURL: URL?
    public var capturedAt: Date

    public init(
        frontmostApp: App? = nil,
        selectedText: String? = nil,
        finderSelection: [URL] = [],
        browserURL: URL? = nil,
        capturedAt: Date = .now
    ) {
        self.frontmostApp = frontmostApp
        self.selectedText = selectedText
        self.finderSelection = finderSelection
        self.browserURL = browserURL
        self.capturedAt = capturedAt
    }

    public static var empty: ContextSnapshot { ContextSnapshot() }
}
