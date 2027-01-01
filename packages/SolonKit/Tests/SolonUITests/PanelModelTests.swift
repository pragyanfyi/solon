import SolonCore
import SolonProviders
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
    model.query = "fail"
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
    model.query = "fail"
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
        model.fallbacks = [.init(ProposingAction(stream: stream), needsSelection: true)]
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
        await model.submit()
        #expect(replaced() == ["Short."])

        // Replacing failed, so the text is still there to try again.
        model.report("The selection changed")
        #expect(model.proposal?.text == "Short.")
        await model.submit()
        #expect(replaced() == ["Short.", "Short."])
        #expect(model.status == nil)

        model.dismiss()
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
        #expect(model.rows.isEmpty)
    }
}

/// Runs until the test lets it finish, like an action waiting for the selection.
private struct SlowAction: Action {
    let id: ActionID = "test.slow"
    let title = "Slow"
    let started: AsyncStream<Void>.Continuation
    let finish: AsyncStream<Void>
    var error: SelectionError?

    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        started.yield()
        for await _ in finish { break }
        if let error { throw error }
        return .proposedReplacement(AsyncThrowingStream { $0.yield("Late") })
    }
}

@MainActor
struct LateResultTests {
    /// Runs a slow action, does `change` while it is running, then lets it finish.
    private func run(
        failing error: SelectionError? = nil, change: (PanelModel) -> Void
    ) async -> (model: PanelModel, calls: Int, outdated: Int) {
        let (started, didStart) = AsyncStream<Void>.makeStream()
        let (finish, letFinish) = AsyncStream<Void>.makeStream()
        let model = PanelModel()
        model.fallbacks = [
            .init(SlowAction(started: didStart, finish: finish, error: error), needsSelection: true)
        ]
        model.query = "make it shorter"
        var calls = 0
        var outdated = 0
        model.onOutdated = { outdated += 1 }
        model.onResult = { _ in calls += 1 }
        model.onFailure = { _ in calls += 1 }

        let task = Task { await model.submit() }
        for await _ in started { break }
        change(model)
        letFinish.finish()
        await task.value
        return (model, calls, outdated)
    }

    @Test func resultIsShownWhenNothingChanged() async {
        let (model, calls, outdated) = await run { _ in }
        #expect(model.proposal != nil)
        #expect(calls == 1)
        #expect(outdated == 0)
    }

    @Test func resultIsDroppedAfterTheInstructionIsEdited() async {
        let (model, calls, outdated) = await run { $0.query = "make it longer" }
        #expect(model.proposal == nil)
        #expect(calls == 0)
        // So the app can bring back a panel the action hid.
        #expect(outdated == 1)
    }

    @Test(arguments: [nil, SelectionError.failed])
    func dismissingDropsTheResultOrError(_ error: SelectionError?) async {
        let (model, calls, outdated) = await run(failing: error) { $0.dismiss() }
        #expect(model.proposal == nil)
        #expect(model.status == nil)
        #expect(calls == 0)
        #expect(outdated == 0)
    }

    @Test(arguments: [nil, SelectionError.failed])
    func reopeningDropsTheResultOrError(_ error: SelectionError?) async {
        let (model, calls, outdated) = await run(failing: error) {
            $0.prepareForShow(context: .empty)
        }
        #expect(model.proposal == nil)
        #expect(model.status == nil)
        #expect(calls == 0)
        #expect(outdated == 0)
    }
}

private struct LimitedAction: Action {
    let id: ActionID = "test.limit"
    let title = "Ask"
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        throw ModelError.usageLimit(service: "ChatGPT")
    }
}

@MainActor
@Test func aUsageLimitLinksToWhereItCanBeChanged() async {
    let model = PanelModel(registry: ActionRegistry([LimitedAction()]))
    model.query = "ask"
    await model.runSelected()
    #expect(model.statusLink?.url == ChatGPTAccount.usageURL)
    model.report("Something else")
    #expect(model.statusLink == nil)
}

private struct InstantAction: Action {
    let id: ActionID = "instant"
    let title: String
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult { .message(title) }
}

@MainActor
@Test func anInstantAnswerComesFirstAndFollowsTheQuery() async {
    let model = PanelModel()
    model.fallbacks = [.init(InstantAction(title: "Fallback"))]
    model.instant = { $0.hasPrefix("1+") ? InstantAction(title: "= \($0)") : nil }

    model.query = "1+1"
    #expect(model.rows.map(\.title) == ["= 1+1"])
    model.query = "1+12"
    #expect(model.rows.first?.title == "= 1+12")
    await model.runSelected()
    #expect(model.status == "= 1+12")

    model.query = "notes"
    #expect(model.rows.map(\.title) == ["Fallback"])
    model.query = ""
    #expect(model.rows.isEmpty)
}

@MainActor
@Test func aNameThatLooksLikeACalculationComesBeforeIt() {
    let model = PanelModel(registry: ActionRegistry([InstantAction(title: "Open 24/7")]))
    model.instant = { _ in LimitedAction() }
    model.query = "24/7"
    #expect(model.rows.first?.title == "Open 24/7")
    #expect(model.rows.count == 2)
}
