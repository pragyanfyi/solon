import SolonCore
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
