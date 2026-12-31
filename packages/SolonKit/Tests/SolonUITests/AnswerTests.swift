import SolonCore
import SolonProviders
import Testing

@testable import SolonUI

private struct ResultAction: Action {
    let id: ActionID = "test.result"
    let title = "Ask"
    let result: ActionResult
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult { result }
}

@MainActor
struct AnswerTests {
    private let model = PanelModel()

    private func ask(_ result: ActionResult) async {
        model.fallbacks = [.init(ResultAction(result: result))]
        model.query = "why?"
        await model.submit()
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
        #expect(condition())
    }

    private func recordCopies() -> () -> (copied: [String], replaced: Bool) {
        var copied: [String] = []
        var replaced = false
        model.onCopy = { copied.append($0) }
        model.onResult = { if case .replaceSelection = $0 { replaced = true } }
        return { (copied, replaced) }
    }

    @Test func aFinishedAnswerIsCopiedAndNeverReplacesTheSelection() async {
        let result = recordCopies()
        let (stream, continuation) = AsyncThrowingStream<String, any Error>.makeStream()
        await ask(.answer(stream))
        continuation.yield("Bec")
        await wait { model.proposal?.text == "Bec" }
        await model.submit()
        #expect(result().copied.isEmpty)

        continuation.yield("Because.")
        continuation.finish()
        await wait { model.proposal?.isFinished == true }
        await model.submit()
        #expect(result().copied == ["Because."])
        #expect(!result().replaced)
    }

    @Test func anInterruptedAnswerIsKeptAndExplained() async {
        await ask(
            .answer(
                AsyncThrowingStream {
                    $0.yield("Because")
                    $0.finish(throwing: ModelError.interrupted)
                }))
        await wait { model.status != nil }
        #expect(model.proposal?.text == "Because")
        #expect(model.proposal?.isFinished == true)
    }

    @Test func anEmptyAnswerIsAnError() async {
        await ask(.answer(AsyncThrowingStream { $0.finish() }))
        await wait { model.status != nil }
        #expect(model.proposal == nil)
    }

    @Test func textAndMessagesAreShown() async {
        await ask(.text("Done"))
        #expect(model.proposal == .init(purpose: .copy, text: "Done", isFinished: true))
        model.dismiss()
        await ask(.message("Copied"))
        #expect(model.status == "Copied")
    }

    @Test func aQuestionPutsAskingFirst() {
        model.registry = ActionRegistry([ResultAction(result: .dismiss)])
        struct Ask: Action {
            let id: ActionID
            let title = "Ask"
            func perform(_ invocation: ActionInvocation) async throws -> ActionResult { .dismiss }
        }
        model.fallbacks = [
            .init(Ask(id: "selection"), needsSelection: true), .init(Ask(id: "ask")),
        ]
        model.query = "ask"
        #expect(model.rows.map(\.id) == ["test.result", "selection", "ask"])
        model.query = "k?"
        #expect(model.rows.first?.id == "ask")
        model.prepareForShow(context: ContextSnapshot(selection: .none))
        model.query = "ask"
        #expect(model.rows.map(\.id) == ["test.result", "ask"])
    }
}
