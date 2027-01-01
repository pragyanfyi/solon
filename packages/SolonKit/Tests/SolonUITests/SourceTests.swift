import SolonCore
import Synchronization
import Testing

@testable import SolonUI

private struct Named: Action {
    let title: String
    var id: ActionID { ActionID("test.\(title)") }
    var alternative: (any Action)?
    var risk: RiskLevel = .safe
    var ran: (@Sendable (String) -> Void)?
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        ran?(title)
        return .dismiss
    }
}

private final class StubSource: ActionSource {
    let queries = Mutex<[String]>([])
    let (stream, continuation) = AsyncStream<[any Action]>.makeStream()
    func actions(for query: String) -> AsyncStream<[any Action]> {
        queries.withLock { $0.append(query) }
        return stream
    }
}

@MainActor
struct SourceTests {
    private let source = StubSource()
    private let model: PanelModel

    init() {
        model = PanelModel(
            registry: ActionRegistry([Named(title: "Report Viewer"), Named(title: "Color Themes")]))
        model.fallbacks = [.init(Named(title: "Ask"))]
        model.source = source
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<2000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(condition())
    }

    @Test func filesAndAskingComeBeforeLooseMatches() async {
        model.query = "r"
        model.query = "re"
        #expect(model.rows.map(\.title) == ["Report Viewer", "Ask", "Color Themes"])
        #expect(model.rows.map(\.section) == ["Actions", "Actions", "More Results"])
        await wait { !source.queries.withLock { $0.isEmpty } }
        // Typing on is not worth a search for each letter.
        #expect(source.queries.withLock { $0 } == ["re"])

        source.continuation.yield([Named(title: "recipe.txt")])
        await wait { model.rows.count == 4 }
        #expect(
            model.rows.map(\.title) == ["Report Viewer", "recipe.txt", "Ask", "Color Themes"])

        // Still fits, so it stays until the next results arrive.
        model.query = "rec"
        #expect(model.rows.contains { $0.title == "recipe.txt" })
        model.query = "ra"
        #expect(!model.rows.contains { $0.title == "recipe.txt" })
        model.query = ""
        #expect(model.rows.isEmpty)
    }

    @Test func resultsThatArriveLaterKeepTheRowTheUserMovedTo() async {
        model.query = "re"
        model.moveSelection(by: 2)
        source.continuation.yield([Named(title: "recipe.txt")])
        await wait { model.rows.count == 4 }
        #expect(model.rows[model.selectedIndex].title == "Color Themes")
    }

    @Test func commandReturnRunsTheAlternativeAndAsksFirstIfItIsDestructive() async {
        let ran = Mutex<[String]>([])
        let record: @Sendable (String) -> Void = { title in ran.withLock { $0.append(title) } }
        let reveal = Named(title: "Show in Finder", ran: record)
        let delete = Named(title: "Delete", risk: .destructive, ran: record)
        model.registry = ActionRegistry([
            Named(title: "Item 1", alternative: reveal, ran: record),
            Named(title: "Item 2", alternative: delete, ran: record),
            Named(title: "Item 3", ran: record),
        ])
        model.fallbacks = []
        model.query = "item"
        #expect(model.rows.map(\.alternativeTitle) == ["Show in Finder", "Delete", nil])
        await model.submitAlternative()
        #expect(ran.withLock { $0 } == ["Show in Finder"])

        model.moveSelection(by: 1)
        await model.submitAlternative()
        #expect(model.confirmation?.preview.title == "Delete")
        #expect(ran.withLock { $0 }.count == 1)
        await model.submitAlternative()
        #expect(ran.withLock { $0 } == ["Show in Finder", "Delete"])

        model.moveSelection(by: 1)
        await model.submitAlternative()
        #expect(ran.withLock { $0 }.count == 2)
    }
}
