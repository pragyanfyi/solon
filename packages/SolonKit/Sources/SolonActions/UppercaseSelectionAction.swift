import SolonCore

/// Rewrites the selected text in capitals, in place.
public struct UppercaseSelectionAction: Action {
    public let id: ActionID = "text.uppercase"
    public let title = "Make Selected Text Uppercase"
    public var category: ActionCategory { .text }
    public var verb: String { "Replace" }
    public var keywords: [String] { ["capitals", "caps"] }
    public let icon: ActionIcon = .symbol("textformat")
    public var risk: RiskLevel { .reversible }

    private let selection: any SelectionReading

    public init(selection: any SelectionReading) {
        self.selection = selection
    }

    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        let text = try await selection.selectedText(for: invocation.context)
        return .replaceSelection(text.localizedUppercase)
    }
}
