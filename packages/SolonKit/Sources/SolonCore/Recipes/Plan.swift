import Foundation

/// An ordered list of steps, made by a planner or saved in a recipe.
///
/// A plan is only data and may come from a model or another person. It must pass
/// `validated(with:)` before it can run.
public struct Plan: Sendable, Equatable {
    /// What has to be filled in each time the plan runs.
    public var inputs: [InputDefinition]
    public var steps: [PlanStep]

    public init(inputs: [InputDefinition] = [], steps: [PlanStep]) {
        self.inputs = inputs
        self.steps = steps
    }
}

/// One use of a capability: `{ "use": "app.open", "with": { "app": "Linear" } }`.
public struct PlanStep: Sendable, Equatable {
    /// Lets later steps refer to this step's result. A name keeps working when steps are
    /// added or reordered; a number would not.
    public var id: String?
    public var capability: CapabilityID
    public var inputs: [String: StepInput]

    public init(
        id: String? = nil, use capability: CapabilityID, with inputs: [String: StepInput] = [:]
    ) {
        self.id = id
        self.capability = capability
        self.inputs = inputs
    }
}

/// Where a step's input comes from.
///
/// In JSON a string is always literal text, and a reference is always an object with one
/// field: `{ "context": "selectedText" }`, `{ "input": "query" }` or `{ "step": "summary" }`.
/// There are no placeholders inside strings, so no text can be mistaken for a reference.
public enum StepInput: Sendable, Equatable, ExpressibleByStringLiteral {
    case literal(String)
    case context(ContextValue)
    /// An input of the recipe, by name.
    case recipeInput(String)
    /// The result of an earlier step, by its id.
    case step(String)

    public init(stringLiteral value: String) { self = .literal(value) }
}

/// The parts of the context snapshot a plan can use. The names are saved in recipes.
public enum ContextValue: String, Sendable, CaseIterable {
    case selectedText
    /// The file selected in Finder. There must be exactly one.
    case selectedFile
    case browserURL
    case frontmostApp

    public var type: ValueType {
        switch self {
        case .selectedText: .text
        case .selectedFile: .file
        case .browserURL: .url
        case .frontmostApp: .app
        }
    }
}
