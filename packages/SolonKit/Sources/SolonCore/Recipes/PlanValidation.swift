import Foundation

/// A plan whose every step was checked. The runner accepts nothing else.
public struct ValidatedPlan: Sendable {
    /// A step together with the capability it was checked against, so that a later change to
    /// the registry cannot swap in a different one.
    struct Step {
        var id: String?
        var capability: any Capability
        var inputs: [(definition: InputDefinition, source: StepInput)]
        var output: ValueType?
    }

    /// The plan as written, for showing a preview.
    public let plan: Plan
    /// The risk of the riskiest step.
    public let risk: RiskLevel
    let steps: [Step]

    fileprivate init(plan: Plan, risk: RiskLevel, steps: [Step]) {
        self.plan = plan
        self.risk = risk
        self.steps = steps
    }
}

/// Why a plan cannot run. Steps are numbered from 1, as the user sees them.
public enum PlanError: LocalizedError, Equatable {
    case noSteps
    case tooManySteps(limit: Int)
    case invalidRecipeInput(name: String)
    case duplicateStepID(String)
    case unknownCapability(step: Int, CapabilityID)
    case missingInput(step: Int, name: String)
    case unknownInput(step: Int, name: String)
    case invalidValue(step: Int, input: String, expected: ValueType)
    /// A reference gives a different type of value than the input needs.
    case typeMismatch(step: Int, input: String, expected: ValueType)
    case unknownRecipeInput(step: Int, name: String)
    /// A required input is filled from a recipe input that may be left out.
    case optionalRecipeInput(step: Int, input: String, name: String)
    case unknownStep(step: Int, id: String)
    case laterStep(step: Int, id: String)
    case noOutput(step: Int, id: String)

    public var errorDescription: String? {
        switch self {
        case .noSteps: "There are no steps to run."
        case .tooManySteps(let limit):
            "There are too many steps. The most Solon can run is \(limit)."
        case .invalidRecipeInput(let name):
            "The recipe input \(quoted(name)) needs a name of its own, and choices if it is a list."
        case .duplicateStepID(let id):
            "More than one step is called \(quoted(id)). Give each step its own id."
        case .unknownCapability(let step, let id):
            "Step \(step) uses \(quoted(id.rawValue)), which this version of Solon cannot do."
        case .missingInput(let step, let name): "Step \(step) needs a value for \(quoted(name))."
        case .unknownInput(let step, let name):
            "Step \(step) has a value for \(quoted(name)), which it does not use."
        case .invalidValue(let step, let input, let expected),
            .typeMismatch(let step, let input, let expected):
            "In step \(step), \(quoted(input)) must be \(expected.userDescription)."
        case .unknownRecipeInput(let step, let name):
            "Step \(step) uses the recipe input \(quoted(name)), which does not exist."
        case .optionalRecipeInput(let step, let input, let name):
            "Step \(step) always needs \(quoted(input)), but the recipe input \(quoted(name)) is optional."
        case .unknownStep(let step, let id):
            "Step \(step) uses the result of \(quoted(id)), but no step is called that."
        case .laterStep(let step, let id):
            "Step \(step) uses the result of \(quoted(id)), which has not run by then."
        case .noOutput(let step, let id):
            "Step \(step) uses the result of \(quoted(id)), but that step has no result."
        }
    }
}

extension Plan {
    /// Far more than a person would write. Stops a runaway model or a hostile file.
    public static let maximumSteps = 100

    /// Checks every step against the capabilities Solon has. Throws the first `PlanError`.
    public func validated(with registry: CapabilityRegistry) throws -> ValidatedPlan {
        guard !steps.isEmpty else { throw PlanError.noSteps }
        guard steps.count <= Self.maximumSteps else {
            throw PlanError.tooManySteps(limit: Self.maximumSteps)
        }

        var scope = ReferenceScope()
        for input in inputs {
            guard !input.name.isEmpty, input.type != .choice([]), scope.inputs[input.name] == nil
            else { throw PlanError.invalidRecipeInput(name: input.name) }
            scope.inputs[input.name] = input
        }
        for id in steps.compactMap(\.id) {
            guard scope.stepIDs.insert(id).inserted else { throw PlanError.duplicateStepID(id) }
        }

        var checked: [ValidatedPlan.Step] = []
        for (index, step) in steps.enumerated() {
            let number = index + 1
            guard let capability = registry.capability(for: step.capability) else {
                throw PlanError.unknownCapability(step: number, step.capability)
            }
            let definitions = capability.inputs
            let known = Set(definitions.map(\.name))
            if let unknown = step.inputs.keys.filter({ !known.contains($0) }).min() {
                throw PlanError.unknownInput(step: number, name: unknown)
            }

            var sources: [(definition: InputDefinition, source: StepInput)] = []
            for definition in definitions {
                guard let source = step.inputs[definition.name] else {
                    guard !definition.isRequired else {
                        throw PlanError.missingInput(step: number, name: definition.name)
                    }
                    continue
                }
                try scope.check(source, for: definition, step: number)
                sources.append((definition, source))
            }

            let output = capability.output
            checked.append(
                ValidatedPlan.Step(
                    id: step.id, capability: capability, inputs: sources, output: output))
            // Added only now, so that a step can refer to earlier steps but not to itself.
            if let id = step.id { scope.finishedSteps[id] = .some(output) }
        }
        let risk = checked.map(\.capability.risk).max() ?? .destructive
        return ValidatedPlan(plan: self, risk: risk, steps: checked)
    }
}

/// What the steps of a plan can refer to at one point in the plan.
private struct ReferenceScope {
    var inputs: [String: InputDefinition] = [:]
    var stepIDs: Set<String> = []
    /// The output types of the steps checked so far. A step without output is stored as `nil`.
    var finishedSteps: [String: ValueType?] = [:]

    func check(_ source: StepInput, for definition: InputDefinition, step: Int) throws {
        let actual: ValueType
        switch source {
        case .literal(let text):
            guard definition.type.value(from: text) != nil else {
                throw PlanError.invalidValue(
                    step: step, input: definition.name, expected: definition.type)
            }
            return
        case .context(let value):
            actual = value.type
        case .recipeInput(let name):
            guard let input = inputs[name] else {
                throw PlanError.unknownRecipeInput(step: step, name: name)
            }
            guard input.isRequired || !definition.isRequired else {
                throw PlanError.optionalRecipeInput(
                    step: step, input: definition.name, name: name)
            }
            actual = input.type
        case .step(let id):
            guard stepIDs.contains(id) else { throw PlanError.unknownStep(step: step, id: id) }
            guard let output = finishedSteps[id] else {
                throw PlanError.laterStep(step: step, id: id)
            }
            guard let output else { throw PlanError.noOutput(step: step, id: id) }
            actual = output
        }
        guard definition.type.accepts(actual) else {
            throw PlanError.typeMismatch(
                step: step, input: definition.name, expected: definition.type)
        }
    }
}
