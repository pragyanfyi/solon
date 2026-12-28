import AppKit
import SolonCore

/// Reads one kind of context, such as the frontmost app or the selected text.
///
/// Providers run on the main actor, just before the panel appears. A provider that
/// cannot read its value leaves the snapshot unchanged; it must never block for long.
@MainActor
public protocol ContextProvider {
    func capture(into snapshot: inout ContextSnapshot)
}

/// Runs every provider and returns one snapshot.
@MainActor
public struct ContextCapture {
    public var providers: [any ContextProvider]

    public init(providers: [any ContextProvider] = ContextCapture.defaultProviders) {
        self.providers = providers
    }

    public func snapshot() -> ContextSnapshot {
        var snapshot = ContextSnapshot()
        for provider in providers {
            provider.capture(into: &snapshot)
        }
        return snapshot
    }

    /// The providers Solon uses today, in order: the selection provider needs the
    /// frontmost app. Finder and browser providers come next.
    public static var defaultProviders: [any ContextProvider] {
        [FrontmostAppProvider(), SelectedTextProvider()]
    }
}

/// The app the user was in. Captured before the panel shows, so it is never Solon itself.
@MainActor
public struct FrontmostAppProvider: ContextProvider {
    public init() {}

    public func capture(into snapshot: inout ContextSnapshot) {
        guard let app = NSWorkspace.shared.frontmostApplication,
            app.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return }

        snapshot.frontmostApp = ContextSnapshot.App(
            bundleIdentifier: app.bundleIdentifier,
            name: app.localizedName,
            processIdentifier: app.processIdentifier
        )
    }
}
