import Foundation

/// Runs the steps of a plan in order and stops at the first failure.
///
/// The steps are fixed before anything runs. Selected text, step results and other content
/// only ever become input values, and are never read as references or steps.
public struct PlanRunner: Sendable {
    private let selection: (any SelectionReading)?

    /// - Parameter selection: Reads the selected text in apps that do not report it. Without
    ///   it, only text already in the context snapshot is used.
    public init(selection: (any SelectionReading)? = nil) {
        self.selection = selection
    }

    /// Runs `plan` and returns the result of its last step, if it has one.
    ///
    /// The caller must have confirmed a destructive plan with the user first.
    ///
    /// - Parameter inputs: What the user filled in, by recipe input name. An empty string, as an
    ///   untouched text field gives, counts as not filled in.
    /// - Throws: `PlanRunError`, `CancellationError`, or `SelectionError` if the selected text
    ///   could not be read. Steps that already ran are not undone.
    @discardableResult
    public func run(
        _ plan: ValidatedPlan, inputs: [String: String] = [:], context: ContextSnapshot
    ) async throws -> PlanValue? {
        let recipeInputs = try Self.parse(inputs, for: plan.plan.inputs)
        try Task.checkCancellation()
        // Read before the first step, because a step may bring another app to the front. It
        // also means a missing value stops the plan before it has changed anything.
        let contextValues = try await read(plan.contextValues, from: context)

        var results: [String: PlanValue] = [:]
        var last: PlanValue?
        for (index, step) in plan.steps.enumerated() {
            try Task.checkCancellation()
            do {
                var values: [String: PlanValue] = [:]
                for (definition, source) in step.inputs {
                    let value: PlanValue? =
                        switch source {
                        case .literal(let text): .text(text)
                        case .context(let name): contextValues[name]
                        case .recipeInput(let name): recipeInputs[name]
                        case .step(let id): results[id]
                        }
                    guard let value else {
                        // Validation allows this only for an optional input.
                        guard !definition.isRequired else {
                            throw PlanValueError(input: definition)
                        }
                        continue
                    }
                    let converted =
                        if case .literal(let text) = source {
                            definition.type.value(from: text)
                        } else {
                            definition.type.converting(value)
                        }
                    guard let converted else { throw PlanValueError(input: definition) }
                    values[definition.name] = converted
                }
                last = try await step.capability.perform(
                    CapabilityInvocation(inputs: values, context: context))
                if let output = step.output {
                    guard let value = last.flatMap(output.converting) else {
                        throw PlanOutputError()
                    }
                    last = value
                } else {
                    last = nil
                }
            } catch {
                // Cancelled work often fails with its own error, such as `URLError.cancelled`.
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                throw PlanRunError.stepFailed(
                    step: index + 1, count: plan.steps.count, reason: error.localizedDescription)
            }
            if let id = step.id { results[id] = last }
        }
        return last
    }

    private static func parse(
        _ inputs: [String: String], for definitions: [InputDefinition]
    ) throws -> [String: PlanValue] {
        let known = Set(definitions.map(\.name))
        if let unknown = inputs.keys.filter({ !known.contains($0) }).min() {
            throw PlanRunError.unknownInput(name: unknown)
        }
        var values: [String: PlanValue] = [:]
        for definition in definitions {
            guard let text = inputs[definition.name], !text.isEmpty else {
                guard !definition.isRequired else {
                    throw PlanRunError.missingInput(name: definition.name)
                }
                continue
            }
            guard let value = definition.type.value(from: text) else {
                throw PlanRunError.invalidInput(name: definition.name, expected: definition.type)
            }
            values[definition.name] = value
        }
        return values
    }

    private func read(
        _ names: Set<ContextValue>, from context: ContextSnapshot
    ) async throws -> [ContextValue: PlanValue] {
        var values: [ContextValue: PlanValue] = [:]
        // The selected text comes last, because reading it may press ⌘C in the other app.
        for name in ContextValue.allCases.reversed() where names.contains(name) {
            switch name {
            case .selectedText:
                let text =
                    if let selection {
                        try await selection.selectedText(for: context)
                    } else {
                        context.selectedText ?? ""
                    }
                guard !text.isEmpty else { throw SelectionError.nothingSelected }
                values[name] = .text(text)
            case .selectedFile:
                guard context.finderSelection.count == 1 else { throw PlanRunError.needsOneFile }
                values[name] = .file(context.finderSelection[0])
            case .browserURL:
                // Checked now, because a browser can also show a local file.
                guard let url = context.browserURL, let page = name.type.converting(.url(url))
                else { throw PlanRunError.noBrowserPage }
                values[name] = page
            case .frontmostApp:
                guard let name = context.frontmostApp?.name,
                    let app = ValueType.app.value(from: name)
                else { throw PlanRunError.noFrontmostApp }
                values[.frontmostApp] = app
            }
        }
        return values
    }
}

extension ValidatedPlan {
    fileprivate var contextValues: Set<ContextValue> {
        Set(
            steps.flatMap(\.inputs).compactMap { input in
                if case .context(let value) = input.source { value } else { nil }
            })
    }
}

/// Why a valid plan stopped.
public enum PlanRunError: LocalizedError, Equatable {
    case missingInput(name: String)
    case unknownInput(name: String)
    case invalidInput(name: String, expected: ValueType)
    case needsOneFile
    case noBrowserPage
    case noFrontmostApp
    /// `step` counts from 1. The steps after it did not run.
    case stepFailed(step: Int, count: Int, reason: String)

    public var errorDescription: String? {
        switch self {
        case .missingInput(let name): "Fill in \(quoted(name)) first."
        case .unknownInput(let name): "There is no input called \(quoted(name))."
        case .invalidInput(let name, let expected):
            "\(quoted(name)) must be \(expected.userDescription)."
        case .needsOneFile: "Select one file in Finder first."
        case .noBrowserPage: "Open a web page in your browser first."
        case .noFrontmostApp: "Solon could not tell which app you were using."
        case .stepFailed(let step, let count, let reason):
            if step < count {
                "Step \(step) of \(count) failed, so the steps after it did not run: \(reason)"
            } else if count > 1 {
                "Step \(step) of \(count) failed: \(reason)"
            } else {
                reason
            }
        }
    }
}

/// A value from the context or an earlier step turned out not to fit the input.
private struct PlanValueError: LocalizedError {
    var input: InputDefinition
    var errorDescription: String? {
        "\(quoted(input.name)) must be \(input.type.userDescription)."
    }
}

/// A capability broke its promise about what it returns.
private struct PlanOutputError: LocalizedError {
    var errorDescription: String? { "It did not return the expected result." }
}
