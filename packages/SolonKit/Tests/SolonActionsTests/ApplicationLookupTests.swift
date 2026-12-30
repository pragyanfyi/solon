import Foundation
import Testing

@testable import SolonActions

struct ApplicationLookupTests {
    private func find(_ name: String, in names: [String]) throws -> String {
        let apps = names.map {
            OpenApplicationAction(url: URL(filePath: "/nonexistent/\($0).app"), name: $0)
        }
        return try ApplicationCatalog.application(named: name, in: apps).title
    }

    @Test func ignoresCaseAndSurroundingSpaces() throws {
        #expect(try find(" nOTES ", in: ["Mail", "Notes"]) == "Notes")
    }

    @Test func theFullNameWinsOverTheStartOfAName() throws {
        #expect(try find("xcode", in: ["Xcode Beta", "Xcode"]) == "Xcode")
    }

    @Test func exactSpellingDecidesBetweenNamesThatDifferOnlyInCase() throws {
        #expect(try find("Zed", in: ["ZED", "Zed"]) == "Zed")
    }

    @Test func theStartOfOneNameIsEnough() throws {
        #expect(try find("visual", in: ["Notes", "Visual Studio Code"]) == "Visual Studio Code")
    }

    @Test func neverGuesses() {
        #expect(
            throws: ApplicationLookupError.ambiguous(
                name: "Microsoft", matches: ["Microsoft Excel", "Microsoft Word"])
        ) { try find("Microsoft", in: ["Microsoft Excel", "Microsoft Word"]) }
        #expect(
            throws: ApplicationLookupError.ambiguous(name: "zed", matches: ["ZED", "Zed"])
        ) { try find("zed", in: ["ZED", "Zed"]) }
        // Only the start counts, not any part of the name.
        #expect(throws: ApplicationLookupError.notFound(name: "Code")) {
            try find("Code", in: ["Visual Studio Code"])
        }
        #expect(throws: ApplicationLookupError.notFound(name: "")) { try find(" ", in: ["Notes"]) }
    }
}
