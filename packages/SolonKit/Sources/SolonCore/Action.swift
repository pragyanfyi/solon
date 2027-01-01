import Foundation

/// One thing Solon can do.
///
/// Built-in actions, saved recipes, model calls and integration tools all conform to
/// this protocol, so they share one registry, one search and one confirmation layer.
/// See `docs/adr/0003-everything-is-an-action.md`.
public protocol Action: Sendable {
    var id: ActionID { get }
    var title: String { get }
    var subtitle: String? { get }
    var icon: ActionIcon { get }
    /// The section of the results it is listed in.
    var category: ActionCategory { get }
    /// What ⏎ does, in a word, such as "Open".
    var verb: String { get }
    /// Extra words the action should be found by, besides its title.
    var keywords: [String] { get }
    var risk: RiskLevel { get }

    /// What ⌘⏎ does instead, such as showing a file in Finder.
    var alternative: (any Action)? { get }

    /// What the user sees before confirming. Only asked for when `risk` is destructive.
    func preview(for invocation: ActionInvocation) -> ActionPreview

    func perform(_ invocation: ActionInvocation) async throws -> ActionResult
}

extension Action {
    public var subtitle: String? { nil }
    public var icon: ActionIcon { .symbol("command") }
    public var category: ActionCategory { .other }
    public var verb: String { "Run" }
    public var keywords: [String] { [] }
    public var risk: RiskLevel { .safe }
    public var alternative: (any Action)? { nil }
    public func preview(for invocation: ActionInvocation) -> ActionPreview {
        ActionPreview(title: title)
    }
}

/// What kind of thing an action is. The panel groups results by it.
public enum ActionCategory: Sendable, Hashable {
    case calculation, ai, command, application, file, window, text, other

    /// The heading above the results.
    public var title: String {
        switch self {
        case .calculation: "Calculation"
        case .ai: "AI"
        case .command: "Commands"
        case .application: "Applications"
        case .file: "Files"
        case .window: "Window"
        case .text: "Selected Text"
        case .other: "Actions"
        }
    }
}

/// The picture next to an action's title.
public enum ActionIcon: Sendable, Hashable {
    /// The name of an SF Symbol.
    case symbol(String)
    /// What Finder shows for a file, folder or app.
    case file(URL)
}

/// Tells the user what is about to happen.
public struct ActionPreview: Sendable, Equatable {
    public var title: String
    /// One line for each thing that will happen, in order.
    public var steps: [String]
    /// The verb on the button, such as "Delete".
    public var confirmTitle: String

    public init(title: String, steps: [String] = [], confirmTitle: String = "Run") {
        self.title = title
        self.steps = steps
        self.confirmTitle = confirmTitle
    }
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
    /// Show an answer as it is written. Each element is the full text so far.
    case answer(AsyncThrowingStream<String, any Error>)
    /// Show what an action would do, and run it if the user agrees.
    case review(ActionPreview, then: any Action)
}
