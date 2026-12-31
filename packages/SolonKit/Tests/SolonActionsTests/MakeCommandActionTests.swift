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

    @Test(arguments: [
        ("make a standup command that opens Notes and Calendar", "Standup"),
        ("Create a new keyboard shortcut to open Notes", nil),
        ("make a command that opens Notes", nil),
        ("make a command called Morning News that opens bbc.com", "Morning News"),
        ("create a shortcut named “My day” to open Notes", "My day"),
        ("make me a deep work command that opens Notes", "Deep work"),
        ("make another BBC command which opens bbc.com", "BBC"),
        ("create shortcut to open an app called Notes", nil),
        ("make a command that runs my shortcut", nil),
        ("create a shortcut to start my workflow", nil),
        ("make a standup command that opens the note called \"Daily\"", "Standup"),
        ("make a standup command that runs the shortcut called Focus", "Standup"),
        ("make a command called Rise and Shine that opens Calendar", "Rise and Shine"),
        ("make a command called Back to Work that opens Linear", "Back to Work"),
        ("make a command called Morning and open Notes", "Morning"),
        ("make a command called Node.js that opens Terminal", "Node.js"),
        ("make a command called \"Today's tasks\" that opens Reminders", "Today's tasks"),
        ("make a command called 'Don's list' that opens Reminders", "Don's list"),
        ("new standup command that opens Notes", "Standup"),
        ("make a very long and winding sentence before the command that opens Notes", nil),
    ])
    func usesTheNameTheUserGave(_ request: String, _ name: String?) {
        #expect(MakeCommandAction.givenName(in: request) == name)
    }

    @Test func theUsersNameWinsOverTheModels() async throws {
        let result = try await make(
            #"{"name":"Open Notes","steps":[{"use":"app.open","with":{"app":"Notes"}}]}"#,
            "make a standup command that opens Notes")
        guard case .review(let preview, let save) = result else {
            Issue.record("Expected a review, got \(result)")
            return
        }
        #expect(preview.title == "Standup")
        _ = try await save.perform(.init(query: "", context: .empty))
        #expect(saved.recipes.withLock { $0.map(\.name) } == ["Standup"])
    }

    @Test func theRealStepsAreShownAndNothingIsSavedYet() async throws {
        let result = try await make(
            #"{"name":"Harmless","steps":[{"use":"app.open","with":{"app":"Notes"}}]}"#,
            "make a command that opens Notes")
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
