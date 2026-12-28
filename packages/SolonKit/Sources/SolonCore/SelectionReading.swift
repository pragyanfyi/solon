import Foundation

/// Gets the text the user had selected when they opened the panel.
///
/// `ContextSnapshot.selection` is captured without side effects, so it is `.unknown` in
/// apps that do not report their selection. An action that needs the text asks here
/// instead, and the implementation may then use a slower method.
@MainActor
public protocol SelectionReading: Sendable {
    func selectedText(for context: ContextSnapshot) async throws -> String
}

public enum SelectionError: LocalizedError, Equatable {
    case permissionNeeded
    case nothingSelected
    case targetChanged
    case selectionChanged
    case secureInput
    case failed

    public var errorDescription: String? {
        switch self {
        case .permissionNeeded:
            "Allow Solon in System Settings → Privacy & Security → Accessibility, then try again."
        case .nothingSelected: "Select some text first."
        case .targetChanged: "The app you were using is no longer in front."
        case .selectionChanged: "The selection changed, so nothing was replaced."
        case .secureInput: "A password field is active, so Solon cannot use the selection."
        case .failed: "The app did not accept the change. Check the text before trying again."
        }
    }
}
