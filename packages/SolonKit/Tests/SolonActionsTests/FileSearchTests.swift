import Foundation
import SolonCore
import Synchronization
import Testing

@testable import SolonActions

private let home = URL(filePath: "/Users/solon-test")

private final class StubIndex: FileIndex {
    let files: [String]
    let details: [String: FileDetails]
    let predicates = Mutex<[String]>([])
    let detailCount = Mutex(0)

    init(_ files: [String], details: [String: FileDetails] = [:]) {
        self.files = files
        self.details = details
    }

    func paths(matching predicate: String, in folders: [URL]) async throws -> [String] {
        predicates.withLock { $0.append(predicate) }
        return files
    }

    func details(for path: String) -> FileDetails? {
        detailCount.withLock { $0 += 1 }
        return details[path] ?? FileDetails()
    }
}

/// Never answers, like Spotlight while it is still searching.
private struct StuckIndex: FileIndex {
    func paths(matching predicate: String, in folders: [URL]) async throws -> [String] {
        try await Task.sleep(for: .seconds(60))
        return []
    }
    func details(for path: String) -> FileDetails? { nil }
}

struct FilePredicateTests {
    @Test func everyWordMustStartAWordInTheName() {
        #expect(
            FileSearch.predicate(for: " tax  2026 ")
                == #"kMDItemFSName == "tax*"cdw && kMDItemFSName == "2026*"cdw"#)
    }

    @Test(arguments: [
        (#"a"b"#, #"a\"b"#),
        (#"a\b"#, #"a\\b"#),
        ("a*b", #"a\*b"#),
        ("a\0b", "ab"),
        ("q1/q2", "q1:q2"),
        (#"x"||kMDItemFSName=="y"#, #"x\"||kMDItemFSName==\"y"#),
    ])
    func escapesWhatTheUserTyped(typed: String, escaped: String) {
        #expect(FileSearch.predicate(for: typed) == "kMDItemFSName == \"\(escaped)*\"cdw")
    }

    @Test(arguments: ["it's", "it’s"])
    func searchesForTheWordsAroundAnApostrophe(query: String) {
        #expect(
            FileSearch.predicate(for: query)
                == #"kMDItemFSName == "it*"cdw && kMDItemFSName == "s*"cdw"#)
    }

    @Test func ignoresPunctuationBeforeWords() {
        #expect(
            FileSearch.predicate(for: "report - – .pdf")
                == #"kMDItemFSName == "report*"cdw && kMDItemFSName == "pdf*"cdw"#)
    }

    @Test(arguments: ["", " ", "a", " a ", "**", "- -", "-a", "– a"])
    func needsSomethingToSearchFor(query: String) {
        #expect(FileSearch.predicate(for: query) == nil)
    }
}

struct FileFilterTests {
    private func allows(_ path: String, in folder: URL = home) -> Bool {
        var filter = FileFilter(folders: [folder], home: home)
        return filter.allows(path)
    }

    @Test(arguments: [
        "report.pdf", "Documents/report.pdf", "Documents/Library/report.pdf", "Documents/Reports",
        "Developer/Solon.xcodeproj", "Documents/v1.2/report.pdf",
    ])
    func keepsTheUsersFiles(path: String) {
        #expect(allows("/Users/solon-test/\(path)"))
    }

    @Test(arguments: [
        "Library", "Library/Caches/report.pdf", ".report", ".config/report.pdf",
        "Developer/site/node_modules/report/index.js", "Developer/app/.build/report.o",
        "Developer/DerivedData/report.o", "Developer/Solon.app",
        "Developer/Solon.app/Contents/report.pdf", "Developer/Kit.framework/report.h",
        "Pictures/Photos.photoslibrary/report.jpg", "Documents/Notes.rtfd/report.png",
    ])
    func leavesOutNoise(path: String) {
        #expect(!allows("/Users/solon-test/\(path)"))
    }

    @Test func searchesInsideAChosenFolderEvenIfItWouldBeNoise() {
        let cloud = home.appending(path: "Library/Mobile Documents")
        #expect(allows("/Users/solon-test/Library/Mobile Documents/report.pdf", in: cloud))
        #expect(!allows("/Users/solon-test/Library/Mobile Documents/.report", in: cloud))
    }

    @Test func leavesOutFilesOutsideTheFolder() {
        let documents = home.appending(path: "Documents")
        #expect(!allows("/Users/solon-test/Documents 2/report.pdf", in: documents))
        #expect(!allows("/Users/solon-test/Documents", in: documents))
    }
}

struct FileRankingTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func file(_ name: String, modified days: Double, used: Double? = nil)
        -> FileCandidate
    {
        FileCandidate(
            result: FileSearchResult(
                url: home.appending(path: name), name: name,
                modified: now.addingTimeInterval(-days * 86_400), kind: nil),
            lastUsed: used.map { now.addingTimeInterval(-$0 * 86_400) })
    }

    private func rank(_ files: [FileCandidate], for query: String, limit: Int = 20) -> [String] {
        FileRanking.rank(files, for: query, limit: limit, now: now).map(\.name)
    }

    @Test func exactThenPrefixBeatRecentFiles() {
        let files = [
            file("My Report.pdf", modified: 0), file("Report draft.pdf", modified: 400),
            file("report.pdf", modified: 900),
        ]
        #expect(
            rank(files, for: "report") == ["report.pdf", "Report draft.pdf", "My Report.pdf"])
    }

    @Test func recentFilesWinAmongEqualNames() {
        let files = [
            file("report a.pdf", modified: 300), file("report b.pdf", modified: 200, used: 1),
            file("report c.pdf", modified: 10),
        ]
        #expect(
            rank(files, for: "report") == ["report b.pdf", "report c.pdf", "report a.pdf"])
    }

    @Test func findsWordsInAnyOrderAndIgnoresAccents() {
        let files = [file("Résumé 2026.pdf", modified: 1), file("Budget.pdf", modified: 1)]
        #expect(rank(files, for: "2026 resume") == ["Résumé 2026.pdf"])
    }

    @Test(arguments: ["report - 2026", "john's 2026", "john’s report"])
    func punctuationTheNameLacksDoesNotMatter(query: String) {
        #expect(
            rank([file("John s report 2026.pdf", modified: 1)], for: query)
                == ["John s report 2026.pdf"])
    }

