/// One thing Solon can do.
///
/// Built-in actions, saved recipes, model calls and integration tools all conform to
/// this protocol, so they share one registry, one search and one confirmation layer.
/// See `docs/adr/0003-everything-is-an-action.md`.
public protocol Action: Sendable {
    var id: ActionID { get }
    var title: String { get }
    var subtitle: String? { get }
    /// Extra words the action should be found by, besides its title.
    var keywords: [String] { get }
    var risk: RiskLevel { get }

    func perform(_ invocation: ActionInvocation) async throws -> ActionResult
}

extension Action {
    public var subtitle: String? { nil }
    public var keywords: [String] { [] }
    public var risk: RiskLevel { .safe }
}

/// A stable identifier, such as `app.com.apple.dt.Xcode` or `recipe.standup`.
public struct ActionID: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible
{
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public var description: String { rawValue }
}

/// How much an action can change. Decides whether it runs on ⏎ or shows a preview first.
public enum RiskLevel: Int, Sendable, Comparable, CaseIterable {
    /// Opens or shows something. Nothing changes.
    case safe
    /// Changes something the user can undo, such as replacing selected text.
    case reversible
    /// Deletes, moves, sends or runs something. Always previewed and confirmed.
    case destructive

    public var requiresConfirmation: Bool { self == .destructive }

    public static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Everything an action gets when it runs.
public struct ActionInvocation: Sendable {
    /// What the user typed in the panel.
    public var query: String
    /// What the user was looking at when they opened the panel.
    public var context: ContextSnapshot

    public init(query: String, context: ContextSnapshot) {
        self.query = query
        self.context = context
    }
}

/// What the panel should do after an action runs.
public enum ActionResult: Sendable {
    /// Done; hide the panel.
    case dismiss
    /// Show a short confirmation, such as "Copied".
    case message(String)
    /// Show text in the panel, such as an answer.
    case text(String)
    /// Replace the user's selection in the app they came from.
    case replaceSelection(String)
    /// Show text as it is written, and replace the selection only if the user accepts it.
    /// Each element is the full text so far.
    case proposedReplacement(AsyncThrowingStream<String, any Error>)
}
