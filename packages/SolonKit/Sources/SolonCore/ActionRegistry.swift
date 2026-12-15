import Foundation

/// Holds every action Solon knows about and finds the best ones for a query.
public struct ActionRegistry: Sendable {
    private var actions: [ActionID: any Action] = [:]
    private var order: [ActionID] = []

    public init(_ actions: [any Action] = []) {
        for action in actions { register(action) }
    }

    /// Adds an action, replacing any action with the same id.
    public mutating func register(_ action: any Action) {
        if actions[action.id] == nil { order.append(action.id) }
        actions[action.id] = action
    }

    public mutating func unregister(_ id: ActionID) {
        actions[id] = nil
        order.removeAll { $0 == id }
    }

    public func action(for id: ActionID) -> (any Action)? { actions[id] }

    public var count: Int { actions.count }

    /// The best matches for `query`, best first. An empty query returns the first
    /// `limit` actions in registration order.
    public func search(_ query: String, limit: Int = 20) -> [any Action] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return order.prefix(limit).compactMap { actions[$0] }
        }

        let scored: [(action: any Action, score: Int)] = order.compactMap { id in
            guard let action = actions[id] else { return nil }
            let candidates = [action.title] + action.keywords
            guard let best = candidates.compactMap({ FuzzyMatcher.score(trimmed, in: $0) }).max()
            else { return nil }
            return (action, best)
        }

        return
            scored
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map(\.action)
    }
}
