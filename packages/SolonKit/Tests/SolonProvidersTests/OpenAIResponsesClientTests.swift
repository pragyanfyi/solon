import Foundation
import Testing

@testable import SolonProviders

struct OpenAIResponsesClientTests {
    private func client(
        status: Int = 200, _ body: String
    ) -> (OpenAIResponsesClient, FakeHTTP) {
        let http = FakeHTTP { _ in (status, body) }
        return (OpenAIResponsesClient(credential: .apiKey { "sk-test" }, http: http), http)
    }

    private func answer(_ client: OpenAIResponsesClient) async throws -> [String] {
        var texts: [String] = []
        let request = ModelRequest(instructions: "Be brief", prompt: "Hi")
        for try await text in client.stream(request, model: "m") { texts.append(text) }
        return texts
    }

    @Test func streamsTheFullTextSoFar() async throws {
        let (client, http) = client(
            """
            event: response.created
            data: {"type":"response.created","response":{}}
            data: {"type":"response.output_text.delta","delta":"Hel"}
            data: {"type":"response.output_text.delta","delta":"lo"}
            data: {"type":"response.completed","response":{"error":null}}
            """)
        #expect(try await answer(client) == ["Hel", "Hello"])
        let request = try #require(http.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        // The ChatGPT preview refuses other fields.
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! NSDictionary
        #expect(
            body == [
                "model": "m", "instructions": "Be brief", "store": false, "stream": true,
                "input": [["role": "user", "content": "Hi"]],
            ] as NSDictionary)
    }

    @Test(arguments: [
        (#"{"type":"response.output_text.delta","delta":"Hel"}"#, ModelError.interrupted),
        (#"{"type":"response.incomplete"}"#, .interrupted),
        (#"{"type":"response.output_text.del"#, .interrupted),
        (#"{"type":"response.refusal.delta","delta":"No"}"#, .declined),
        (
            #"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#,
            .usageLimit(service: "OpenAI API")
        ),
        (#"{"type":"error","code":"context_length_exceeded"}"#, .inputTooLong),
    ])
    func unfinishedAnswersAreErrors(_ event: String, _ error: ModelError) async {
        await #expect(throws: error) { try await answer(client("data: \(event)").0) }
    }

    @Test(arguments: [
        (401, "", ModelError.signInNeeded(service: "OpenAI API")),
        (429, #"{"error":{"code":"insufficient_quota"}}"#, .usageLimit(service: "OpenAI API")),
        (429, #"{"error":{"code":"rate_limit_exceeded"}}"#, .busy),
        (503, #"{"detail":"secret internals"}"#, .busy),
    ])
    func httpErrorsAreExplained(_ status: Int, _ body: String, _ error: ModelError) async {
        await #expect(throws: error) { try await answer(client(status: status, body).0) }
    }

    @Test func planModelsKeepTheirOrder() throws {
        let models = try OpenAIResponsesClient.models(
            from: Data(
                #"{"models":[{"slug":"b","display_name":"B","visibility":"list"},{"slug":"x","visibility":"hide"},{"slug":"a","display_name":"A","visibility":"list"}]}"#
                    .utf8))
        #expect(models == [.init(id: "b", name: "B"), .init(id: "a", name: "A")])
    }

    @Test func keyModelsAreOnlyTheOnesThatWriteText() throws {
        let models = try OpenAIResponsesClient.models(
            from: Data(
                #"{"data":[{"id":"gpt-5","created":1},{"id":"gpt-6.2-sol","created":3},{"id":"gpt-6.2-sol-2026-09-01","created":3},{"id":"gpt-image-2","created":4},{"id":"whisper-1","created":5}]}"#
                    .utf8))
        #expect(models.map(\.id) == ["gpt-6.2-sol", "gpt-5"])
    }
}
