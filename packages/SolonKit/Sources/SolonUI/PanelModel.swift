import Observation
import SolonCore

/// State for the command panel: the query, the matching results and the selection.
@MainActor
@Observable
public final class PanelModel {
    public struct Row: Identifiable, Equatable {
        public let id: ActionID
        public let title: String
        public let subtitle: String?
    }

    public var query: String = "" {
        didSet { refresh() }
    }
    public private(set) var rows: [Row] = []
    public private(set) var selectedIndex: Int = 0
    /// A short message shown under the results, such as an error.
    public private(set) var status: String?
    /// Changes every time the panel is shown, so the view can re-focus the search field.
    public private(set) var focusRequest = 0

    public var registry: ActionRegistry {
        didSet { refresh() }
    }
    public var context: ContextSnapshot = .empty

    /// Called after an action runs, with what it returned.
    public var onResult: (ActionResult) -> Void = { _ in }

    /// Called when an action fails, with the message to show. The action may have hidden
    /// the panel by then.
    public var onFailure: (String) -> Void = { _ in }

    public init(registry: ActionRegistry = ActionRegistry()) {
        self.registry = registry
        refresh()
    }

    /// Resets the panel for a fresh invocation.
    public func prepareForShow(context: ContextSnapshot) {
        self.context = context
        status = nil
        query = ""
        focusRequest += 1
    }

    /// Shows a short message under the results.
    public func report(_ message: String) {
        status = message
    }

    public func moveSelection(by offset: Int) {
        guard !rows.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + offset, 0), rows.count - 1)
    }

    public func select(_ id: ActionID) {
        if let index = rows.firstIndex(where: { $0.id == id }) { selectedIndex = index }
    }

    /// Runs the selected action.
    public func runSelected() async {
        guard rows.indices.contains(selectedIndex),
            let action = registry.action(for: rows[selectedIndex].id)
        else { return }

        do {
            let result = try await action.perform(
                ActionInvocation(query: query, context: context)
            )
            onResult(result)
        } catch {
            let message = "\(action.title) failed: \(error.localizedDescription)"
            status = message
            onFailure(message)
        }
    }

    private func refresh() {
        rows = registry.search(query).map {
            Row(id: $0.id, title: $0.title, subtitle: $0.subtitle)
        }
        selectedIndex = 0
    }
}
