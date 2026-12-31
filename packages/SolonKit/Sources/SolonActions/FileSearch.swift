import Foundation

/// A file found by name.
public struct FileSearchResult: Sendable, Equatable {
    public let url: URL
    /// The file name, with its extension.
    public let name: String
    public let modified: Date?
    /// What Finder calls this type of file, such as "PDF document".
    public let kind: String?

    public init(url: URL, name: String, modified: Date?, kind: String?) {
        self.url = url
        self.name = name
        self.modified = modified
        self.kind = kind
    }
}

public enum FileSearchError: LocalizedError, Equatable {
    case unavailable

    public var errorDescription: String? { "Spotlight could not search for files." }
}

/// Finds files and folders by name with Spotlight.
///
/// Each word of the query must start a word in the file name, in any order. Spotlight
/// answers that from an index, while matching inside words makes it read every name.
public struct FileSearch: Sendable {
    /// Shorter queries match too much of the disk to be useful.
    static let minimumQueryLength = 2
    /// How many of the best names get their dates read, which is slow per file.
    static let shortlistSize = 50
    /// Places in the shortlist for the newest files, whose names may score a little lower.
    static let newestShare = 25

    private let index: any FileIndex
    private let home: URL

    public init() {
        self.init(index: SpotlightIndex(), home: Self.homeFolder)
    }

    init(index: any FileIndex, home: URL) {
        self.index = index
        self.home = home
    }

    public static var homeFolder: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// The best matches for `query` inside `folders`, best first.
    ///
    /// Cancelling the task stops the search and throws `CancellationError`, so results for
    /// an old query are never mistaken for an empty answer to the new one.
    @concurrent
    public func search(
        _ query: String, in folders: [URL] = [homeFolder], limit: Int = 20
    ) async throws -> [FileSearchResult] {
        // Spotlight searches everywhere when it is given no folders.
        guard limit > 0, !folders.isEmpty, let predicate = Self.predicate(for: query)
        else { return [] }

        let paths = try await index.paths(matching: predicate, in: folders)
        try Task.checkCancellation()

        var filter = FileFilter(folders: folders, home: home)
        var seen = Set<String>()
        var matches: [(path: String, name: String, score: Int)] = []
        for path in paths {
            try Task.checkCancellation()
            guard filter.allows(path), seen.insert(path).inserted else { continue }
            let name = URL(filePath: path).finderName
            guard let score = FileRanking.nameScore(query, name: name) else { continue }
            matches.append((path, name, score))
        }
        // Both sorts are stable, so equally good names stay newest first.
        let newest = matches.sorted {
            FileRanking.tier(of: $0.score) > FileRanking.tier(of: $1.score)
        }
        .prefix(Self.newestShare)
        matches.sort { $0.score > $1.score }

        var candidates: [FileCandidate] = []
        var shortlisted = Set<String>()
        let best = matches.prefix(max(limit, Self.shortlistSize - Self.newestShare))
        for match in newest + best where shortlisted.insert(match.path).inserted {
            try Task.checkCancellation()
            // No details means the file is hidden, or gone since Spotlight indexed it.
            guard let details = index.details(for: match.path) else { continue }
            candidates.append(
                FileCandidate(
                    result: FileSearchResult(
                        url: URL(filePath: match.path), name: match.name,
                        modified: details.modified, kind: details.kind),
                    lastUsed: details.lastUsed))
        }
        try Task.checkCancellation()
        return FileRanking.rank(candidates, for: query, limit: limit)
    }

    /// The Spotlight query for what the user typed, or nil when there is too little to search.
    static func predicate(for query: String) -> String? {
        let words = words(in: query)
        guard words.reduce(0, { $0 + $1.count }) >= minimumQueryLength else { return nil }
        return words.map { "kMDItemFSName == \"\(escape($0))*\"cdw" }.joined(separator: " && ")
    }

    /// The parts of a query that Spotlight can find at the start of a word.
    static func words(in query: String) -> [Substring] {
        // Spotlight never matches an apostrophe in a word search, but finds the words around it.
        query.split { $0.isWhitespace || $0 == "'" || $0 == "’" }
            // Words in the index do not start with punctuation, so "-" would match nothing.
            .map { word in
                word.drop {
                    $0.isPunctuation || ($0.isASCII && !$0.isLetter && !$0.isNumber)
                }
            }
            .filter { !$0.isEmpty }
    }

    /// Makes text safe between the quotes of a Spotlight query, where `"` ends the text and
    /// `*` matches anything.
    private static func escape(_ text: Substring) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"", "\\", "*":
                escaped += "\\"
                escaped.unicodeScalars.append(scalar)
            case "/":
                escaped += ":"  // How a slash in a Finder name is stored on disk.
            case _ where scalar.properties.generalCategory == .control:
                continue
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }
}

extension URL {
    /// The file name as Finder shows it: a slash in a name is a colon on disk.
    var finderName: String { lastPathComponent.replacingOccurrences(of: ":", with: "/") }
}
