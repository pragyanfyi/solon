import Foundation
import SolonCore

extension ApplicationCatalog {
    /// Finds an installed app by the name a user or model wrote, ignoring case.
    ///
    /// The full name wins over the start of a name. Throws an `ApplicationLookupError` rather
    /// than guess between several apps.
    public func application(named name: String) throws -> OpenApplicationAction {
        try Self.application(named: name, in: applications())
    }

    static func application(
        named name: String, in apps: [OpenApplicationAction]
    ) throws -> OpenApplicationAction {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ApplicationLookupError.notFound(name: name) }

        // Two apps may differ only in case, and then the exact spelling decides.
        if let same = apps.first(where: { $0.title == name }) { return same }
        let exact = apps.filter {
            $0.title.compare(name, options: .caseInsensitive) == .orderedSame
        }
        let matches =
            exact.isEmpty
            ? apps.filter {
                $0.title.range(of: name, options: [.caseInsensitive, .anchored]) != nil
            }
            : exact
        guard let match = matches.first else { throw ApplicationLookupError.notFound(name: name) }
        guard matches.count == 1 else {
            throw ApplicationLookupError.ambiguous(name: name, matches: matches.map(\.title))
        }
        return match
    }
}

extension ContextSnapshot {
    /// The frontmost app, if `name` is the name it shows.
    ///
    /// A plan can pass that name on. It can differ from the file name the catalog knows, as
    /// "Code" does for Visual Studio Code, and the app may be outside the catalog's folders.
    func frontmostApp(named name: String) -> App? {
        guard let app = frontmostApp,
            app.name?.compare(name, options: .caseInsensitive) == .orderedSame
        else { return nil }
        return app
    }
}

public enum ApplicationLookupError: LocalizedError, Equatable {
    case notFound(name: String)
    case ambiguous(name: String, matches: [String])

    public var errorDescription: String? {
        switch self {
        case .notFound(let name): "No installed app is called \(quoted(name))."
        case .ambiguous(let name, let matches):
            "\(quoted(name)) could be \(matches.prefix(5).joined(separator: ", "))"
                + (matches.count > 5 ? " or another app" : "") + ". Use the full name."
        }
    }
}
