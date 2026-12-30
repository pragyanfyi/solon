import Foundation
import SolonCore

/// A file with what is needed to rank it.
struct FileCandidate: Sendable {
    var result: FileSearchResult
    var lastUsed: Date?

    /// Many files are never opened through the system, which leaves only their modified date.
    var recency: Date { max(lastUsed ?? .distantPast, result.modified ?? .distantPast) }
}

/// Orders files by how well the name matches, then by how recently they were used.
enum FileRanking {
    /// More than any fuzzy score and recency bonus together, so a better kind of name match
    /// always wins.
    private static let tier = 10_000_000
    /// Outweighs a small difference between two fuzzy matches, but not a clearly better one.
    private static let recencyBonus = 1_000.0
    private static let halfLife: TimeInterval = 14 * 24 * 60 * 60

    static func rank(
        _ candidates: [FileCandidate], for query: String, limit: Int, now: Date = .now
    ) -> [FileSearchResult] {
        let scored = candidates.compactMap { candidate -> (file: FileCandidate, score: Int)? in
            guard let score = nameScore(query, name: candidate.result.name) else { return nil }
            return (candidate, score + bonus(for: candidate.recency, now: now))
        }
        return
            scored
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                if $0.file.recency != $1.file.recency { return $0.file.recency > $1.file.recency }
                // Keeps the order the same from one keystroke to the next.
                return $0.file.result.url.path < $1.file.result.url.path
            }
            .prefix(max(limit, 0))
            .map(\.file.result)
    }

    /// Which kind of name match a score stands for: higher is better.
    static func tier(of score: Int) -> Int { score / tier }

    /// How well a file name matches, or nil when it does not. The name with or without its
    /// extension beats a prefix, and a prefix beats any other match.
    static func nameScore(_ query: String, name: String) -> Int? {
        let query = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let name = fold(name)
        guard !query.isEmpty, let fuzzy = fuzzyScore(query, in: name) else { return nil }

        let lowerQuery = query.lowercased()
        let lowerName = name.lowercased()
        if lowerName == lowerQuery || (lowerName as NSString).deletingPathExtension == lowerQuery {
            return 2 * tier + fuzzy
        }
        return lowerName.hasPrefix(lowerQuery) ? tier + fuzzy : fuzzy
    }

    /// `FuzzyMatcher` needs every character in order, but Spotlight finds words in any order
    /// and without the punctuation around them.
    private static func fuzzyScore(_ query: String, in name: String) -> Int? {
        if let score = FuzzyMatcher.score(query, in: name) { return score }
        var total = 0
        for word in FileSearch.words(in: query) {
            guard let score = FuzzyMatcher.score(String(word), in: name) else { return nil }
            total += score
        }
        return total
    }

    private static func bonus(for date: Date, now: Date) -> Int {
        let age = max(now.timeIntervalSince(date), 0)
        return Int(recencyBonus * pow(0.5, age / halfLife))
    }

    /// Spotlight ignores accents and character width, so ranking must too.
    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'")
    }
}
