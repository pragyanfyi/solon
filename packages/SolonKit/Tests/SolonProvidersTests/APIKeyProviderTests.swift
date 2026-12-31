import Foundation
import Testing

@testable import SolonProviders

struct APIKeyProviderTests {
    private let store = MemoryStore()

    private func claude(status: Int = 200, _ body: String) -> (ClaudeAPIProvider, FakeHTTP) {
        let http = FakeHTTP { _ in (status, body) }
        return (ClaudeAPIProvider(store: store, http: http, chosenModel: { nil }), http)
    }

    private func answer(_ provider: any ModelProvider) async throws -> [String] {
        var texts: [String] = []
        let request = ModelRequest(instructions: "Be brief", prompt: "Hi")
        for try await text in provider.stream(request) { texts.append(text) }
        return texts
    }

    @Test func aKeyIsSavedOnlyIfTheServiceAcceptsIt() async throws {
        let (refusing, _) = claude(status: 401, #"{"error":{"type":"authentication_error"}}"#)
        await #expect(throws: ModelError.failed(reason: "Claude API did not accept this key.")) {
            try await refusing.connect("sk-bad")
        }
        #expect(store.read("claude-key") == nil)

        let (provider, http) = claude(#"{"data":[{"id":"m","display_name":"M"}]}"#)
        try await provider.key.load()
        #expect(!provider.availability.isAvailable)
        try await provider.connect("  sk-good\n")
        #expect(store.read("claude-key") == Data("sk-good".utf8))
        #expect(provider.availability.isAvailable)
        #expect(http.requests.last?.value(forHTTPHeaderField: "x-api-key") == "sk-good")
        #expect(try await provider.models() == [ModelOption(id: "m", name: "M")])

        try await provider.key.remove()
        #expect(store.read("claude-key") == nil)
        await #expect(throws: ModelError.signInNeeded(service: "Claude API")) {
            try await answer(provider)
        }
    }

    @Test(arguments: ["", " \n", "two words", "line\nbreak", "ключ"])
    func textThatIsNotAKeyIsNotSent(_ text: String) async {
        let (provider, http) = claude("")
        await #expect(throws: ModelError.self) { try await provider.connect(text) }
        #expect(http.requests.isEmpty)
    }

    @Test func claudeStreamsTheFullTextSoFar() async throws {
        store.items["claude-key"] = Data("k".utf8)
        let (provider, http) = claude(
            """
            event: message_start
            data: {"type":"message_start","message":{"id":"msg"}}
            data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Hm"}}
            data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hel"}}
            data: {"type":"ping"}
            data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"lo"}}
            data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":2}}
            data: {"type":"message_stop"}
            """)
        #expect(try await answer(provider) == ["Hel", "Hello"])
        let sent = try #require(http.requests.first?.httpBody)
        let body = try JSONSerialization.jsonObject(with: sent) as? [String: Any]
        #expect(body?["model"] as? String == "claude-opus-5-6")
        #expect(body?["system"] as? String == "Be brief")
    }

    @Test(arguments: [
        (#"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#, ModelError.declined),
        (#"{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#, .interrupted),
        (#"{"type":"error","error":{"type":"overloaded_error"}}"#, .busy),
        (#"{"type":"ping"}"#, .interrupted),
        (#"{"type":"content_blo"#, .interrupted),
    ])
    func unfinishedClaudeAnswersAreErrors(_ event: String, _ error: ModelError) async {
        store.items["claude-key"] = Data("k".utf8)
        await #expect(throws: error) { try await answer(claude("data: \(event)").0) }
    }

    @Test(arguments: [
        (402, "billing_error", ModelError.usageLimit(service: "Claude API")),
        (404, "not_found_error", .modelUnavailable),
        (413, "request_too_large", .inputTooLong),
        (529, "overloaded_error", .busy),
    ])
    func claudeErrorsAreExplained(_ status: Int, _ type: String, _ error: ModelError) async {
        store.items["claude-key"] = Data("k".utf8)
        await #expect(throws: error) {
            try await answer(claude(status: status, #"{"error":{"type":"\#(type)"}}"#).0)
        }
    }

    @Test(arguments: [
        ("prompt is too long: 1000001 tokens > 1000000 maximum", ModelError.inputTooLong),
        ("You have reached your specified API usage limits.", .usageLimit(service: "Claude API")),
        ("Your credit balance is too low.", .usageLimit(service: "Claude API")),
        ("secret detail", .failed(reason: "Claude could not answer. Try again.")),
    ])
    func claudeInvalidRequestsAreToldApart(_ message: String, _ error: ModelError) async {
        store.items["claude-key"] = Data("k".utf8)
        let body = #"{"error":{"type":"invalid_request_error","message":"\#(message)"}}"#
        await #expect(throws: error) { try await answer(claude(status: 400, body).0) }
    }

    @Test func anOpenAIKeyThatMayNotListModelsIsAccepted() async throws {
        let provider = OpenAIKeyProvider(
            store: store, http: FakeHTTP { _ in (403, "{}") }, chosenModel: { nil })
        try await provider.connect("sk-limited")
        #expect(provider.availability.isAvailable)
    }

    @Test func aCancelledKeyIsNotSaved() async {
        let (provider, _) = claude(#"{"data":[]}"#)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await provider.connect("sk-good")
        }
        _ = await task.result
        #expect(store.read("claude-key") == nil)
    }

    @Test func openAIUsesItsOwnKeyAndADefaultModel() async throws {
        store.items["openai-key"] = Data("sk-o".utf8)
        let http = FakeHTTP { _ in
            (
                200,
                """
                data: {"type":"response.output_text.delta","delta":"Hi"}
                data: {"type":"response.completed"}
                """
            )
        }
        let provider = OpenAIKeyProvider(store: store, http: http, chosenModel: { nil })
        #expect(try await answer(provider) == ["Hi"])
        let request = try #require(http.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-o")
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains(OpenAIKeyProvider.defaultModel))
    }
}
