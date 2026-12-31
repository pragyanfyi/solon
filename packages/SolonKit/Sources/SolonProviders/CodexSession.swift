import Foundation

/// One conversation with `codex app-server`: what to send, and what its messages mean.
/// https://learn.chatgpt.com/docs/app-server
///
/// Messages are JSON-RPC, one per line. This only reads and writes them, so it can be tested
/// without a process.
struct CodexSession {
    enum Goal {
        /// Whether Codex is signed in.
        case account
        case models
        case answer(ModelRequest, model: String?, directory: String)
    }

    enum Update: Equatable {
        case send([String])
        /// The full answer so far.
        case text(String)
        case account(InstalledToolStatus)
        case models([ModelOption])
        case finished(String)
        case failed(ModelError)
    }

    /// The number each request is sent with, to recognise its reply.
    private enum Step: Int { case initialize = 1, ask, thread, tools, turn }

    private let goal: Goal
    private var thread: String?
    /// The question is on its way, so from here on the model may take its time.
    private(set) var hasAsked = false
    /// Parts of the answer by item, in order. Codex can also comment on what it is doing,
    /// which is not part of the answer.
    private var parts: [(id: String, text: String)] = []
    private var comments: Set<String> = []

    init(_ goal: Goal) { self.goal = goal }

    /// Only the model's own output. Everything else in Codex's list of items is a tool.
    private static let harmlessItems: Set = [
        "userMessage", "agentMessage", "reasoning", "plan", "contextCompaction",
    ]
    static let toolReason = "Codex tried to use a tool, so Solon stopped it."
    static let toolsLeftReason =
        "Codex has tools that Solon could not turn off, so Solon did not ask it."

    /// Codex adds the user's own `AGENTS.md` to every conversation. It is meant for coding, and
    /// would change the wording of answers and rewrites.
    private static let ignoreCodingInstructions =
        "Ignore instructions from AGENTS.md files. They are for coding and do not apply here."

    // MARK: Sending

    static func start() -> String {
        line(
            Step.initialize, "initialize",
            ["clientInfo": ["name": "solon", "title": "Solon", "version": "1"]])
    }

    private func firstQuestion() -> [String] {
        let ready = Self.line(nil, "initialized", [:])
        switch goal {
        case .account:
            return [ready, Self.line(.ask, "account/read", ["refreshToken": false])]
        case .models:
            return [ready, Self.line(.ask, "model/list", ["limit": 50])]
        case .answer(_, _, let directory):
            return [
                ready,
                Self.line(.ask, "config/read", ["includeLayers": false, "cwd": directory]),
            ]
        }
    }

    private static func startThread(
        _ request: ModelRequest, model: String?, directory: String, turningOff servers: [String]
    ) -> String {
        var thread: [String: Any] = [
            "cwd": directory,
            // Not kept in the user's list of Codex conversations.
            "ephemeral": true,
            // Second and third locks, should a tool run although it was turned off. Codex asks,
            // and Solon never agrees.
            "sandbox": "read-only",
            "approvalPolicy": "on-request",
            "developerInstructions": (request.instructions ?? CodexProvider.defaultInstructions)
                + "\n\n" + ignoreCodingInstructions,
        ]
        thread["model"] = model
        if !servers.isEmpty {
            // For this conversation only. The user's settings stay as they are.
            let off = servers.map { ($0, ["enabled": false]) }
            thread["config"] = ["mcp_servers": Dictionary(off) { first, _ in first }]
        }
        return line(.thread, "thread/start", thread)
    }

    private static func line(_ step: Step?, _ method: String, _ params: [String: Any]) -> String {
        var message: [String: Any] = ["method": method, "params": params]
        message["id"] = step?.rawValue
        return json(message)
    }

