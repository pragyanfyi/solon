import Foundation
import SolonCore

/// Which folders to look for files in.
public final class FilePreferences: Sendable {
    // Documented as thread-safe, but not marked Sendable.
    private nonisolated(unsafe) let defaults: UserDefaults
    private static let key = "files.folders"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Off until the user turns it on, because macOS then asks for access to folders such as
    /// Desktop. That question makes no sense to someone who is typing the name of an app.
    public var isEnabled: Bool {
        get { defaults.bool(forKey: "files.enabled") }
        set { defaults.set(newValue, forKey: "files.enabled") }
    }

    /// The home folder until the user chooses.
    public var folders: [URL] {
        get {
            defaults.stringArray(forKey: Self.key)?
                .map { URL(filePath: $0, directoryHint: .isDirectory) } ?? [FileSearch.homeFolder]
        }
        set { defaults.set(newValue.map(\.path), forKey: Self.key) }
    }
}

/// Offers files whose name matches the query.
public struct FileSource: ActionSource {
    private let search: FileSearch
    private let preferences: FilePreferences
    private let limit: Int

    public init(preferences: FilePreferences, limit: Int = 8) {
        self.init(preferences: preferences, limit: limit, search: FileSearch())
    }

    init(preferences: FilePreferences, limit: Int = 8, search: FileSearch) {
        self.preferences = preferences
        self.limit = limit
        self.search = search
    }

    public func actions(for query: String) -> AsyncStream<[any Action]> {
        AsyncStream { continuation in
            guard preferences.isEnabled else { return continuation.finish() }
            let task = Task {
                var earlier: [FileSearchResult] = []
                for folders in Self.stages(preferences.folders, home: FileSearch.homeFolder) {
                    // Searching stops with an error when the query changes, or without one
                    // file if Spotlight is off. Neither is worth interrupting the user.
                    guard
                        let files = try? await search.search(query, in: folders, limit: limit)
                    else { break }
                    // A search of the whole home folder can miss a file that was already shown,
                    // and the user may be about to open it.
                    let missed = earlier.filter { old in !files.contains { $0.url == old.url } }
                    earlier = files + missed
                    continuation.yield(earlier.map { OpenFileAction(url: $0.url, name: $0.name) })
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The home folder can take a second, while the folders people keep documents in take a few
    /// milliseconds, so those go first.
    static func stages(_ folders: [URL], home: URL) -> [[URL]] {
        guard !folders.isEmpty else { return [] }
        guard folders.contains(where: { $0.path == home.path }) else { return [folders] }
        let quick = ["Desktop", "Documents", "Downloads"].map {
            home.appending(path: $0, directoryHint: .isDirectory)
        }
        return [quick, folders]
    }
}
