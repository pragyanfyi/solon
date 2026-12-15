import Foundation

/// Finds installed applications in the standard folders.
///
/// A plain folder scan: fast, predictable and offline. A Spotlight-based index that
/// also finds apps elsewhere can replace it later without changing callers.
public struct ApplicationCatalog: Sendable {
    public var searchDirectories: [URL]

    public init(searchDirectories: [URL] = ApplicationCatalog.defaultDirectories) {
        self.searchDirectories = searchDirectories
    }

    public static var defaultDirectories: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(filePath: "/Applications"),
            URL(filePath: "/Applications/Utilities"),
            URL(filePath: "/System/Applications"),
            URL(filePath: "/System/Applications/Utilities"),
            URL(filePath: "/System/Library/CoreServices/Finder.app").deletingLastPathComponent(),
            home.appending(path: "Applications"),
        ]
    }

    /// Every `.app` directly inside the search directories, one per name, sorted by name.
    public func applications() -> [OpenApplicationAction] {
        let fileManager = FileManager.default
        var seen = Set<String>()
        var result: [OpenApplicationAction] = []

        for directory in searchDirectories {
            guard
                let contents = try? fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )
            else { continue }

            for url in contents where url.pathExtension == "app" {
                let name = url.deletingPathExtension().lastPathComponent
                // /System/Library/CoreServices holds many helpers; only Finder belongs in results.
                if directory.path.hasSuffix("CoreServices") && name != "Finder" { continue }
                guard seen.insert(name).inserted else { continue }
                result.append(OpenApplicationAction(url: url, name: name))
            }
        }

        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
