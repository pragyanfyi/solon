import Testing

@testable import SolonCore

struct RecipeActionTests {
    private let log = CallLog()

    private func action(
        _ steps: [PlanStep], declaring definitions: [InputDefinition] = [],
        inputs: [String: String] = [:]
    ) throws -> RecipeAction {
        try RecipeAction(
            StoredRecipe(
                id: "standup",
                recipe: Recipe(name: "Standup", plan: Plan(inputs: definitions, steps: steps))),
            capabilities: .stub(log: log), inputs: inputs)
    }

    private let invocation = ActionInvocation(query: "standup", context: .empty)

    @Test func isFoundByNameAndRuns() async throws {
        let action = try action([PlanStep(use: "app.open", with: ["app": "Linear"])])
        #expect(ActionRegistry([action]).search("stand").map(\.id) == ["recipe.standup"])
        guard case .dismiss = try await action.perform(invocation) else {
            Issue.record("Expected the panel to hide")
            return
        }
        #expect(await log.calls.count == 1)
    }

    @Test func showsTheResultOfTheLastStep() async throws {
        let action = try action(
            [PlanStep(use: "text.uppercase", with: ["text": .recipeInput("word")])],
            declaring: [InputDefinition("word", .text)], inputs: ["word": "hi"])
        guard case .text("HI") = try await action.perform(invocation) else {
            Issue.record("Expected the result as text")
            return
        }
    }

    @Test func oneDestructiveStepMakesTheRecipeNeedConfirmation() throws {
        let action = try action([
            PlanStep(use: "app.open", with: ["app": "Linear"]),
            PlanStep(use: "file.delete", with: ["file": "/tmp/a"]),
        ])
        #expect(action.risk.requiresConfirmation)
    }

    @Test func aRecipeThatCannotRunIsNotOffered() {
        #expect(throws: PlanError.unknownCapability(step: 1, "shell.run")) {
            try action([PlanStep(use: "shell.run")])
        }
    }
}
