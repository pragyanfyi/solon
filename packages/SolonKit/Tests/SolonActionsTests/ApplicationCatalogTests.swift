import Foundation
import Testing

@testable import SolonActions

struct ApplicationCatalogTests {
    private func makeDirectory(with apps: [String]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "solon-catalog-\(UUID().uuidString)")
        for app in apps {
            try FileManager.default.createDirectory(
                at: directory.appending(path: app), withIntermediateDirectories: true)
        }
        return directory
    }

    @Test func findsAppsSortedByNameAndIgnoresOtherFiles() throws {
        let directory = try makeDirectory(with: ["Zed.app", "Notes.app", "README.txt", "Helper"])
        defer { try? FileManager.default.removeItem(at: directory) }

        let apps = ApplicationCatalog(searchDirectories: [directory]).applications()

        #expect(apps.map(\.title) == ["Notes", "Zed"])
    }

    @Test func keepsTheFirstAppWhenNamesRepeatAcrossDirectories() throws {
        let first = try makeDirectory(with: ["Notes.app"])
        let second = try makeDirectory(with: ["Notes.app", "Mail.app"])
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        let apps = ApplicationCatalog(searchDirectories: [first, second]).applications()

        #expect(apps.map(\.title) == ["Mail", "Notes"])
        let notes = try #require(apps.first { $0.title == "Notes" })
        #expect(
            notes.url.deletingLastPathComponent().resolvingSymlinksInPath()
                == first.resolvingSymlinksInPath())
    }

    @Test func skipsMissingDirectories() {
        let missing = URL(filePath: "/nonexistent-\(UUID().uuidString)")
        #expect(ApplicationCatalog(searchDirectories: [missing]).applications().isEmpty)
    }
}
