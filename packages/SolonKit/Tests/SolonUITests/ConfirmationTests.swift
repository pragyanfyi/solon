import SolonCore
import Synchronization
import Testing

@testable import SolonUI

private final class DeletingAction: Action {
    let id: ActionID = "test.delete"
    let title = "Delete Note"
    let risk: RiskLevel = .destructive
    let deleted = Mutex<[String]>([])

    func preview(for invocation: ActionInvocation) -> ActionPreview {
        ActionPreview(title: title, steps: ["Delete “A”"], confirmTitle: "Delete")
    }
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        deleted.withLock { $0.append(invocation.query) }
        return .dismiss
    }
}

@MainActor
struct ConfirmationTests {
    private let action = DeletingAction()
    private let model: PanelModel

    init() {
        model = PanelModel(registry: ActionRegistry([action]))
        model.query = "delete"
    }

    private var deleted: [String] { action.deleted.withLock { $0 } }

    @Test func aDestructiveActionRunsOnlyOnceConfirmed() async {
        await model.submit()
        #expect(model.confirmation?.preview.steps == ["Delete “A”"])
        // ⏎ again, as when the key is held.
        await model.submit()
        #expect(deleted.isEmpty)

        await model.confirm()
        await model.confirm()
        #expect(deleted == ["delete"])
        #expect(model.confirmation == nil)
    }

    @Test(arguments: [0, 1, 2, 3])
    func anythingElseCancels(_ way: Int) async {
        await model.submit()
        switch way {
        case 0: model.cancelConfirmation()
        case 1: model.query = "delete n"
        case 2: model.dismiss()
        default: model.prepareForShow(context: .empty)
        }
        #expect(model.confirmation == nil)
        await model.confirm()
        #expect(deleted.isEmpty)
    }

    @Test func arrowsDoNotChangeWhatWillRun() async {
        await model.submit()
        model.moveSelection(by: 1)
        await model.confirm()
        #expect(deleted.count == 1)
    }

    @Test func withoutItsOwnPreviewTheTitleIsShown() {
        struct Plain: Action {
            let id: ActionID = "test.plain"
            let title = "Empty Trash"
            func perform(_ invocation: ActionInvocation) async throws -> ActionResult { .dismiss }
        }
        let invocation = ActionInvocation(query: "", context: .empty)
        #expect(Plain().preview(for: invocation) == ActionPreview(title: "Empty Trash"))
    }
}

private struct ReviewAction: Action {
    let id: ActionID = "test.review"
    let title = "Make"
    let next: any Action
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        .review(ActionPreview(title: "Standup", steps: ["Open Notes"]), then: next)
    }
}

private struct Saved: Action {
    let id: ActionID = "test.saved"
    let title = "Save"
    func perform(_ invocation: ActionInvocation) async throws -> ActionResult { .message("Saved") }
}

@MainActor
struct ReviewTests {
    private func model(then next: any Action) -> PanelModel {
        let model = PanelModel(registry: ActionRegistry([Saved()]))
        model.fallbacks = [
            .init(ReviewAction(next: next), isExactly: { $0.hasPrefix("make a") }),
            .init(Saved()),
        ]
        model.query = "make a command"
        return model
    }

    @Test func aProposedActionRunsAfterReturn() async {
        let model = model(then: Saved())
        #expect(model.rows.first?.id == "test.review")
        await model.submit()
        #expect(model.confirmation?.preview.steps == ["Open Notes"])
        #expect(model.status == nil)
        await model.submit()
        #expect(model.confirmation == nil)
        #expect(model.status == "Saved")
    }

    @Test func aDestructiveProposalStillNeedsCommandReturn() async {
        let model = model(then: DeletingAction())
        await model.submit()
        await model.submit()
        #expect(model.confirmation?.isDestructive == true)
    }

    @Test func aFallbackForSomeQueriesIsHiddenForOthers() {
        let model = model(then: Saved())
        model.query = "save"
        #expect(model.rows.map(\.id) == ["test.saved"])
    }
}
