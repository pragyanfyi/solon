import Foundation

/// Streams answers from OpenAI's Responses API, for both ChatGPT sign-in and API keys.
///
/// Requests use only fields that ChatGPT plan usage accepts, so both can share this code:
/// https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
struct OpenAIResponsesClient {
    /// Where the bearer token comes from.
    enum Credential: Sendable {
        case chatGPT(ChatGPTAccount)
        case apiKey(@Sendable () async throws -> String)

        var service: String {
            switch self {
            case .chatGPT: "ChatGPT"
            case .apiKey: "OpenAI API"
            }
        }
    }

    static let base = "https://api.openai.com/v1"

    var credential: Credential
    var http: any HTTPClient

    // MARK: Models

    /// The models this account can use, best first.
    func models() async throws -> [ModelOption] {
        let (data, response) = try await modelList()
        guard response.statusCode == 200 else { throw failure(data, status: response.statusCode) }
        return try Self.models(from: data)
    }

    /// Throws if OpenAI does not know the key. A key limited to some permissions may answer but
    /// not list models, which OpenAI refuses with 403.
    func checkKey() async throws {
        let (data, response) = try await modelList()
        guard [200, 403].contains(response.statusCode) else {
            throw failure(data, status: response.statusCode)
        }
    }

    private func modelList() async throws -> (Data, HTTPURLResponse) {
        try await authorized { token in
            var request = URLRequest(url: URL(known: "\(Self.base)/models"))
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await http.data(for: request)
            return (data, response)
        }
    }

    static func models(from data: Data) throws -> [ModelOption] {
        /// ChatGPT accounts get `models`, already chosen and sorted. API keys get `data`, which
        /// lists everything OpenAI offers.
        struct Reply: Decodable {
            struct Plan: Decodable {
                var slug: String
                var display_name: String?
                var visibility: String?
            }
            struct Key: Decodable {
                var id: String
                var created: Double?
            }
            var models: [Plan]?
            var data: [Key]?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ModelError.failed(reason: "OpenAI sent a list of models Solon cannot read.")
        }
        if let models = reply.models {
            return models.filter { $0.visibility == "list" }
                .map { ModelOption(id: $0.slug, name: $0.display_name ?? $0.slug) }
        }
        let special = [
            "audio", "realtime", "image", "transcribe", "tts", "search", "instruct", "codex",
        ]
        return (reply.data ?? [])
            .filter { model in
                model.id.hasPrefix("gpt-") && !special.contains { model.id.contains($0) }
                    // Dated copies, such as gpt-x-2026-01-31, only repeat the plain name.
                    && model.id.firstMatch(of: /-\d{4}(-\d{2}-\d{2})?$/) == nil
            }
            .sorted { ($0.created ?? 0, $1.id) > ($1.created ?? 0, $0.id) }
            .map { ModelOption(id: $0.id, name: $0.id) }
    }

    // MARK: Answers

    func stream(_ request: ModelRequest, model: String) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(request, model: model) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func body(_ request: ModelRequest, model: String) throws -> Data {
        struct Body: Encodable {
            struct Message: Encodable {
                var role = "user"
                var content: String
            }
            var model: String
            var instructions: String?
            var input: [Message]
            var store = false
            var stream = true
        }
        return try JSONEncoder().encode(
            Body(
                model: model, instructions: request.instructions,
                input: [.init(content: request.prompt)]))
    }

    private func run(
        _ request: ModelRequest, model: String, yield: (String) -> Void
    ) async throws {
        let body = try Self.body(request, model: model)
        let (lines, response) = try await authorized { token in
            var request = URLRequest(url: URL(known: "\(Self.base)/responses"))
            request.httpMethod = "POST"
            request.httpBody = body
            // A model can think for minutes before it writes anything.
            request.timeoutInterval = 600
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return try await http.lines(for: request)
        }
        guard response.statusCode == 200 else {
            var text = ""
            for try await line in lines where text.utf8.count < 65_536 { text += line }
            throw failure(Data(text.utf8), status: response.statusCode)
        }

        var text = ""
        for try await line in lines {
            // Each event is one line of JSON that repeats its own type.
            guard line.hasPrefix("data:") else { continue }
            guard
                let event = try? JSONDecoder().decode(
                    Event.self, from: Data(line.dropFirst(5).utf8))
            else {
                // Skipping it could leave words out of the answer without anyone noticing.
                throw ModelError.interrupted
            }
            switch event.type {
            case "response.output_text.delta":
                text += event.delta ?? ""
                yield(text)
            case "response.refusal.delta":
                throw ModelError.declined
            case "response.completed":
                return
            case "response.incomplete":
                throw ModelError.interrupted
            case "response.failed":
                throw failure(code: event.response?.error?.code, status: nil)
            case "error":
                throw failure(code: event.code ?? event.error?.code, status: nil)
            default: break
            }
        }
        try Task.checkCancellation()
        // Without the last event, the text may be only part of the answer.
        throw ModelError.interrupted
    }

    private struct Event: Decodable {
        struct Failure: Decodable { var code: String? }
        struct Response: Decodable { var error: Failure? }
        var type: String
        var delta: String?
        var code: String?
        var error: Failure?
        var response: Response?
    }

    /// Sends a request, and once more with a new token if ChatGPT refuses the saved one.
    private func authorized<T>(
        _ send: (String) async throws -> (T, HTTPURLResponse)
    ) async throws -> (T, HTTPURLResponse) {
        switch credential {
        case .apiKey(let key):
            return try await send(try await key())
        case .chatGPT(let account):
            let token = try await account.accessToken()
            let result = try await send(token)
            guard result.1.statusCode == 401 else { return result }
            let retried = try await send(try await account.accessToken(replacing: token))
            // Even a new token is refused, so only signing in again can help.
            if retried.1.statusCode == 401 { await account.requireSignIn() }
            return retried
        }
    }

    // MARK: Errors

    private func failure(_ data: Data, status: Int) -> ModelError {
        struct Reply: Decodable { var error: Event.Failure? }
        let code = (try? JSONDecoder().decode(Reply.self, from: data))?.error?.code
        return failure(code: code, status: status)
    }

    func failure(code: String?, status: Int?) -> ModelError {
        let service = credential.service
        switch code {
        case "subscription_sharing_usage_limit_exceeded", "insufficient_quota":
            return .usageLimit(service: service)
        case "subscription_sharing_user_not_eligible":
            return .failed(reason: "This ChatGPT account cannot be used in other apps.")
        case "subscription_sharing_unsupported_capability", "model_not_found":
            return .modelUnavailable
        case "context_length_exceeded": return .inputTooLong
        case "content_policy_violation": return .declined
        case "rate_limit_exceeded", "server_error": return .busy
        default: break
        }
        switch status {
        case 401: return .signInNeeded(service: service)
        case 403: return .failed(reason: "OpenAI did not allow this request for your account.")
        case 429: return .busy
        case let status? where status >= 500: return .busy
        default: return .failed(reason: "\(service) could not answer. Try again.")
        }
    }
}