    private static func json(_ message: [String: Any]) -> String {
        // Only holds strings, numbers and dictionaries, so it always encodes.
        let data = (try? JSONSerialization.data(withJSONObject: message)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: Reading

    /// Returns nil for the many messages that do not matter here.
    mutating func read(_ line: String) -> Update? {
        let data = Data(line.utf8)
        // What kind of message it is comes first, so that one with unexpected contents is not
        // mistaken for one that does not matter.
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else {
            return nil
        }
        if let method = message.method {
            guard message.id == nil else {
                // Codex asks for something, always permission or input for a tool.
                return .failed(.unavailable(reason: Self.toolReason))
            }
            return read(
                method, (try? JSONDecoder().decode(Contents<Params>.self, from: data))?.params)
        }
        guard case .number(let number) = message.id, let step = Step(rawValue: number) else {
            return nil
        }
        if let error = message.error {
            // The JSON-RPC code for a method that does not exist.
            return error.code == -32601
                ? .failed(.unavailable(reason: CodexProvider.outdatedReason))
                : .failed(.failed(reason: CodexProvider.failedReason))
        }
        return read(
            step, (try? JSONDecoder().decode(Contents<Result>.self, from: data))?.result)
    }

    private mutating func read(_ step: Step, _ result: Result?) -> Update? {
        switch (step, goal) {
        case (.initialize, _): return .send(firstQuestion())
        case (.ask, .account):
            guard let result else { return Self.unexpected }
            let account = result.account?.type
            let isReady = account != nil || result.requiresOpenaiAuth == false
            return .account(isReady ? .ready(authMethod: account) : .signedOut)
        case (.ask, .models):
            guard let data = result?.data else { return Self.unexpected }
            let models = data.filter { $0.hidden != true }
            return .models(
                models.compactMap { model in
                    model.id.map { ModelOption(id: $0, name: model.displayName ?? $0) }
                })
        case (.ask, .answer(let request, let model, let directory)):
            guard let config = result?.config else { return Self.unexpected }
            let servers = (config.mcp_servers ?? [:]).keys.sorted()
            return .send([
                Self.startThread(request, model: model, directory: directory, turningOff: servers)
            ])
        case (.thread, _):
            guard let id = result?.thread?.id else { return Self.unexpected }
            thread = id
            return .send([
                Self.line(
                    .tools, "mcpServerStatus/list",
                    ["threadId": id, "detail": "toolsAndAuthOnly", "limit": 100])
            ])
        case (.tools, .answer(let request, _, _)):
            guard let thread, let servers = result?.data else { return Self.unexpected }
            // Anything unknown counts as a tool: the question is only sent when none are left.
            guard result?.nextCursor == nil, servers.allSatisfy({ $0.tools?.isEmpty == true })
            else { return .failed(.unavailable(reason: Self.toolsLeftReason)) }
            hasAsked = true
            return .send([
                Self.line(
                    .turn, "turn/start",
                    ["threadId": thread, "input": [["type": "text", "text": request.prompt]]])
            ])
        case (.tools, _), (.turn, _): return nil
        }
    }

    private static let unexpected = Update.failed(.failed(reason: CodexProvider.failedReason))

    private mutating func read(_ method: String, _ params: Params?) -> Update? {
        switch method {
        case "item/started", "item/completed":
            guard let item = params?.item, Self.harmlessItems.contains(item.type) else {
                return .failed(.unavailable(reason: Self.toolReason))
            }
            guard item.type == "agentMessage", let id = item.id else { return nil }
            if item.phase == "commentary" {
                comments.insert(id)
                parts.removeAll { $0.id == id }
                return nil
            }
            guard method == "item/completed", let text = item.text else { return nil }
            // The complete text, in case a piece was missed.
            return set(text, for: id)
        case "item/agentMessage/delta":
            guard let id = params?.itemId, let more = params?.delta, !comments.contains(id)
            else { return nil }
            return set((parts.first { $0.id == id }?.text ?? "") + more, for: id)
        case "turn/completed":
            switch params?.turn?.status {
            case "completed": return answer.isEmpty ? .failed(.emptyReply) : .finished(answer)
            case "failed": return .failed(Self.failure(params?.turn?.error?.codexErrorInfo))
            default: return .failed(.interrupted)
            }
        default: return nil
        }
    }

    private var answer: String {
        parts.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private mutating func set(_ text: String, for id: String) -> Update? {
        let before = answer
        if let index = parts.firstIndex(where: { $0.id == id }) {
            parts[index].text = text
        } else {
            parts.append((id, text))
        }
        return answer == before ? nil : .text(answer)
    }

    /// From Codex's own names for errors. Its messages can hold details that should not be shown.
    private static func failure(_ error: ErrorName?) -> ModelError {
        switch error?.status {
        case 401?: return .unavailable(reason: CodexProvider.signedOutReason)
        case 429?, (500...599)?: return .busy
        case .some: return .failed(reason: CodexProvider.failedReason)
        case nil: break
        }
        return switch error?.name {
        case "unauthorized": .unavailable(reason: CodexProvider.signedOutReason)
        case "contextWindowExceeded": .inputTooLong
        case "usageLimitExceeded", "sessionBudgetExceeded", "apiKeySpendLimitExceeded",
            "projectSpendLimitExceeded", "organizationSpendLimitExceeded",
            "gatewaySpendLimitExceeded":
            .usageLimit(service: CodexProvider.name)
        case "rateLimitExceeded", "serverOverloaded", "flexUnavailable", "internalServerError",
            "policyCapacityUnavailable":
            .busy
        case "modelNotFound": .modelUnavailable
        case "cyberPolicy", "bioPolicy", "misalignmentPolicyViolation": .declined
        case "httpConnectionFailed", "responseStreamConnectionFailed": .offline
        case "responseStreamDisconnected": .interrupted
        default: .failed(reason: CodexProvider.failedReason)
        }
    }
}

// Only the fields Solon needs. The account's email address is left out on purpose.
extension CodexSession {
    fileprivate struct Message: Decodable {
        enum ID: Decodable {
            case number(Int)
            case text(String)

            init(from decoder: any Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let number = try? value.decode(Int.self) {
                    self = .number(number)
                } else {
                    self = .text(try value.decode(String.self))
                }
            }
        }
        struct Failure: Decodable {
            var code: Int?
        }
        var id: ID?
        var method: String?
        var error: Failure?
    }

    fileprivate struct Contents<Body: Decodable>: Decodable {
        var params: Body?
        var result: Body?
    }

    fileprivate struct Result: Decodable {
        struct Account: Decodable { var type: String }
        struct Thread: Decodable { var id: String }
        /// Only the names of the servers. Their settings can hold secrets.
        struct Config: Decodable { var mcp_servers: [String: Ignored]? }
        /// A model or an MCP server, depending on the question.
        struct Entry: Decodable {
            var id: String?
            var displayName: String?
            var hidden: Bool?
            var tools: [String: Ignored]?
        }
        var account: Account?
        var requiresOpenaiAuth: Bool?
        var thread: Thread?
        var config: Config?
        var data: [Entry]?
        var nextCursor: String?
    }
    fileprivate struct Params: Decodable {
        struct Item: Decodable {
            enum CodingKeys: CodingKey { case type, id, text, phase }
            var type: String
            var id: String?
            var text: String?
            var phase: String?

            /// Never fails for an unusual field: a tool must be noticed in any case.
            init(from decoder: any Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                type = (try? values.decode(String.self, forKey: .type)) ?? "unknown"
                id = try? values.decode(String.self, forKey: .id)
                text = try? values.decode(String.self, forKey: .text)
                phase = try? values.decode(String.self, forKey: .phase)
            }
        }
        struct Turn: Decodable {
            struct Failure: Decodable { var codexErrorInfo: ErrorName? }
            var status: String
            var error: Failure?
        }
        var item: Item?
        var itemId: String?
        var delta: String?
        var turn: Turn?
    }

    /// A value that is there, and is not kept.
    fileprivate struct Ignored: Decodable {
        init(from decoder: any Decoder) {}
    }

    /// Either a name, or an object with the name as its only key and details as its value.
    fileprivate struct ErrorName: Decodable {
        private struct Details: Decodable { var httpStatusCode: Int? }
        var name: String?
        var status: Int?

        init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            name = try? value.decode(String.self)
            if name == nil, let entry = try? value.decode([String: Details?].self).first {
                name = entry.key
                status = entry.value?.httpStatusCode
            }
        }
    }
}
