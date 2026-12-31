import Foundation

/// Claude through Anthropic's Messages API, with the user's own API key.
/// https://platform.claude.com/docs/en/api/messages
public struct ClaudeAPIProvider: APIKeyProvider {
    public let key: APIKey
    private let http: any HTTPClient
    private let chosenModel: @Sendable () -> String?

    static let base = "https://api.anthropic.com/v1"
    static let version = "2026-10-21"
    /// What Automatic means.
    static let defaultModel = "claude-opus-5-6"

    public init(
        store: any SecretStore = KeychainStore(), chosenModel: @escaping @Sendable () -> String?
    ) {
        self.init(store: store, http: URLSessionHTTPClient(), chosenModel: chosenModel)
    }

    init(
        store: any SecretStore, http: any HTTPClient, chosenModel: @escaping @Sendable () -> String?
    ) {
        key = APIKey(name: "claude-key", service: "Claude API", store: store)
        self.http = http
        self.chosenModel = chosenModel
    }

    public var id: String { "claude-key" }
    public var displayName: String { "Claude API" }

    // MARK: Models

    public func models() async throws -> [ModelOption] {
        try await models(with: try await key.value())
    }

    public func check(_ key: String) async throws {
        _ = try await models(with: key)
    }

    private func models(with key: String) async throws -> [ModelOption] {
        let request = Self.request("models?limit=100", key: key)
        let (data, response) = try await http.data(for: request)
        guard response.statusCode == 200 else {
            throw Self.failure(data, status: response.statusCode)
        }
        struct Reply: Decodable {
            struct Model: Decodable {
                var id: String
                var display_name: String?
            }
            var data: [Model]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ModelError.failed(reason: "Anthropic sent a list of models Solon cannot read.")
        }
        return reply.data.map { ModelOption(id: $0.id, name: $0.display_name ?? $0.id) }
    }

    // MARK: Answers

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        let model = chosenModel() ?? Self.defaultModel
        return AsyncThrowingStream { continuation in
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
            /// Covers thinking too, so a low limit could end an answer early.
            var max_tokens = 32_000
            var system: String?
            var messages: [Message]
            var stream = true
        }
        return try JSONEncoder().encode(
            Body(
                model: model, system: request.instructions,
                messages: [.init(content: request.prompt)]))
    }

    private func run(
        _ request: ModelRequest, model: String, yield: (String) -> Void
    ) async throws {
        var message = Self.request("messages", key: try await key.value())
        message.httpMethod = "POST"
        message.httpBody = try Self.body(request, model: model)
        message.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // A model can think for minutes before it writes anything.
        message.timeoutInterval = 600

        let (lines, response) = try await http.lines(for: message)
        guard response.statusCode == 200 else {
            var text = ""
            for try await line in lines where text.utf8.count < 65_536 { text += line }
            throw Self.failure(Data(text.utf8), status: response.statusCode)
        }

        var text = ""
        for try await line in lines {
            guard line.hasPrefix("data:") else { continue }
            guard
                let event = try? JSONDecoder().decode(
                    Event.self, from: Data(line.dropFirst(5).utf8))
            else {
                // Skipping it could leave words out of the answer without anyone noticing.
                throw ModelError.interrupted
            }
            switch event.type {
            case "content_block_delta" where event.delta?.type == "text_delta":
                text += event.delta?.text ?? ""
                yield(text)
            case "message_delta":
                switch event.delta?.stop_reason {
                case "refusal": throw ModelError.declined
                case "max_tokens": throw ModelError.interrupted
                case "model_context_window_exceeded": throw ModelError.inputTooLong
                default: break
                }
            case "message_stop":
                return
            case "error":
                throw Self.failure(event.error, status: nil)
            default: break
            }
        }
        try Task.checkCancellation()
        // Without the last event, the text may be only part of the answer.
        throw ModelError.interrupted
    }

    private struct Event: Decodable {
        struct Delta: Decodable {
            var type: String?
            var text: String?
            var stop_reason: String?
        }
        var type: String
        var delta: Delta?
        var error: Failure?
    }

    private struct Failure: Decodable {
        var type: String?
        var message: String?
    }

    private static func request(_ path: String, key: String) -> URLRequest {
        var request = URLRequest(url: URL(known: "\(base)/\(path)"))
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(version, forHTTPHeaderField: "anthropic-version")
        return request
    }

    // MARK: Errors

    private static func failure(_ data: Data, status: Int) -> ModelError {
        struct Reply: Decodable { var error: Failure? }
        return failure(
            (try? JSONDecoder().decode(Reply.self, from: data))?.error, status: status)
    }

    private static func failure(_ failure: Failure?, status: Int?) -> ModelError {
        switch failure?.type {
        case "invalid_request_error":
            // One type for many problems, so only the message tells these apart.
            let message = failure?.message?.lowercased() ?? ""
            if message.contains("prompt is too long") { return .inputTooLong }
            if message.contains("usage limits") || message.contains("credit balance") {
                return .usageLimit(service: "Claude API")
            }
        case "authentication_error": return .signInNeeded(service: "Claude API")
        case "billing_error": return .usageLimit(service: "Claude API")
        case "not_found_error": return .modelUnavailable
        case "request_too_large": return .inputTooLong
        case "rate_limit_error", "overloaded_error", "api_error", "timeout_error": return .busy
        case "permission_error":
            return .failed(reason: "Anthropic did not allow this request for your key.")
        default: break
        }
        switch status {
        case 401: return .signInNeeded(service: "Claude API")
        case 429: return .busy
        case let status? where status >= 500: return .busy
        default: return .failed(reason: "Claude could not answer. Try again.")
        }
    }
}
