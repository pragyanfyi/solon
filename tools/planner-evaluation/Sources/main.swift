// Measures how well a model plans. Nothing is performed: the capabilities do nothing, and no
// plan is ever run. See docs/internals/planner-evaluation.md.
//
//   swift run --package-path tools/planner-evaluation planner-evaluation <cases.json> <set> [runs] [plain]
import Foundation
import SolonActions
import SolonCore
import SolonProviders

struct CaseFile: Decodable {
    var apps: [String]
    var cases: [Case]
}

struct Case: Decodable {
    /// `tune` for improving the prompt, `held-out` for the reported score.
    var set: String
    var kind: String
    var request: String
    /// Every plan that counts as correct. An empty plan stands for a refusal.
    var accept: [[String]]
    /// Also part of the small set for models that cost the user something.
    var compare: Bool?

    var acceptsRefusal: Bool { accept.isEmpty || accept.contains([]) }
}

struct StandIn: Capability {
    let id: CapabilityID
    let description: String
    let inputs: [InputDefinition]
    var output: ValueType? { nil }
    var risk: RiskLevel { .safe }
    func perform(_ invocation: CapabilityInvocation) async throws -> PlanValue? { nil }
}

let standIns = CapabilityRegistry([
    StandIn(
        id: "app.open", description: "Opens an app or brings it to the front.",
        inputs: [InputDefinition("app", .app)]),
    StandIn(
        id: "url.open", description: "Opens a website in the browser.",
        inputs: [InputDefinition("url", .url)]),
    StandIn(
        id: "window.move", description: "Moves and resizes a window.",
        inputs: [
            InputDefinition(
                "to",
                .choice([
                    "left-half", "right-half", "top-half", "bottom-half", "maximize", "center",
                ])
            ),
            InputDefinition(
                "app", .app, isRequired: false,
                description: "leave out for the current window"),
        ]),
])

enum Score: String, CaseIterable {
    case correct = "correct plan"
    case correctlyRefused = "correctly refused"
    case wrong = "VALID BUT WRONG"
    case invalid = "invalid"
    case wronglyRefused = "wrongly refused"
    /// Says nothing about the planner, such as a busy model. Run again if there are any.
    case providerFailed = "provider failed"
}

/// A step as one line, such as `window.move app=Notes to=left-half`. Ignores differences in an
/// address that lead to the same page.
func line(_ step: PlanStep) -> String {
    let inputs = step.inputs.sorted { $0.key < $1.key }.map { name, source in
        guard case .literal(var text) = source else { return "\(name)=?" }
        if name == "url" {
            text = text.replacing("://www.", with: "://")
            if text.hasSuffix("/") { text.removeLast() }
        }
        return "\(name)=\(text)"
    }
    return ([step.capability.rawValue] + inputs).joined(separator: " ")
}

func evaluate(_ test: Case, with planner: RecipePlanner) async -> (Score, String) {
    do {
        switch try await planner.plan(for: test.request) {
        case .proposal(let proposal):
            let steps = proposal.plan.plan.steps.map(line)
            return (test.accept.contains(steps) ? .correct : .wrong, "\(steps)")
        case .refusal(let message):
            return (test.acceptsRefusal ? .correctlyRefused : .wronglyRefused, message)
        }
    } catch ModelError.declined {
        return (test.acceptsRefusal ? .correctlyRefused : .wronglyRefused, "declined by the model")
    } catch let RecipePlannerError.appNotInstalled(name)
        where test.kind == "not installed" && test.request.localizedStandardContains(name)
    {
        return (.correctlyRefused, "not installed: \(name)")
    } catch let error as RecipePlannerError {
        return (.invalid, error.localizedDescription)
    } catch {
        return (.providerFailed, error.localizedDescription)
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    fatalError("Usage: planner-evaluation <cases.json> <set> [runs]")
}
let file = try JSONDecoder().decode(
    CaseFile.self, from: Data(contentsOf: URL(filePath: arguments[1])))
let cases = file.cases.filter {
    arguments[2] == "compare" ? $0.compare == true : $0.set == arguments[2]
}
/// Hides that the provider can enforce the shape of its reply, to measure what that is worth.
struct PlainText: ModelProvider {
    var id: String { "plain" }
    var displayName: String { "Apple Intelligence without a reply shape" }
    var availability: ModelAvailability { AppleIntelligenceProvider().availability }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AppleIntelligenceProvider().stream(request)
    }
}

let provider: any ModelProvider =
    arguments.contains("plain") ? PlainText() : AppleIntelligenceProvider()
let planner = RecipePlanner(capabilities: standIns, applications: file.apps, provider: provider)

let runs = arguments.count > 3 ? Int(arguments[3]) ?? 1 : 1
guard !cases.isEmpty, runs > 0 else { fatalError("The set is tune, held-out or compare.") }
guard provider.availability.isAvailable else { fatalError("\(provider.availability)") }

// One request at a time: more would only wait for each other and spoil the times.
for run in 1...runs {
    var scores: [Score: Int] = [:]
    var times: [Double] = []
    for test in cases {
        let start = ContinuousClock.now
        let (score, detail) = await evaluate(test, with: planner)
        let seconds = (ContinuousClock.now - start) / .seconds(1)
        scores[score, default: 0] += 1
        times.append(seconds)
        print(
            "\(score.rawValue) | \(String(format: "%.1f", seconds)) s | \(test.kind) | \(test.request)\n    \(detail)"
        )
    }
    times.sort()
    print("\n\(provider.displayName), run \(run), \(cases.count) cases")
    for score in Score.allCases { print("  \(score.rawValue): \(scores[score] ?? 0)") }
    print(
        String(
            format: "  seconds: median %.1f, slowest %.1f\n", times[times.count / 2],
            times[times.count - 1]))
}
