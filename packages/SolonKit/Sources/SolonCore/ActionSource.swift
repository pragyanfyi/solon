/// Finds actions that cannot all be listed in advance, such as opening one of the user's files.
public protocol ActionSource: Sendable {
    /// The best actions for a query, best first. Each element replaces the one before it, so a
    /// source can show what it finds quickly and then look further.
    ///
    /// The panel stops reading when the query changes. A source that fails finds nothing.
    func actions(for query: String) -> AsyncStream<[any Action]>
}
