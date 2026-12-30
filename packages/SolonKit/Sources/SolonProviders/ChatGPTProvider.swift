import Synchronization

/// OpenAI's models through the user's ChatGPT plan.
public final class ChatGPTProvider: ModelProvider, ModelListing {
    public let account: ChatGPTAccount
    private let client: OpenAIResponsesClient
    private let chosenModel: @Sendable () -> String?
    private let firstModel = Mutex<String?>(nil)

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
        case .ready: .available
        case .signedOut: .unavailable(reason: "Connect ChatGPT in Settings → AI.")
        case .planNotAllowed:
            .unavailable(reason: "Allow Solon to use your ChatGPT plan in Settings → AI.")
        }
    }

    public func models() async throws -> [ModelOption] {
        let models = try await client.models()
        // OpenAI sorts the list, so its first model is what "Automatic" means.
        firstModel.withLock { $0 = models.first?.id }
        return models
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await text in client.stream(request, model: try await model()) {
                        continuation.yield(text)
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
        if let model = chosenModel() ?? firstModel.withLock({ $0 }) { return model }
        guard let model = try await models().first?.id else {
            throw ModelError.failed(reason: "Your ChatGPT account has no models Solon can use.")
        }
        return model
    }
}
