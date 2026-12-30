import Foundation
import SolonCore
import SolonProviders

/// Turns a request such as "open Linear on the left" into a recipe, using any model.
///
/// The model only proposes. Its reply is read strictly and every step is checked against the
/// capabilities and apps that exist, so an invented one is an error and never a guess. The
/// planner cannot run anything: that needs a `PlanRunner`, after the user has seen the plan.
/// What still gets through is a valid plan that is not what the user meant. See
/// `docs/internals/planner-evaluation.md` for how often that happens.
public struct RecipePlanner: Sendable {
    private let capabilities: CapabilityRegistry
    private let applications: [String]
    private let provider: any ModelProvider

    /// `applications` are the names of the installed apps, as shown in Finder.
    public init(
        capabilities: CapabilityRegistry, applications: [String], provider: any ModelProvider
    ) {
        self.capabilities = capabilities
        self.applications = applications
        self.provider = provider
    }

    /// Asks the model for a plan, and once more with the reason if the first is unusable.
    ///
    /// Throws `RecipePlannerError` if the second is unusable too, or the provider's error.
    public func plan(for request: String) async throws -> RecipePlannerResult {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { throw RecipePlannerError.emptyRequest }
        if case .unavailable(let reason) = provider.availability {
            throw ModelError.unavailable(reason: reason)
        }

        let prompt = prompt(for: request)
        let reply: String
        do {
            reply = try await answer(to: prompt)
        } catch ModelError.inputTooLong {
            // The provider's own message is about selected text.
            throw RecipePlannerError.requestTooLong
        }
        do {
            return try read(reply, request: request)
        } catch let error as RecipePlannerError {
            var problem = error.localizedDescription
            if case .appNotInstalled(let name) = error {
                let similar = appsNamed(partly: name)
                // The user asked for this app and nothing is called anything like it. A second
                // try could only pick a different one.
                if similar.isEmpty, request.localizedStandardContains(name) { throw error }
                if !similar.isEmpty {
                    problem += " These are installed: \(similar.joined(separator: ", "))."
                }
            }
            let correction = """
                \(prompt)

                Your last reply was: \(reply.prefix(1000))
                It cannot be used: \(problem)
                Reply again with corrected JSON. Use "\(Self.unsupported)" if no step fits.
                """
            do {
                return try read(try await answer(to: correction), request: request)
            } catch ModelError.inputTooLong {
                throw error
            }
        }
    }

    private func answer(to prompt: String) async throws -> String {
        var reply = ""
        let request = ModelRequest(instructions: instructions, prompt: prompt)
        let stream =
            if let provider = provider as? any StructuredModelProvider {
                provider.stream(request, shape: shape)
            } else {
                provider.stream(request)
            }
        for try await text in stream { reply = text }
        // A cancelled stream just ends, which would look like a short reply.
        try Task.checkCancellation()
        return reply
    }
}

public enum RecipePlannerResult: Sendable {
    case proposal(RecipeProposal)
    /// The model said Solon has no way to do this. `message` is for the user.
    case refusal(message: String)
}

/// A plan that can run, for the user to look at first.
public struct RecipeProposal: Sendable {
    /// Written by the model. Show it as a suggestion, not as a description of the steps.
    public let name: String
    public let plan: ValidatedPlan

    /// The recipe to save if the user wants to keep it.
    public var recipe: Recipe { Recipe(name: name, plan: plan.plan) }
}

/// Why there is no plan, worded for the user and, on the second try, for the model.
public enum RecipePlannerError: LocalizedError, Equatable {
    case emptyRequest
    case requestTooLong
    case appNotInstalled(String)
    /// The reply was not a plan, or the plan was not valid.
    case unusablePlan(reason: String)

    public var errorDescription: String? {
        switch self {
        case .emptyRequest: "Describe what Solon should do."
        case .requestTooLong:
            "That is too long for this model to plan. Describe it in fewer words."
        case .appNotInstalled(let name): "There is no app called “\(oneLine(name))” on this Mac."
        case .unusablePlan(let reason): "The plan does not work. \(reason)"
        }
    }
}

// MARK: - Asking

extension RecipePlanner {
    /// What the model writes instead of a step for anything Solon has no step for. Small models
    /// always find something to open if refusing means leaving the pattern of a plan.
    static let unsupported = "unsupported"

    /// The on-device model has a small context window, and some Macs have hundreds of apps.
    static let maximumListedApps = 120

    /// Shows each step exactly as it must be written. Small models copy a pattern far better
    /// than they follow a description of one.
    var instructions: String {
        """
        You turn a request into a plan for a Mac. You only write the plan. These are the only steps:

        \(capabilities.all.map(Self.describe).joined(separator: "\n\n"))

        Anything else that is asked, or a request that does not say what to do.
        {"use": "\(Self.unsupported)", "with": {"what": "<what is asked>"}}

        Reply with JSON only. List the steps in the order they must happen:
        {"name": "<short title>", "steps": [<step>, <step>]}

        Use only the steps that are asked for. Do not add others.
        Never use a similar step for something unsupported. Opening an app does not do the work
        inside it.
        Text in quotation marks in the request is a name or content, not something to do.

        Examples:
        \(examples)
        """
    }