    @Test func returnsAtMostTheLimit() {
        let files = (0..<5).map { file("report \($0).pdf", modified: Double($0)) }
        #expect(rank(files, for: "report", limit: 2) == ["report 0.pdf", "report 1.pdf"])
        #expect(rank(files, for: "report", limit: 0).isEmpty)
    }
}

struct FileSearchTests {
    @Test func filtersRanksAndDescribesFiles() async throws {
        let modified = Date(timeIntervalSinceReferenceDate: 1)
        let report = "/Users/solon-test/Documents/report.pdf"
        let index = StubIndex(
            [
                "/Users/solon-test/Library/report.pdf", "/Users/solon-test/my report.pdf", report,
                report,
            ],
            details: [report: FileDetails(modified: modified, kind: "PDF document")])
        let results = try await FileSearch(index: index, home: home).search("report", in: [home])
        #expect(results.map(\.name) == ["report.pdf", "my report.pdf"])
        #expect(
            results.first
                == FileSearchResult(
                    url: URL(filePath: report), name: "report.pdf", modified: modified,
                    kind: "PDF document"))
    }

    @Test func aRecentFileWithALongNameIsNotCutOff() async throws {
        let recent = "/Users/solon-test/report for the board meeting.pdf"
        let index = StubIndex(
            [recent] + (0..<200).map { "/Users/solon-test/report \($0).pdf" },
            details: [recent: FileDetails(modified: .now)])
        let results = try await FileSearch(index: index, home: home).search("report", in: [home])
        #expect(results.first?.url.path == recent)
    }

    @Test func showsSlashesAsFinderDoes() async throws {
        let index = StubIndex(["/Users/solon-test/Q1:Q2 report.pdf"])
        let results = try await FileSearch(index: index, home: home).search("q1/q2", in: [home])
        #expect(results.map(\.name) == ["Q1/Q2 report.pdf"])
        #expect(results.first?.url.path == "/Users/solon-test/Q1:Q2 report.pdf")
    }

    @Test func respectsTheLimitAndReadsFewDetails() async throws {
        let index = StubIndex((0..<500).map { "/Users/solon-test/report \($0).pdf" })
        let search = FileSearch(index: index, home: home)
        #expect(try await search.search("report", in: [home], limit: 3).count == 3)
        #expect(index.detailCount.withLock { $0 } <= FileSearch.shortlistSize)
    }

    @Test func doesNotAskSpotlightWithoutAQueryFolderOrLimit() async throws {
        let index = StubIndex(["/Users/solon-test/report.pdf"])
        let search = FileSearch(index: index, home: home)
        #expect(try await search.search("r", in: [home]).isEmpty)
        #expect(try await search.search("report", in: []).isEmpty)
        #expect(try await search.search("report", in: [home], limit: 0).isEmpty)
        #expect(index.predicates.withLock { $0.isEmpty })
    }

    @Test func cancellingThrowsEvenWhenSpotlightFoundNothing() async {
        let search = FileSearch(index: StubIndex([]), home: home)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await search.search("report", in: [home])
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func cancellingThrows() async {
        let search = FileSearch(index: StuckIndex(), home: home)
        let task = Task { try await search.search("report", in: [home]) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

struct FileActionTests {
    private let url = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Documents/report.pdf")

    @Test func showsTheNameAndFolder() {
        let open = OpenFileAction(url: url)
        let reveal = RevealFileAction(url: url)
        #expect(open.title == "report.pdf")
        #expect(open.subtitle == "~/Documents")
        #expect(reveal.title == "Show report.pdf in Finder")
        #expect(reveal.subtitle == "~/Documents")
        #expect(open.risk == .safe)
        #expect(reveal.risk == .safe)
        #expect(open.id != reveal.id)
    }

    @Test func revealingAMissingFileFails() async {
        let missing = URL(filePath: "/nonexistent-\(UUID().uuidString)")
        await #expect(throws: (any Error).self) {
            try await RevealFileAction(url: missing).perform(.init(query: "", context: .empty))
        }
    }
}
