extension ValidatedPlan {
    /// What each step does, in words for the user. Made from the steps themselves and never from
    /// what a model says about them.
    public var summary: [String] {
        steps.map { step in
            var inputs: [String: String] = [:]
            for (definition, source) in step.inputs {
                inputs[definition.name] = Self.words(for: source)
            }
            return step.capability.summary(of: inputs)
        }
    }

    private static func words(for source: StepInput) -> String {
        switch source {
        case .literal(let text): text
        case .context(.selectedText): "the selected text"
        case .context(.selectedFile): "the selected file"
        case .context(.browserURL): "the current web page"
        case .context(.frontmostApp): "the current app"
        case .recipeInput(let name): "‹\(name)›"
        case .step(let id): "the result of “\(id)”"
        }
    }
}
