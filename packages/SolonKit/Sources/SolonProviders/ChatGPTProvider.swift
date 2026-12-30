import Synchronization

/// OpenAI's models through the user's ChatGPT plan.
public final class ChatGPTProvider: ModelProvider, ModelListing {
    public let account: ChatGPTAccount
    private let client: OpenAIResponsesClient
    private let chosenModel: @Sendable () -> String?
    /// What Automatic means, and the account it was asked for.
    private let firstModel = Mutex<(model: String, account: String?)?>(nil)

    /// - Parameter chosenModel: the model the user picked, or nil for the account's first one.
    public convenience init(
        account: ChatGPTAccount, chosenModel: @escaping @Sendable () -> String?
    ) {
        self.init(account: account, http: URLSessionHTTPClient(), chosenModel: chosenModel)
    }

    init(
        account: ChatGPTAccount, http: any HTTPClient,
        chosenModel: @escaping @Sendable () -> String?
    ) {
        self.account = account
        self.chosenModel = chosenModel
        client = OpenAIResponsesClient(credential: .chatGPT(account), http: http)
    }

    public var id: String { "chatgpt" }
    public var displayName: String { "ChatGPT" }

    public var availability: ModelAvailability {
        switch account.status {
        // The first request loads it, and explains if the Keychain cannot be read.
        case .ready, .notLoaded: .available
        case .signedOut: .unavailable(reason: "Connect ChatGPT in Settings → AI.")
        case .signInAgain: .unavailable(reason: "Sign in to ChatGPT again in Settings → AI.")
        case .planNotAllowed:
            .unavailable(reason: "Allow Solon to use your ChatGPT plan in Settings → AI.")
        }
    }

    public func models() async throws -> [ModelOption] {
        let models = try await client.models()
        // OpenAI sorts the list, so its first model is what "Automatic" means.
        let account = account.clientID
        firstModel.withLock { $0 = models.first.map { ($0.id, account) } }
        return models
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let model = try await model()
                    do {
                        for try await text in client.stream(request, model: model) {
                            continuation.yield(text)
                        }
                    } catch ModelError.modelUnavailable where chosenModel() == nil {
                        // OpenAI retired it since Solon asked. Nothing was written yet.
                        firstModel.withLock { $0 = nil }
                        let newer = try await self.model()
                        guard newer != model else { throw ModelError.modelUnavailable }
                        for try await text in client.stream(request, model: newer) {
                            continuation.yield(text)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func model() async throws -> String {
        if let model = chosenModel() { return model }
        if let first = firstModel.withLock({ $0 }), first.account == account.clientID {
            return first.model
        }
        guard let model = try await models().first?.id else {
            throw ModelError.failed(reason: "Your ChatGPT account has no models Solon can use.")
        }
        return model
    }
}
