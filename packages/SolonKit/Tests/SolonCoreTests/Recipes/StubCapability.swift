import Foundation

@testable import SolonCore

struct StubCapability: Capability {
    let id: CapabilityID
    var description = "Does something"
    var inputs: [InputDefinition] = []
    var output: ValueType?
    var risk: RiskLevel = .safe
    var work: @Sendable (CapabilityInvocation) async throws -> PlanValue? = { _ in nil }

    func perform(_ invocation: CapabilityInvocation) async throws -> PlanValue? {
        try await work(invocation)
    }
}

/// Records which capabilities ran and with what.
actor CallLog {
    struct Call: Equatable {
        var id: String
        var inputs: [String: PlanValue]
    }

    private(set) var calls: [Call] = []

    func add(_ id: String, _ inputs: [String: PlanValue]) {
        calls.append(Call(id: id, inputs: inputs))
    }
}

struct StubError: LocalizedError {
    var errorDescription: String? { "It broke." }
}

extension CapabilityRegistry {
    /// Capabilities shaped like the ones planned, which only record that they ran.
    static func stub(log: CallLog = CallLog()) -> CapabilityRegistry {
        CapabilityRegistry([
            StubCapability(id: "app.open", inputs: [InputDefinition("app", .app)]) {
                await log.add("app.open", $0.inputs)
                return nil
            },
            StubCapability(id: "url.open", inputs: [InputDefinition("url", .url)]) {
                await log.add("url.open", $0.inputs)
                return nil
            },
            StubCapability(
                id: "window.move",
                inputs: [
                    InputDefinition("app", .app, isRequired: false),
                    InputDefinition("to", .choice(["left-half", "right-half"])),
                ], risk: .reversible
            ) {
                await log.add("window.move", $0.inputs)
                return nil
            },
            StubCapability(
                id: "text.uppercase", inputs: [InputDefinition("text", .text)], output: .text
            ) {
                await log.add("text.uppercase", $0.inputs)
                return .text($0.inputs["text"]?.text.uppercased() ?? "")
            },
            StubCapability(
                id: "file.delete", inputs: [InputDefinition("file", .file)], risk: .destructive
            ) {
                await log.add("file.delete", $0.inputs)
                return nil
            },
            StubCapability(id: "test.fail") { _ in
                await log.add("test.fail", [:])
                throw StubError()
            },
        ])
    }
}
