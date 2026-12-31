import Foundation

/// Builds the answer from the events `claude --output-format stream-json` prints, one per line.
struct ClaudeCodeReply {
    enum Update: Equatable {
        /// The full answer so far.
        case text(String)
        /// The complete answer.
        case finished(String)
        case failed(ModelError)
    }

    private let model: String?
    private var text = ""
    /// The part before the length limit, which later messages carry on from.
    private var settledText = ""
    private var errorCategory: String?
    private var isPlanLimitHit = false

    init(model: String?) {
        self.model = model
    }

    /// Returns nil for the many events that do not change the answer.
    mutating func read(_ line: String) -> Update? {
        let data = Data(line.utf8)
        guard let kind = Self.decode(Kind.self, data) else { return nil }
        switch kind.type {
        case "system" where kind.subtype == "init":
            // Off by our arguments, but an organization's managed settings could differ.
            guard let start = Self.decode(Start.self, data), start.tools.isEmpty,
                start.mcp_servers.isEmpty
            else {
                return .failed(
                    .unavailable(
                        reason: "Claude Code started with tools turned on, so Solon stopped it."))
            }
            return nil
        case "stream_event":
            guard let event = Self.decode(Stream.self, data)?.event else { return nil }
            return read(event)
        case "assistant":
            errorCategory = Self.decode(Message.self, data)?.error ?? errorCategory
            return nil
        case "rate_limit_event":
            let status = Self.decode(RateLimit.self, data)?.rate_limit_info.status
            isPlanLimitHit = status == "rejected"
            return nil
        case "result":
            guard let result = Self.decode(Result.self, data) else {
                return .failed(.failed(reason: ClaudeCodeProvider.failedReason))
            }
            return finish(result)
        default:
            return nil
        }
    }

    private mutating func read(_ event: Stream.Event) -> Update? {
        switch event.type {
        case "message_start":
            // Claude Code starts a message over when it retries or changes model.
            text = settledText
            return nil
        case "message_delta":
            if event.delta?.stop_reason == "max_tokens" { settledText = text }
            return nil
        case "content_block_delta":
            guard event.delta?.type == "text_delta", let more = event.delta?.text, !more.isEmpty
            else { return nil }
            text += more
            return .text(text)
        default:
            return nil
        }
    }

    private mutating func finish(_ result: Result) -> Update {
        if result.stop_reason == "refusal" { return .failed(.declined) }
        guard result.is_error == false else { return .failed(error(for: result)) }
        // Claude Code carries on after the length limit, but not forever.
        if result.stop_reason == "max_tokens" || (result.subtype ?? "success") != "success" {
            return .failed(.interrupted)
        }
        // The summary holds the last message in full. It differs from the streamed text if the
        // stream broke and Claude Code fetched that message in one piece.
        let last = result.result ?? ""
        let answer = text.hasSuffix(last) ? text : settledText + last
        return answer.isEmpty ? .failed(.emptyReply) : .finished(answer)
    }

    /// Matches on the documented categories first; the message only settles what they leave open.
    private func error(for result: Result) -> ModelError {
        let message = (result.result ?? "").lowercased()
        switch errorCategory {
        case "authentication_failed":
            return .unavailable(reason: ClaudeCodeProvider.signedOutReason)
        case "billing_error":
            return .usageLimit(service: ClaudeCodeProvider.name)
        case "rate_limit":
            // The same category covers short-lived throttling, which is worth retrying.
            let isPlanLimit =
                isPlanLimitHit || message.contains("hit your")
                || message.contains("limit reached")
            return isPlanLimit ? .usageLimit(service: ClaudeCodeProvider.name) : .busy
        case "overloaded":
            return .busy
        case "model_not_found":
            let name = model.map { " “\($0)”" } ?? ""
            return .unavailable(
                reason: "Claude Code cannot use the model\(name). Choose another model.")
        default:
            if message.contains("prompt is too long") { return .inputTooLong }
            if result.api_error_status == 529 { return .busy }
            return .failed(reason: ClaudeCodeProvider.failedReason)
        }
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, _ data: Data) -> Value? {
        try? JSONDecoder().decode(type, from: data)
    }
}

// Only the fields Solon needs, named as in the CLI's JSON.
// swift-format-ignore: AlwaysUseLowerCamelCase
extension ClaudeCodeReply {
    private struct Kind: Decodable {
        var type: String
        var subtype: String?
    }

    private struct Start: Decodable {
        struct Server: Decodable {}
        var tools: [String]
        var mcp_servers: [Server]
    }

    fileprivate struct Stream: Decodable {
        struct Event: Decodable {
            var type: String
            var delta: Delta?
        }
        struct Delta: Decodable {
            var type: String?
            var text: String?
            var stop_reason: String?
        }
        var event: Event
    }

    private struct Message: Decodable {
        var error: String?
    }

    private struct RateLimit: Decodable {
        struct Info: Decodable { var status: String }
        var rate_limit_info: Info
    }

    fileprivate struct Result: Decodable {
        var subtype: String?
        var is_error: Bool
        var result: String?
        var stop_reason: String?
        var api_error_status: Int?
    }
}
