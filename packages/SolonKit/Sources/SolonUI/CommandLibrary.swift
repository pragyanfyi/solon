import Foundation
import Observation
import SolonCore

/// The user's saved commands: the recipes on disk, and the actions they become.
@MainActor
@Observable
public final class CommandLibrary {
    public struct Command: Identifiable, Equatable {
        public let id: StoredRecipe.ID
        public let name: String
        /// What it does, one line for each step.
        public let steps: [String]
        public let hotkey: HotkeyCombination?
        /// Why it cannot run in this version of Solon.
        public let problem: String?
    }

    public private(set) var commands: [Command] = []
    /// Files in the folder that are not commands Solon can read.
    public private(set) var unreadable: [RecipeStore.Problem] = []
    /// Commands whose shortcut could not be registered. Set by the app.
    public var withoutHotkey: Set<StoredRecipe.ID> = []

    /// Ready to run, for the panel.
    @ObservationIgnored public private(set) var actions: [RecipeAction] = []
    /// Called after `actions` or a shortcut changed.
    @ObservationIgnored public var onChange: () -> Void = {}

    public let folder: URL
    private let store: RecipeStore
    private let capabilities: CapabilityRegistry
    private let runner: PlanRunner
    private var stored: [StoredRecipe] = []

    public init(folder: URL, capabilities: CapabilityRegistry, runner: PlanRunner = PlanRunner()) {
        self.folder = folder
        store = RecipeStore(directory: folder)
        self.capabilities = capabilities
        self.runner = runner
    }

    /// Reads the folder again, because the user can edit the files.
    public func load() async throws {
        let contents = try await store.load()
        stored = contents.recipes
        unreadable = contents.problems
        actions = []
        commands = stored.map { stored in
            var steps: [String] = []
            var problem: String?
            do {
                let action = try RecipeAction(stored, capabilities: capabilities, runner: runner)
                actions.append(action)
                steps = action.plan.summary
            } catch {
                problem = error.localizedDescription
            }
            return Command(
                id: stored.id, name: stored.recipe.name, steps: steps,
                hotkey: stored.recipe.hotkey, problem: problem)
        }
        onChange()
    }

    /// Why a command's shortcut does not work, or nil if it does.
    func hotkeyProblem(of command: Command) -> String? {
        guard let hotkey = command.hotkey, withoutHotkey.contains(command.id) else { return nil }
        // Two files can name the same shortcut, for example after copying one.
        if let other = commands.first(where: { $0.hotkey == hotkey && $0.id != command.id }) {
            return "\(hotkey.symbols) already runs “\(other.name)”."
        }
        return "\(hotkey.symbols) is not available. Solon or another app already uses it."
    }

    public func action(for id: StoredRecipe.ID) -> RecipeAction? {
        actions.first { $0.id == ActionID("recipe.\(id)") }
    }

    @discardableResult
    public func add(_ recipe: Recipe) async throws -> StoredRecipe.ID {
        let id = try await store.add(recipe).id
        try await load()
        return id
    }

    public func rename(_ id: StoredRecipe.ID, to name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        try await change(id) { $0.name = name }
    }

    /// A shortcut runs one command, so the command that had it before loses it.
    public func setHotkey(_ hotkey: HotkeyCombination?, for id: StoredRecipe.ID) async throws {
        if let hotkey {
            for other in stored where other.id != id && other.recipe.hotkey == hotkey {
                try await save(other) { $0.hotkey = nil }
            }
        }
        try await change(id) { $0.hotkey = hotkey }
    }

    public func remove(_ id: StoredRecipe.ID) async throws {
        try await store.remove(id)
        try await load()
    }

    private func change(_ id: StoredRecipe.ID, _ edit: (inout Recipe) -> Void) async throws {
        guard let found = stored.first(where: { $0.id == id }) else { return }
        try await save(found, edit)
        try await load()
    }

    private func save(_ recipe: StoredRecipe, _ edit: (inout Recipe) -> Void) async throws {
        var recipe = recipe
        edit(&recipe.recipe)
        try await store.save(recipe)
    }
}

extension Recipe {
    /// The first shortcut. Files can list several, but Settings edits only one.
    var hotkey: HotkeyCombination? {
        get {
            triggers.lazy.compactMap { if case .hotkey(let key) = $0 { key } else { nil } }.first
        }
        set {
            triggers.removeAll { if case .hotkey = $0 { true } else { false } }
            if let newValue { triggers.append(.hotkey(newValue)) }
        }
    }
}
