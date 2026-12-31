import Foundation
import Testing

@testable import SolonCore

struct PlanValidationTests {
    private let registry = CapabilityRegistry.stub()

    private func expect(
        _ error: PlanError, inputs: [InputDefinition] = [], steps: [PlanStep],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(throws: error, sourceLocation: sourceLocation) {
            try Plan(inputs: inputs, steps: steps).validated(with: registry)
        }
    }

    @Test func acceptsEveryKindOfReference() throws {
        let plan = Plan(
            inputs: [InputDefinition("where", .app)],
            steps: [
                PlanStep(
                    id: "loud", use: "text.uppercase", with: ["text": .context(.selectedText)]),
                PlanStep(use: "text.uppercase", with: ["text": .step("loud")]),
                PlanStep(use: "app.open", with: ["app": .recipeInput("where")]),
                PlanStep(use: "app.open", with: ["app": "Linear"]),
            ])
        #expect(try plan.validated(with: registry).plan == plan)
    }

    @Test func riskIsThatOfTheRiskiestStep() throws {
        let open = PlanStep(use: "app.open", with: ["app": "Linear"])
        let move = PlanStep(use: "window.move", with: ["to": "left-half"])
        let delete = PlanStep(use: "file.delete", with: ["file": "/tmp/a"])
        #expect(try Plan(steps: [open]).validated(with: registry).risk == .safe)
        #expect(try Plan(steps: [move, open]).validated(with: registry).risk == .reversible)
        #expect(
            try Plan(steps: [open, delete, move]).validated(with: registry).risk == .destructive)
    }

    @Test func refusesNoStepsOrTooMany() {
        expect(.noSteps, steps: [])
        let step = PlanStep(use: "app.open", with: ["app": "Linear"])
        expect(
            .tooManySteps(limit: Plan.maximumSteps),
            steps: Array(repeating: step, count: Plan.maximumSteps + 1))
    }

    @Test func refusesUnknownCapabilities() {
        expect(
            .unknownCapability(step: 2, "shell.run"),
            steps: [
                PlanStep(use: "app.open", with: ["app": "Linear"]),
                PlanStep(use: "shell.run", with: ["command": "rm -rf /"]),
            ])
    }

    @Test func refusesMissingAndUnknownInputs() {
        expect(.missingInput(step: 1, name: "app"), steps: [PlanStep(use: "app.open")])
        expect(
            .unknownInput(step: 1, name: "path"),
            steps: [PlanStep(use: "app.open", with: ["app": "Linear", "path": "/tmp"])])
    }

    @Test func refusesMistypedLiterals() {
        expect(
            .invalidValue(step: 1, input: "url", expected: .url),
            steps: [PlanStep(use: "url.open", with: ["url": "not an address"])])
        expect(
            .invalidValue(step: 1, input: "to", expected: .choice(["left-half", "right-half"])),
            steps: [PlanStep(use: "window.move", with: ["to": "upwards"])])
    }

    @Test func refusesReferencesOfTheWrongType() {
        expect(
            .typeMismatch(step: 1, input: "url", expected: .url),
            steps: [PlanStep(use: "url.open", with: ["url": .context(.selectedText)])])
        expect(
            .typeMismatch(step: 2, input: "app", expected: .app),
            steps: [
                PlanStep(id: "a", use: "text.uppercase", with: ["text": "x"]),
                PlanStep(use: "app.open", with: ["app": .step("a")]),
            ])
    }

    @Test func refusesReferencesToStepsThatHaveNotRun() {
        let later = PlanStep(id: "b", use: "text.uppercase", with: ["text": "x"])
        expect(
            .laterStep(step: 1, id: "b"),
            steps: [PlanStep(use: "text.uppercase", with: ["text": .step("b")]), later])
        expect(
            .laterStep(step: 1, id: "a"),
            steps: [PlanStep(id: "a", use: "text.uppercase", with: ["text": .step("a")])])
        expect(
            .unknownStep(step: 1, id: "z"),
            steps: [PlanStep(use: "text.uppercase", with: ["text": .step("z")])])
    }

    @Test func refusesTheResultOfAStepWithoutOne() {
        expect(
            .noOutput(step: 2, id: "open"),
            steps: [
                PlanStep(id: "open", use: "app.open", with: ["app": "Linear"]),
                PlanStep(use: "text.uppercase", with: ["text": .step("open")]),
            ])
    }

    @Test func refusesDuplicateStepIDs() {
        let step = PlanStep(id: "a", use: "app.open", with: ["app": "Linear"])
        expect(.duplicateStepID("a"), steps: [step, step])
    }

    @Test func checksRecipeInputs() {
        let step = PlanStep(use: "app.open", with: ["app": .recipeInput("app")])
        expect(.unknownRecipeInput(step: 1, name: "app"), steps: [step])
        expect(
            .optionalRecipeInput(step: 1, input: "app", name: "app"),
            inputs: [InputDefinition("app", .app, isRequired: false)], steps: [step])
        expect(
            .invalidRecipeInput(name: "app"),
            inputs: [InputDefinition("app", .app), InputDefinition("app", .text)], steps: [step])
        expect(
            .invalidRecipeInput(name: "app"), inputs: [InputDefinition("app", .choice([]))],
            steps: [step])
    }

    @Test func messagesAreReadableEvenForHostileNames() throws {
        let name = String(repeating: "x", count: 10_000) + "\n"
        let error = PlanError.unknownCapability(step: 1, CapabilityID(name))
        #expect(error.localizedDescription.count < 200)
        let options = (1...10_000).map(String.init)
        let choice = PlanRunError.invalidInput(name: "a", expected: .choice(options))
        #expect(choice.localizedDescription.count < 200)
        #expect(
            PlanError.missingInput(step: 2, name: "app").localizedDescription
                == "Step 2 needs a value for “app”.")
    }
}
