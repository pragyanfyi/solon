import Testing

@testable import SolonCore

struct FuzzyMatcherTests {
    @Test func matchesCharactersInOrderIgnoringCase() {
        #expect(FuzzyMatcher.score("xcd", in: "Xcode") != nil)
        #expect(FuzzyMatcher.score("XCODE", in: "Xcode") != nil)
    }

    @Test func rejectsOutOfOrderOrMissingCharacters() {
        #expect(FuzzyMatcher.score("edocx", in: "Xcode") == nil)
        #expect(FuzzyMatcher.score("xcodez", in: "Xcode") == nil)
    }

    @Test func emptyQueryMatchesEverything() {
        #expect(FuzzyMatcher.score("", in: "Safari") == 0)
        #expect(FuzzyMatcher.score("   ", in: "Safari") == 0)
    }

    @Test func prefersPrefixOverMiddleMatch() throws {
        let prefix = try #require(FuzzyMatcher.score("sa", in: "Safari"))
        let middle = try #require(FuzzyMatcher.score("sa", in: "Messages"))
        #expect(prefix > middle)
    }

    @Test func prefersWordStarts() throws {
        // "ss" hits the starts of "System" and "Settings".
        let wordStarts = try #require(FuzzyMatcher.score("ss", in: "System Settings"))
        let inside = try #require(FuzzyMatcher.score("ss", in: "Grassy Field"))
        #expect(wordStarts > inside)
    }

    @Test func prefersShorterCandidateOnTie() throws {
        let short = try #require(FuzzyMatcher.score("notes", in: "Notes"))
        let long = try #require(FuzzyMatcher.score("notes", in: "Notes Helper"))
        #expect(short > long)
    }
}