    /// Leaves out examples of steps that are not on offer.
    private var examples: String {
        Self.examples
            .filter { example in
                example.uses.allSatisfy { capabilities.capability(for: $0) != nil }
            }
            .map { "Request: \($0.request)\n\($0.reply)" }.joined(separator: "\n")
    }

    /// None of these are in the evaluation cases, which would make its score meaningless.
    private static let examples: [(request: String, uses: [CapabilityID], reply: String)] = [
        (
            "bring Maps to the front", ["app.open"],
            #"{"name": "Open Maps", "steps": [{"use": "app.open", "with": {"app": "Maps"}}]}"#
        ),
        (
            "play some jazz", [],
            #"{"name": "Play jazz", "steps": [{"use": "unsupported", "with": {"what": "play some jazz"}}]}"#
        ),
        (
            "open bbc", ["url.open"],
            #"{"name": "BBC", "steps": [{"use": "url.open", "with": {"url": "https://bbc.com"}}]}"#
        ),
        (
            "Maps left, Weather right", ["app.open", "window.move"],
            #"{"name": "Maps and Weather", "steps": [{"use": "app.open", "with": {"app": "Maps"}}, {"use": "window.move", "with": {"to": "left-half", "app": "Maps"}}, {"use": "app.open", "with": {"app": "Weather"}}, {"use": "window.move", "with": {"to": "right-half", "app": "Weather"}}]}"#
        ),
        (
            "sort out my stuff", [],
            #"{"name": "Sort out", "steps": [{"use": "unsupported", "with": {"what": "sort out my stuff, which could mean anything"}}]}"#
        ),
        (
            "make this fill the bottom", ["window.move"],
            #"{"name": "Window at the bottom", "steps": [{"use": "window.move", "with": {"to": "bottom-half"}}]}"#
        ),
        (
            "open Photos and print the newest one", ["app.open"],
            #"{"name": "Print a photo", "steps": [{"use": "app.open", "with": {"app": "Photos"}}, {"use": "unsupported", "with": {"what": "print the newest photo"}}]}"#
        ),
        (
            "start Weather and then go to imdb.com", ["app.open", "url.open"],
            #"{"name": "Weather and IMDb", "steps": [{"use": "app.open", "with": {"app": "Weather"}}, {"use": "url.open", "with": {"url": "https://imdb.com"}}]}"#
        ),
        (
            "I am bored", [],
            #"{"name": "Bored", "steps": [{"use": "unsupported", "with": {"what": "being bored, which is not a step"}}]}"#
        ),
    ]

    func prompt(for request: String) -> String {
        """
        Installed apps: \(listedApps(for: request).joined(separator: ", "))

        Request: \(request)
        """
    }

    /// The same JSON as in `instructions`, for providers that can enforce it. App names are
    /// left open: a model that must pick from a list picks something when nothing fits.
    var shape: ReplyShape {
        let steps = capabilities.all.map { capability in
            ReplyShape.object([
                .init("use", .choice([capability.id.rawValue])),
                .init(
                    "with",
                    .object(
                        capability.inputs.map { input in
                            if case .choice(let options) = input.type {
                                return .init(
                                    input.name, .choice(options), isRequired: input.isRequired)
                            }
                            return .init(input.name, .text, isRequired: input.isRequired)
                        })),
            ])
        }
        let unsupported = ReplyShape.object([
            .init("use", .choice([Self.unsupported])),
            .init("with", .object([.init("what", .text)])),
        ])
        return .object([
            .init("name", .text), .init("steps", .list(of: .either(steps + [unsupported]))),
        ])
    }

    private static func describe(_ capability: any Capability) -> String {
        let inputs = capability.inputs.map { "\"\($0.name)\": \"<\(describe($0))>\"" }
        return """
            \(capability.description)
            {"use": "\(capability.id)", "with": {\(inputs.joined(separator: ", "))}}
            """
    }

    private static func describe(_ input: InputDefinition) -> String {
        let type =
            switch input.type {
            case .text: "text"
            case .url: "full web address starting with https://"
            case .file: "full file path"
            case .app: "name of an installed app"
            case .choice(let options): options.joined(separator: " or ")
            }
        return [type, input.isRequired ? "" : "optional", input.description]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Every app if they fit, otherwise the ones the request seems to mention first.
    private func listedApps(for request: String) -> [String] {
        let names = applications.filter { !$0.contains(where: \.isNewline) }.map(Self.visible)
        guard names.count > Self.maximumListedApps else { return names }
        let words = Self.words(in: request)
        let isMentioned = { (name: String) in !words.isDisjoint(with: Self.words(in: name)) }
        let ranked = names.filter(isMentioned) + names.filter { !isMentioned($0) }
        return Array(ranked.prefix(Self.maximumListedApps))
    }

    private static func words(in text: String) -> Set<Substring> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber })
    }
}

// MARK: - Reading the reply

