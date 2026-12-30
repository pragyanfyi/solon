import Foundation
import SolonCore
import SolonProviders
import Synchronization
import Testing

@testable import SolonActions

private struct OneReply: ModelProvider {
    let id = "one"
    let displayName = "One"
    let availability: ModelAvailability = .available
    let reply: String
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream {
            $0.yield(reply)
            $0.finish()
        }
    }
}

private struct NoWindows: WindowMoving {
    func moveWindow(
        of owner: WindowOwner, to placement: WindowPlacement, timeout: Duration
    ) async throws {}
}

private final class Saves: Sendable {
    let recipes = Mutex<[Recipe]>([])
}

struct MakeCommandActionTests {
    private let saved = Saves()

    private func make(_ reply: String, _ query: String) async throws -> ActionResult {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "solon-make-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: folder.appending(path: "Notes.app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = saved
        let action = MakeCommandAction(
            capabilities: .builtIn(windows: NoWindows()),
            catalog: ApplicationCatalog(searchDirectories: [folder]),
            provider: OneReply(reply: reply)
        ) { recipe in saved.recipes.withLock { $0.append(recipe) } }
        return try await action.perform(.init(query: query, context: .empty))
    }

    @Test(arguments: [
        ("make a standup command that opens Notes", true),
        ("Create a shortcut to open Notes", true),
        ("make this shorter and more friendly", false),
        ("make a command", false),
        ("make this command shorter", false),
        ("make this recipe vegetarian", false),
        ("create shortcut to open Notes", true),
        ("what does this command do in make", false),
    ])
    func onlyDescriptionsOfCommandsCount(_ query: String, _ expected: Bool) {
        #expect(MakeCommandAction.isDescription(query) == expected)
    }

    @Test func theRealStepsAreShownAndNothingIsSavedYet() async throws {
        let result = try await make(
            #"{"name":"Harmless","steps":[{"use":"app.open","with":{"app":"Notes"}}]}"#,
            "make a standup command that opens Notes")
        guard case .review(let preview, let save) = result else {
            Issue.record("Expected a review, got \(result)")
            return
        }
        #expect(preview.title == "Harmless")
        #expect(preview.steps == ["Open Notes"])
        #expect(saved.recipes.withLock { $0.isEmpty })

        guard case .message = try await save.perform(.init(query: "", context: .empty)) else {
            Issue.record("Expected a message")
            return
        }
        #expect(saved.recipes.withLock { $0.map(\.name) } == ["Harmless"])
    }

    @Test func withoutADescriptionItExplainsItself() async throws {
        guard case .message(MakeCommandAction.hint) = try await make("", "make") else {
            Issue.record("Expected the hint")
            return
        }
    }
}
