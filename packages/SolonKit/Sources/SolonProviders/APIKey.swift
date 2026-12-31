import Foundation
import Synchronization

/// One API key the user pasted, kept in the Keychain.
public actor APIKey {
    public enum Status: Sendable, Equatable {
        /// The Keychain has not been read yet, or could not be.
        case notLoaded
        case missing
        case saved
    }

    private let name: String
    private let service: String
    private let store: any SecretStore
    private var key: String?
    private nonisolated let current = Mutex<Status>(.notLoaded)

    /// - Parameter service: who the key is for, such as "OpenAI".
    init(name: String, service: String, store: any SecretStore) {
        self.name = name
        self.service = service
        self.store = store
    }

    /// The last known status. Never waits.
    public nonisolated var status: Status { current.withLock { $0 } }

    public func load() throws {
        guard status == .notLoaded else { return }
        keep(try store.read(name).map { String(decoding: $0, as: UTF8.self) })
    }

    func value() throws -> String {
        try load()
        guard let key else { throw ModelError.signInNeeded(service: service) }
        return key
    }

    func save(_ key: String) throws {
        // Pressing Cancel while the service checks the key means not to keep it.
        try Task.checkCancellation()
        try store.write(Data(key.utf8), for: name)
        keep(key)
    }

    public func remove() throws {
        try store.delete(name)
        keep(nil)
    }

    private func keep(_ key: String?) {
        self.key = key
        current.withLock { $0 = key == nil ? .missing : .saved }
    }

    /// Pasted keys often come with spaces or a line break. Anything else that cannot be part of
    /// a header is refused.
    static func cleaned(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUsable = !key.isEmpty && key.utf8.allSatisfy { (0x21...0x7E).contains($0) }
        return isUsable ? key : nil
    }
}

/// A provider the user pays with their own API key.
public protocol APIKeyProvider: ModelProvider, ModelListing {
    var key: APIKey { get }
    /// Lists models with a key that is not saved yet, to find out whether it works.
    func check(_ key: String) async throws
}

extension APIKeyProvider {
    public var availability: ModelAvailability {
        switch key.status {
        // The first request loads it, and explains if the Keychain cannot be read.
        case .saved, .notLoaded: .available
        case .missing: .unavailable(reason: "Add your \(displayName) key in Settings → AI.")
        }
    }

    /// Saves a key, but only if the service accepts it.
    public func connect(_ text: String) async throws {
        guard let new = APIKey.cleaned(text) else {
            throw ModelError.failed(reason: "That does not look like an API key.")
        }
        do {
            try await check(new)
        } catch ModelError.signInNeeded {
            throw ModelError.failed(reason: "\(displayName) did not accept this key.")
        }
        try await key.save(new)
    }
}

/// OpenAI's models with the user's own API key.
public struct OpenAIKeyProvider: APIKeyProvider {
    public let key: APIKey
    private let http: any HTTPClient
    private let chosenModel: @Sendable () -> String?

    public init(
        store: any SecretStore = KeychainStore(), chosenModel: @escaping @Sendable () -> String?
    ) {
        self.init(store: store, http: URLSessionHTTPClient(), chosenModel: chosenModel)
    }

    init(
        store: any SecretStore, http: any HTTPClient, chosenModel: @escaping @Sendable () -> String?
    ) {
        key = APIKey(name: "openai-key", service: "OpenAI API", store: store)
        self.http = http
        self.chosenModel = chosenModel
    }

    public var id: String { "openai-key" }
    public var displayName: String { "OpenAI API" }

    /// What Automatic means. The API lists models by date, and the newest can be a costly one.
    static let defaultModel = "gpt-6.2-sol"

    private func client(_ value: @escaping @Sendable () async throws -> String)
        -> OpenAIResponsesClient
    {
        OpenAIResponsesClient(credential: .apiKey(value), http: http)
    }

    public func models() async throws -> [ModelOption] {
        try await client { try await key.value() }.models()
    }

    public func check(_ key: String) async throws {
        try await client { key }.checkKey()
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        client { try await key.value() }
            .stream(request, model: chosenModel() ?? Self.defaultModel)
    }
}

extension AIConnection {
    /// Where the user makes a key.
    public static let openAIKeyPage = URL(known: "https://platform.openai.com/api-keys")
    public static let claudeKeyPage = URL(known: "https://platform.claude.com/settings/keys")
}
