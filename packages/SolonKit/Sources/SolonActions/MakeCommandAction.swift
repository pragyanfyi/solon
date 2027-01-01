import Foundation
import SolonCore
import SolonProviders

/// Makes a command from a description, such as "make a standup command that opens Notes".
///
/// The model only proposes steps. The user sees what they do and saves the command, or not.
public struct MakeCommandAction: Action {
    public let id: ActionID = "recipe.make"
    public let title = "Make a Command"
    public var category: ActionCategory { .ai }
    public var verb: String { "Make" }
    public var subtitle: String? { provider.displayName }
    public let icon: ActionIcon = .symbol("wand.and.stars")
    public let keywords = ["create a command", "new command", "recipe", "shortcut"]

    static let hint =
        "Describe it, such as “make a standup command that opens Notes and Calendar”."

    private let capabilities: CapabilityRegistry
    private let catalog: ApplicationCatalog
    private let provider: any ModelProvider
    private let save: @Sendable (Recipe) async throws -> Void

    public init(
        capabilities: CapabilityRegistry, catalog: ApplicationCatalog = ApplicationCatalog(),
        provider: any ModelProvider, save: @escaping @Sendable (Recipe) async throws -> Void
    ) {
        self.capabilities = capabilities
        self.catalog = catalog
        self.provider = provider
        self.save = save
    }

    /// Whether the user is describing a command, and not a change to the selected text such as
    /// "make this shorter".
    public static func isDescription(_ query: String) -> Bool {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count > 3, ["make", "create", "add", "new"].contains(words[0]) else {
            return false
        }
        let kinds: Set = ["command", "recipe", "workflow", "shortcut"]
        // "make a … command", or "create command that …", but not "make this command shorter".
        if words[0] == "new" || ["a", "an", "another", "new"].contains(words[1]) {
            return !kinds.isDisjoint(with: words.dropFirst())
        }
        return kinds.contains(words[1]) && ["that", "to", "which", "for"].contains(words[2])
    }

    /// The name the user gave the command: "standup" in "make a standup command that …", or what
    /// follows "called". Models tend to name a command after its steps instead.
    static func givenName(in description: String) -> String? {
        let start = /^\s*(?:(?:make|create|add)\s+(?:me\s+)?(?:(?:an?|another|new)\s+)*|new\s+)/
            .ignoresCase()
        // Only the first "command" is the one being made. Later ones belong to its steps.
        let kind = /\b(?:command|recipe|workflow|shortcut)\b/.ignoresCase()
        guard let opening = description.prefixMatch(of: start),
            let found = description[opening.range.upperBound...].firstMatch(of: kind)
        else { return nil }

        // "make a new keyboard shortcut" describes the command and does not name it.
        let fillers: Set = ["new", "simple", "quick", "custom", "keyboard", "single", "solon"]
        let connectors: Set = ["that", "which", "to", "for", "with"]
        let before = description[opening.range.upperBound..<found.range.lowerBound]
            .split(whereSeparator: \.isWhitespace).drop { fillers.contains($0.lowercased()) }
        if !before.isEmpty {
            let isName =
                before.count <= 4 && !before.contains { connectors.contains($0.lowercased()) }
            return isName ? capitalized(before.joined(separator: " ")) : nil
        }
        return nameAfterCalled(description[found.range.upperBound...])
    }

    private static func nameAfterCalled(_ text: Substring) -> String? {
        guard let called = text.prefixMatch(of: /\s+(?:called|named)\s+/.ignoresCase()) else {
            return nil
        }
        let rest = text[called.range.upperBound...]
        let quotes: [Character: Character] = ["\"": "\"", "“": "”", "‘": "’", "'": "'"]
        if let first = rest.first, let closing = quotes[first] {
            // An apostrophe inside the name is not the end of it.
            let inside = rest.dropFirst()
            let end = inside.indices.first { index in
                let next = inside.index(after: index)
                return inside[index] == closing
                    && (next == inside.endIndex || !inside[next].isLetter)
            }
            guard let end, end > inside.startIndex else { return nil }
            return capitalized(String(inside[..<end]))
        }
        // Words such as "and" and "to" can be part of a name, unless a step follows them.
        let end =
            /\s+(?:that|which)\b|\s+(?:to|and)\s+(?:then\s+)?(?:open|start|launch|show|run|move|go|put)s?\b|[,:.;](?:\s|$)/
            .ignoresCase()
        let name = rest[..<(rest.firstMatch(of: end)?.range.lowerBound ?? rest.endIndex)]
            .split(whereSeparator: \.isWhitespace)
        return (1...4).contains(name.count) ? capitalized(name.joined(separator: " ")) : nil
    }

    private static func capitalized(_ name: String) -> String {
        name.prefix(1).uppercased() + name.dropFirst()
    }

    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        guard Self.isDescription(invocation.query) else { return .message(Self.hint) }
        return try await propose(invocation.query)
    }

    /// Asks the model for the steps. `description` can be anything, as in Settings.
    public func propose(_ description: String) async throws -> ActionResult {
        let planner = RecipePlanner(
            capabilities: capabilities, applications: catalog.applications().map(\.title),
            provider: provider)
        switch try await planner.plan(for: description) {
        case .refusal(let message): return .message(message)
        case .proposal(let proposal):
            var recipe = proposal.recipe
            recipe.name = Self.givenName(in: description) ?? recipe.name
            return .review(
                ActionPreview(
                    title: recipe.name, steps: proposal.plan.summary, confirmTitle: "Save"),
                then: SaveCommandAction(recipe: recipe, save: save))
        }
    }
}

/// Saves a command the user has just reviewed.
struct SaveCommandAction: Action {
    let id: ActionID = "recipe.save"
    let title = "Save Command"
    let recipe: Recipe
    let save: @Sendable (Recipe) async throws -> Void

    func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        try await save(recipe)
        return .message("Saved. Type “\(recipe.name)” to run it.")
    }
}
