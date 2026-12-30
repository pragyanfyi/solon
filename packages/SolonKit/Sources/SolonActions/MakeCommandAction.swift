import Foundation
import SolonCore
import SolonProviders

/// Makes a command from a description, such as "make a standup command that opens Notes".
///
/// The model only proposes steps. The user sees what they do and saves the command, or not.
public struct MakeCommandAction: Action {
    public let id: ActionID = "recipe.make"
    public let title = "Make a Command"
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
            return .review(
                ActionPreview(
                    title: proposal.name, steps: proposal.plan.summary, confirmTitle: "Save"),
                then: SaveCommandAction(recipe: proposal.recipe, save: save))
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
