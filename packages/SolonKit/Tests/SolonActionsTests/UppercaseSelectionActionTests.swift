import SolonCore
import Testing

@testable import SolonActions

private struct FixedSelection: SelectionReading {
    func selectedText(for context: ContextSnapshot) async throws -> String { "straße" }
}

@Test func uppercaseReplacesTheSelection() async throws {
    let action = UppercaseSelectionAction(selection: FixedSelection())
    let result = try await action.perform(.init(query: "", context: .empty))
    guard case .replaceSelection(let text) = result else {
        Issue.record("Expected a replacement, got \(result)")
        return
    }
    #expect(text == "STRASSE")
}
