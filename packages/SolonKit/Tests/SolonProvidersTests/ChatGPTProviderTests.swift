import Foundation
import Synchronization
import Testing

@testable import SolonProviders

struct ChatGPTProviderTests {
    /// An account that is already signed in.
    private func account() throws -> ChatGPTAccount {
        let store = MemoryStore()
        let record = ChatGPTAccount.Record(
            hostID: "urn:uuid:1",
            registration: .init(clientID: "oaiapp_1", subject: "user"),
            tokens: .init(
                access: "a", refresh: "r", id: "i", scopes: [ChatGPTAccount.planScope],
                expiresAt: .distantFuture))
        try store.write(try JSONEncoder().encode(record), for: ChatGPTAccount.secretName)
        return ChatGPTAccount(store: store, http: FakeHTTP { _ in (500, "") }, now: { .now })
    }

    @Test func automaticFollowsTheListWhenAModelIsRetired() async throws {
        let models = Mutex(["old"])
        let http = FakeHTTP { request in
            if request.httpMethod == "GET" {
                let list = models.withLock { $0 }.map { #"{"slug":"\#($0)","visibility":"list"}"# }
                return (200, #"{"models":[\#(list.joined(separator: ","))]}"#)
            }
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            guard let model = models.withLock({ $0.first }), body.contains(#""\#(model)""#) else {
                return (404, #"{"error":{"code":"model_not_found"}}"#)
            }
            return (
                200,
                """
                data: {"type":"response.output_text.delta","delta":"\(model)"}
                data: {"type":"response.completed"}
                """
            )
        }
        let provider = ChatGPTProvider(account: try account(), http: http, chosenModel: { nil })
        func answer() async throws -> String {
            var answer = ""
            for try await text in provider.stream(ModelRequest(prompt: "Hi")) { answer = text }
            return answer
        }
        #expect(try await answer() == "old")
        models.withLock { $0 = ["new"] }
        #expect(try await answer() == "new")
    }

    @Test func aNewTokenThatIsRefusedTooNeedsANewSignIn() async throws {
        let account = try account()
        let client = OpenAIResponsesClient(
            credential: .chatGPT(account), http: FakeHTTP { _ in (401, "") })
        // The refresh fails here, which must not count as being signed out.
        await #expect(throws: ModelError.self) { try await client.models() }
        #expect(account.status == .ready(email: nil))
    }
}

struct LineSplitterTests {
    @Test func keepsSeparatorsThatBelongToTheText() {
        var splitter = LineSplitter()
        var lines = Data("data: a\u{2028}b\u{85}c\r\n\ndata: d".utf8).compactMap {
            splitter.add($0)
        }
        if let last = splitter.finish() { lines.append(last) }
        #expect(lines == ["data: a\u{2028}b\u{85}c", "", "data: d"])
    }
}
