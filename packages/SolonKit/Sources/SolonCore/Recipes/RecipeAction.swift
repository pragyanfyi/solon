/// Lists a recipe in the panel and runs it.
public struct RecipeAction: Action {
    public let id: ActionID
    public let title: String
    public var category: ActionCategory { .command }
    public let icon: ActionIcon = .symbol("bolt")
    /// The checked steps, for showing a preview.
    public let plan: ValidatedPlan

    private let inputs: [String: String]
    private let runner: PlanRunner

    /// Throws a `PlanError` if this version of Solon cannot run the recipe. Checking here means
    /// `risk` is known before the action is ever offered.
    ///
    /// - Parameter inputs: What the user filled in, by recipe input name. If a required one is
    ///   missing, running the action fails with a message that names it.
    public init(
        _ stored: StoredRecipe, capabilities: CapabilityRegistry, inputs: [String: String] = [:],
        runner: PlanRunner = PlanRunner()
    ) throws {
        id = ActionID("recipe.\(stored.id)")
        title = stored.recipe.name
        plan = try stored.recipe.plan.validated(with: capabilities)
        self.inputs = inputs
        self.runner = runner
    }

    public var risk: RiskLevel { plan.risk }

    public func preview(for invocation: ActionInvocation) -> ActionPreview {
        ActionPreview(title: title, steps: plan.summary)
    }

    /// Shows the result of the last step, or hides the panel if there is none.
    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        let result = try await runner.run(plan, inputs: inputs, context: invocation.context)
        return result.map { .text($0.text) } ?? .dismiss
    }
}
