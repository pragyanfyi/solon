import SolonCore
import SolonProviders
import Synchronization
import Testing

@testable import SolonUI

private struct Item: Action {
    let title: String
    var category: ActionCategory = .other
    var risk: RiskLevel = .safe
    var result: @Sendable (ActionInvocation) throws -> ActionResult = { .message($0.query) }
    var id: ActionID { ActionID(title) }
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        try result(invocation)
    }
}

@MainActor
struct PanelKeyboardTests {
    private let model = PanelModel()
    private let selected = ContextSnapshot(
        frontmostApp: .init(bundleIdentifier: nil, name: "Mail", processIdentifier: 1),
        selection: .text("Hello there"))

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
        #expect(condition())
    }

    // MARK: Results

    @Test func nothingIsListedUntilTheUserTypes() {
        model.registry = ActionRegistry([Item(title: "Notes")])
        #expect(model.rows.isEmpty)
        model.query = "n"
        #expect(model.rows.map(\.title) == ["Notes"])
        #expect(model.rows.first?.matches == [0])
        model.query = " "
        #expect(model.rows.isEmpty)
    }

    @Test func rowsAreGroupedWithTheBestSectionFirst() {
        model.registry = ActionRegistry([
            Item(title: "Note", category: .application),
            Item(title: "Note Taking", category: .command),
            Item(title: "Note Two Things", category: .application),
            Item(title: "No Other Tea", category: .application),
        ])
        model.fallbacks = [.init(Item(title: "Ask", category: .ai))]
        model.query = "note"
        #expect(
            model.rows.map(\.title) == [
                "Note", "Note Two Things", "Note Taking", "Ask", "No Other Tea",
            ])
        #expect(
            model.rows.map(\.section) == [
                "Applications", "Applications", "Commands", "AI", "More Results",
            ])
    }

    @Test func aSentenceIsForTheModelUnlessSomethingHasThatName() {
        model.registry = ActionRegistry([Item(title: "Write a Haiku Book", category: .application)])
        model.fallbacks = [.init(Item(title: "Ask", category: .ai))]
        model.query = "write haiku ok"
        #expect(model.rows.first?.title == "Ask")
        model.query = "write a haiku"
        #expect(model.rows.first?.title == "Write a Haiku Book")
        // Short, so more likely letters of a name.
        model.query = "wr bo"
        #expect(model.rows.first?.title == "Write a Haiku Book")
    }

    @Test func commandAndANumberRunThatRow() async {
        model.registry = ActionRegistry([
            Item(title: "Item 1"), Item(title: "Item 2", result: { _ in .text("Second") }),
            Item(title: "Item 3", risk: .destructive),
        ])
        model.query = "item"
        await model.runRow(at: 3)
        #expect(model.status == nil && model.proposal == nil)
        await model.runRow(at: 1)
        #expect(model.proposal?.text == "Second")
        // The rows are not visible now, so their numbers must do nothing.
        await model.runRow(at: 0)
        #expect(model.status == nil)

        #expect(model.goBack())
        await model.runRow(at: 2)
        #expect(model.confirmation?.isDestructive == true)
    }

    @Test func tabAsksAboutTheSelectionOnlyIfThereIsOne() async {
        model.registry = ActionRegistry([Item(title: "Why")])
        model.fallbacks = [
            .init(Item(title: "Rewrite"), needsSelection: true),
            .init(
                Item(title: "Ask About", result: { _ in .text("selection") }),
                needsSelection: true, isQuestion: true),
            .init(Item(title: "Ask", result: { _ in .text("plain") }), isQuestion: true),
        ]
        #expect(model.questionTitle == nil)
        await model.ask()
        #expect(model.proposal == nil)

        model.query = "why"
        #expect(model.questionTitle == "Ask")
        await model.ask()
        #expect(model.proposal?.text == "plain")
        #expect(model.questionTitle == nil)

        model.prepareForShow(context: selected)
        model.query = "why"
        await model.ask()
        #expect(model.proposal?.text == "selection")
    }

    // MARK: Esc

    @Test func escapeGoesBackToTheResultsBeforeClosing() async {
        model.registry = ActionRegistry([
            Item(title: "Item 1", result: { _ in .text("Answer") }),
            Item(title: "Item 2", risk: .destructive),
        ])
        model.query = "item"
        for index in 0...1 {
            await model.runRow(at: index)
            #expect(model.goBack())
            #expect(model.proposal == nil && model.confirmation == nil)
            #expect(model.query == "item" && model.rows.count == 2)
        }
        #expect(!model.goBack())
    }

    @Test func escapeClosesWhatAShortcutOpened() async {
        await model.run(Item(title: "Command", risk: .destructive), context: .empty)
        #expect(model.confirmation != nil)
        #expect(!model.goBack())
    }

    // MARK: Coming back to an answer

    private func leaveAnswer(in context: ContextSnapshot = .empty) async {
        model.registry = ActionRegistry([Item(title: "Item", result: { _ in .text("Answer") })])
        model.prepareForShow(context: context)
        model.query = "item"
        await model.submit()
        model.loseFocus()
        #expect(model.proposal == nil)
    }

    @Test func anAnswerTheUserLeftIsShownAgain() async {
        await leaveAnswer()
        model.prepareForShow(context: .empty, restoringAnswer: true)
        #expect(model.query == "item")
        #expect(model.proposal?.text == "Answer")
    }

    @Test func anAnswerIsNotShownAgainOnceItIsDoneWith() async {
        await leaveAnswer()
        // Other text is selected, so the user wants something else.
        model.prepareForShow(context: selected, restoringAnswer: true)
        #expect(model.proposal == nil && model.query.isEmpty)
        model.prepareForShow(context: .empty, restoringAnswer: true)
        #expect(model.proposal == nil)

        for finish in [{ await self.model.submit() }, { _ = self.model.goBack() }] {
            await leaveAnswer()
            model.prepareForShow(context: .empty, restoringAnswer: true)
            await finish()
            model.dismiss()
            model.prepareForShow(context: .empty, restoringAnswer: true)
            #expect(model.proposal == nil && model.query.isEmpty)
        }
    }

    // MARK: Context

    @Test func theSelectionIsSummarisedWithoutItsText() {
        #expect(model.contextSummary == nil)
        model.prepareForShow(context: selected)
        #expect(model.contextSummary == "Selected text · 2 words · Mail")
        model.prepareForShow(context: ContextSnapshot(selection: .text("One")))
        #expect(model.contextSummary == "Selected text · 1 word")
        for selection in [ContextSnapshot.Selection.none, .unknown, .text(" \n")] {
            model.prepareForShow(context: ContextSnapshot(selection: selection))
            #expect(model.contextSummary == nil)
        }
    }

    @Test func aRewriteShowsWhatItReplaces() async {
        model.registry = ActionRegistry([
            Item(title: "Item", result: { _ in .proposedReplacement(.init { $0.yield("Hi") }) })
        ])
        model.prepareForShow(context: selected)
        model.query = "item"
        await model.submit()
        #expect(model.proposal?.original == "Hello there")
    }

    // MARK: Failures

    @Test func aModelThatFailedCanBeAskedAgain() async {
        let attempts = Mutex(0)
        model.registry = ActionRegistry([
            Item(
                title: "Item", category: .ai,
                result: { _ in
                    let attempt = attempts.withLock {
                        $0 += 1
                        return $0
                    }
                    if attempt == 1 { throw ModelError.interrupted }
                    return .text("Answer")
                })
        ])
        model.query = "item"
        await model.submit()
        #expect(model.statusIsFailure && model.canRetry)
        await model.retry()
        #expect(model.proposal?.text == "Answer")
        #expect(model.status == nil && !model.canRetry)
    }

    @Test func onlyModelsAreAskedAgainAndEditingDropsTheError() async {
        model.registry = ActionRegistry([
            Item(title: "Item 1", result: { _ in throw ModelError.interrupted }),
            Item(
                title: "Item 2", category: .ai,
                result: { _ in throw SelectionError.nothingSelected }),
        ])
        model.query = "item"
        for index in 0...1 {
            await model.runRow(at: index)
            #expect(model.statusIsFailure && !model.canRetry)
        }
        model.query = "items"
        #expect(model.status == nil && !model.statusIsFailure)
    }

    @Test func messagesAreNotFailures() async {
        model.registry = ActionRegistry([Item(title: "Item")])
        model.query = "item"
        await model.submit()
        #expect(model.status == "item" && !model.statusIsFailure)
        model.report("No")
        #expect(model.statusIsFailure)
    }
}