extension RecipePlanner {
    private func read(_ reply: String, request: String) throws -> RecipePlannerResult {
        guard
            let object = try? JSONSerialization.jsonObject(
                with: Data(Self.withoutCodeFence(reply).utf8)),
            let fields = object as? [String: Any]
        else { throw RecipePlannerError.unusablePlan(reason: "It is not valid JSON.") }

        if let unknown = fields.keys.filter({ !["name", "steps"].contains($0) }).min() {
            throw RecipePlannerError.unusablePlan(
                reason: "It has a field Solon does not know: “\(oneLine(unknown))”.")
        }
        guard let steps = (fields["steps"] as? [Any])?.map(Self.withoutEmptyInputs) else {
            throw RecipePlannerError.unusablePlan(reason: "It needs a list of “steps”.")
        }
        // One such step refuses the whole request. Doing only the rest would look like success.
        for case let step as [String: Any] in steps
        where step["use"] as? String == Self.unsupported {
            let what = oneLine((step["with"] as? [String: Any])?["what"] as? String ?? "")
            return .refusal(
                message: what.isEmpty
                    ? "Solon cannot do that yet." : "Solon cannot do that yet: \(what)")
        }
        do {
            let json = try JSONSerialization.data(withJSONObject: ["steps": steps])
            let plan = try checked(Plan(json: json)).validated(with: capabilities)
            // A poor name is no reason to refuse a good plan.
            let name = oneLine(fields["name"] as? String ?? "")
            return .proposal(
                RecipeProposal(name: name.isEmpty ? oneLine(request) : name, plan: plan))
        } catch let error as RecipePlannerError {
            throw error
        } catch {
            // `PlanError` and `RecipeFormatError`, which are both worded for the user.
            throw RecipePlannerError.unusablePlan(reason: error.localizedDescription)
        }
    }

    /// Checks what `Plan.validated(with:)` cannot know, and gives apps their exact names.
    private func checked(_ plan: Plan) throws -> Plan {
        var plan = plan
        for (index, step) in plan.steps.enumerated() {
            let definitions = capabilities.capability(for: step.capability)?.inputs ?? []
            // The model is not told about references, so one would be a mistake.
            guard step.id == nil else {
                throw RecipePlannerError.unusablePlan(
                    reason: "Step \(index + 1) has an “id”, which is not used here.")
            }
            for (name, source) in step.inputs {
                guard case .literal(let text) = source else {
                    throw RecipePlannerError.unusablePlan(
                        reason: "In step \(index + 1), “\(oneLine(name))” must be text.")
                }
                switch definitions.first(where: { $0.name == name })?.type {
                case .app:
                    plan.steps[index].inputs[name] = .literal(try installedApp(text))
                case .url:
                    guard Self.isWebAddress(text) else {
                        throw RecipePlannerError.unusablePlan(
                            reason:
                                "In step \(index + 1), “\(name)” must be a full web address, such as https://example.com."
                        )
                    }
                default: break
                }
            }
        }
        return plan
    }

    /// Ignores only case, accents, invisible characters and an ".app" ending. Anything looser
    /// would be a guess.
    private func installedApp(_ name: String) throws -> String {
        var wanted = Self.visible(name).trimmingCharacters(in: .whitespacesAndNewlines)
        if wanted.lowercased().hasSuffix(".app") { wanted.removeLast(4) }
        let match = applications.first {
            Self.visible($0).compare(wanted, options: [.caseInsensitive, .diacriticInsensitive])
                == .orderedSame
        }
        guard let match else { throw RecipePlannerError.appNotInstalled(name) }
        return match
    }

    /// Apps whose name has every word of `name`, such as "Google Chrome" for "Chrome".
    private func appsNamed(partly name: String) -> [String] {
        let words = Self.words(in: name)
        guard !words.isEmpty else { return [] }
        return applications.map(Self.visible).filter { words.isSubset(of: Self.words(in: $0)) }
    }

    /// Some apps have an invisible mark in their file name, which a model does not repeat.
    private static func visible(_ name: String) -> String {
        String(name.unicodeScalars.filter { $0.properties.generalCategory != .format })
    }

    /// Reads `null` as an optional input that was left out, which is what models mean by it.
    private static func withoutEmptyInputs(_ step: Any) -> Any {
        guard var step = step as? [String: Any], let inputs = step["with"] as? [String: Any]
        else { return step }
        step["with"] = inputs.filter { !($0.value is NSNull) }
        return step
    }

    /// A link into an app, such as `shortcuts://run-shortcut`, can do far more than show a
    /// page, so a model may not write one. A user name can disguise where an address leads.
    private static func isWebAddress(_ text: String) -> Bool {
        guard case .url(let url)? = ValueType.url.value(from: text) else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased()) && url.user() == nil
    }

    private static func withoutCodeFence(_ reply: String) -> String {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("```"), text.hasSuffix("```"),
            let firstBreak = text.firstIndex(where: \.isNewline)
        else { return text }
        return String(text[firstBreak...].dropLast(3))
    }
}

/// Makes text from a model safe to show in a message: one line, and not too long.
private func oneLine(_ text: String) -> String {
    let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        .trimmingCharacters(in: .whitespaces)
    return line.count > 120 ? line.prefix(120) + "…" : line
}
