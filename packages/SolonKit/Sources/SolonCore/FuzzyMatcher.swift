/// Scores how well a query matches a candidate, launcher-style.
///
/// Every query character must appear in the candidate, in order (case-insensitive).
/// Matches score higher when they start the candidate, start a word, or run together.
/// Returns `nil` when the query does not match.
public enum FuzzyMatcher {
    public static func score(_ query: String, in candidate: String) -> Int? {
        let needle = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return 0 }
        let haystack = Array(candidate.lowercased())
        let original = Array(candidate)

        var score = 0
        var needleIndex = 0
        var previousMatch: Int?

        for (index, character) in haystack.enumerated() where needleIndex < needle.count {
            guard character == needle[needleIndex] else { continue }

            score += 1
            if index == 0 {
                score += 8
            } else if isWordStart(original, at: index) {
                score += 6
            }
            if let previous = previousMatch, previous == index - 1 {
                score += 4
            }
            previousMatch = index
            needleIndex += 1
        }

        guard needleIndex == needle.count else { return nil }
        // Prefer shorter candidates when everything else is equal.
        return score * 100 - haystack.count
    }

    /// Where the query is in the candidate, as character offsets, for showing why it matched.
    /// Prefers the query as a whole, best at the start of a word, over letters spread out.
    /// Empty when the query does not match.
    public static func matchedOffsets(_ query: String, in candidate: String) -> [Int] {
        // Letter by letter, so that offsets stay those of the original.
        let haystack = candidate.map { $0.lowercased() }
        let original = Array(candidate)
        let words = query.trimmingPrefix { $0.isWhitespace }.map { $0.lowercased() }
        let phrase = Array(words.reversed().drop { $0.allSatisfy(\.isWhitespace) }.reversed())
        guard !phrase.isEmpty else { return [] }

        if phrase.count <= haystack.count {
            let starts = (0...(haystack.count - phrase.count)).filter {
                haystack[$0..<($0 + phrase.count)].elementsEqual(phrase)
            }
            if let start = starts.first(where: { $0 == 0 || isWordStart(original, at: $0) })
                ?? starts.first
            {
                return Array(start..<(start + phrase.count))
            }
        }

        let needle = phrase.filter { !$0.allSatisfy(\.isWhitespace) }
        var offsets: [Int] = []
        for (index, letter) in haystack.enumerated() where offsets.count < needle.count {
            if letter == needle[offsets.count] { offsets.append(index) }
        }
        return offsets.count == needle.count ? offsets : []
    }

    private static func isWordStart(_ characters: [Character], at index: Int) -> Bool {
        let previous = characters[index - 1]
        let current = characters[index]
        if previous == " " || previous == "-" || previous == "_" || previous == "." { return true }
        return previous.isLowercase && current.isUppercase
    }
}
