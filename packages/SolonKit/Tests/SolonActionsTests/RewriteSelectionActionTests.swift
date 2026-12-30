import SolonCore
import SolonProviders
import Synchronization
import Testing

@testable import SolonActions

private struct FixedSelection: SelectionReading {
    var text = "  Hello there.\n"
    func selectedText(for context: ContextSnapshot) async throws -> String { text }
}

private final class StubProvider: ModelProvider {
    let id = "stub"
    let displayName = "Stub"
    let availability: ModelAvailability
    let replies: [String]
    let requests = Mutex<[ModelRequest]>([])

    init(_ replies: [String], availability: ModelAvailability = .available) {
        self.replies = replies
        self.availability = availability
    }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        requests.withLock { $0.append(request) }
        return AsyncThrowingStream { continuation in
            for reply in replies { continuation.yield(reply) }
            continuation.finish()
        }
    }
}

struct RewriteSelectionActionTests {
    private func rewrite(
        _ provider: StubProvider, selection: FixedSelection = FixedSelection()
    ) async throws -> [String] {
        let action = RewriteSelectionAction(selection: selection, provider: provider)
        let result = try await action.perform(.init(query: "be brief", context: .empty))
        guard case .proposedReplacement(let stream) = result else {
            Issue.record("Expected a proposal, got \(result)")
            return []
        }
        var texts: [String] = []
        for try await text in stream { texts.append(text) }
        return texts
    }

    @Test func keepsTheWhitespaceAroundTheSelection() async throws {
        let texts = try await rewrite(StubProvider(["", "Hi", "Hi.\n"]))
        #expect(texts == ["  Hi\n", "  Hi.\n"])
    }

    @Test func sendsTheInstructionAfterTheText() async throws {
        let provider = StubProvider(["Hi."])
        _ = try await rewrite(provider)
        let prompt = try #require(provider.requests.withLock { $0.first?.prompt })
        let text = try #require(prompt.range(of: "<text>\nHello there.\n</text>"))
        let instruction = try #require(prompt.range(of: "Instruction: be brief"))
        #expect(text.upperBound < instruction.lowerBound)
    }

    @Test func saysWhyTheModelIsUnavailable() async {
        let provider = StubProvider([], availability: .unavailable(reason: "Turn it on."))
        await #expect(throws: ModelError.unavailable(reason: "Turn it on.")) {
            try await rewrite(provider)
        }
        #expect(provider.requests.withLock { $0.isEmpty })
    }

    @Test func anEmptyReplyIsAnError() async {
        await #expect(throws: ModelError.emptyReply) { try await rewrite(StubProvider([" "])) }
    }

    @Test func blankSelectionIsNotSent() async {
        await #expect(throws: SelectionError.nothingSelected) {
            try await rewrite(StubProvider(["x"]), selection: FixedSelection(text: " \n"))
        }
    }
}
