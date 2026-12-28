import SolonCore
import SwiftUI
import Testing

@testable import SolonUI

private struct FailingAction: Action {
    let id: ActionID = "test.fail"
    let title = "Fail"
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        throw SelectionError.nothingSelected
    }
}

@MainActor
@Test func failureIsReportedToTheApp() async {
    let model = PanelModel(registry: ActionRegistry([FailingAction()]))
    var reported: String?
    model.onFailure = { reported = $0 }
    await model.runSelected()
    #expect(reported == "Fail failed: Select some text first.")
    #expect(model.status == reported)
}

@MainActor
@Test func resultsKeepTheirHeightInASmallWindow() {
    let model = PanelModel()
    let small = CGSize(width: 680, height: 10)
    let empty = NSHostingController(rootView: PanelView(model: model)).sizeThatFits(in: small)
    model.registry = ActionRegistry([FailingAction()])
    let full = NSHostingController(rootView: PanelView(model: model)).sizeThatFits(in: small)
    #expect(full.height >= empty.height + 36)
}

private struct ProposingAction: Action {
    let id: ActionID = "test.propose"
    let title = "Propose"
    let stream: AsyncThrowingStream<String, any Error>
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        .proposedReplacement(stream)
    }
}

@MainActor
struct ProposalTests {
    private let model = PanelModel()
    private let continuation: AsyncThrowingStream<String, any Error>.Continuation

    init() {
        let (stream, continuation) = AsyncThrowingStream<String, any Error>.makeStream()
        self.continuation = continuation
        model.fallback = ProposingAction(stream: stream)
        model.query = "make it shorter"
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
        #expect(condition())
    }

    private func replacements() -> () -> [String] {
        var texts: [String] = []
        model.onResult = { if case .replaceSelection(let text) = $0 { texts.append(text) } }
        return { texts }
    }

    @Test func replacesOnlyAfterTheFinishedTextIsAccepted() async {
        let replaced = replacements()
        await model.submit()
        continuation.yield("Sho")
        await wait { model.proposal?.text == "Sho" }
        await model.submit()
        #expect(replaced().isEmpty)

        continuation.yield("Short.")
        continuation.finish()
        await wait { model.proposal?.isFinished == true }
        #expect(replaced().isEmpty)

        await model.submit()
        #expect(replaced() == ["Short."])
        #expect(model.proposal == nil)
    }

    @Test func cancellingStopsTheModelAndReplacesNothing() async {
        let replaced = replacements()
        let (ended, end) = AsyncStream<Void>.makeStream()
        continuation.onTermination = { _ in end.finish() }
        await model.submit()
        continuation.yield("Sho")
        await wait { model.proposal?.text == "Sho" }
        model.cancelProposal()
        // Ends only once the stream has been told to stop.
        for await _ in ended {}
        #expect(model.proposal == nil)
        #expect(model.status == nil)
        #expect(replaced().isEmpty)
    }

    @Test func editingTheInstructionDropsTheProposal() async {
        await model.submit()
        #expect(model.proposal != nil)
        model.query = "make it shorter"
        #expect(model.proposal != nil)
        model.query = "make it longer"
        #expect(model.proposal == nil)
        #expect(model.rows.map(\.id) == ["test.propose"])
    }

    @Test func aFailureWhileWritingIsReported() async {
        await model.submit()
        continuation.finish(throwing: SelectionError.failed)
        await wait { model.status != nil }
        #expect(model.proposal == nil)
        #expect(model.query == "make it shorter")
    }

    @Test func fallbackIsOfferedOnlyWhenItCanHelp() {
        model.registry = ActionRegistry([FailingAction()])
        model.query = "fail"
        #expect(model.rows.map(\.id) == ["test.fail", "test.propose"])
        model.query = " "
        #expect(!model.rows.contains { $0.id == "test.propose" })

        model.prepareForShow(context: ContextSnapshot(selection: .none))
        model.query = "fail"
        #expect(model.rows.map(\.id) == ["test.fail"])
        model.query = "zzz"
        #expect(model.rows.map(\.id) == ["test.propose"])
    }
}
