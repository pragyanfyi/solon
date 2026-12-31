import CryptoKit
import Foundation
import Synchronization

/// The user's ChatGPT account, connected with OpenAI's Sign in with ChatGPT for open-source
/// apps. Eligible requests then use their ChatGPT plan.
///
/// Each install registers its own client during the first sign-in, so there is no client
/// secret or shared client ID. See https://developers.openai.com/siwc/token-sharing-open-source
/// and `docs/adr/0008-connecting-ai-accounts.md`.
public actor ChatGPTAccount {
    public enum Status: Sendable, Equatable {
        /// The Keychain has not been read yet, or could not be.
        case notLoaded
        case signedOut
        /// Signed in, but the user did not allow Solon to use their plan.
        case planNotAllowed(email: String?)
        /// OpenAI no longer accepts this sign-in.
        case signInAgain(email: String?)
        case ready(email: String?)
    }

    /// Where the user sees and limits what Solon uses.
    public static let usageURL = URL(known: "https://chatgpt.com/settings/usage")

    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let planScope = "chatgpt.tokens.use.direct"
    static let scopes = "openid profile email offline_access resource.invoke \(planScope)"
    /// Only starts the first registration. OpenAI then issues the client ID that is saved.
    static let registrationClientID = "dynamic_agent_client"
    static let secretName = "chatgpt"

    /// Kept after signing out, so that signing in again does not register Solon twice.
    struct Registration: Codable, Equatable {
        var clientID: String
        var subject: String
        var email: String?
    }

    struct Tokens: Codable, Equatable {
        var access: String
        var refresh: String?
        var id: String
        var scopes: [String]
        var expiresAt: Date
    }

    /// Saved as one item, so that tokens never end up next to another account's client ID.
    struct Record: Codable, Equatable {
        /// Tells OpenAI which install this is. Random, and not a secret.
        var hostID: String
        var registration: Registration?
        var tokens: Tokens?
    }

    private let store: any SecretStore
    private let http: any HTTPClient
    private let now: @Sendable () -> Date
    private var record: Record?
    /// A client ID whose sign-in did not finish. The next attempt must reuse it.
    private var unfinishedClientID: String?
    private var refreshing: Task<Tokens, any Error>?
    /// The Keychain could not be written, so the saved tokens are out of date.
    private var hasUnsavedTokens = false
    private var isSignInRefused = false
    private nonisolated let current = Mutex<(status: Status, clientID: String?)>((.notLoaded, nil))

    public init(store: any SecretStore = KeychainStore()) {
        self.init(store: store, http: URLSessionHTTPClient(), now: { .now })
    }

    init(store: any SecretStore, http: any HTTPClient, now: @escaping @Sendable () -> Date) {
        self.store = store
        self.http = http
        self.now = now
    }

    /// The last known status. Never waits, so the panel can ask while the user types.
    public nonisolated var status: Status { current.withLock { $0.status } }

    /// Identifies the account Solon last signed in to, also while signed out.
    nonisolated var clientID: String? { current.withLock { $0.clientID } }

    public nonisolated var hasRegistration: Bool { clientID != nil }

    /// Reads the saved account, unless that was already done.
    public func load() throws {
        _ = try loadedRecord()
    }

    // MARK: Signing in

    /// Opens the browser, waits for the user to approve, and saves the account.
    ///
    /// - Parameter useAnotherAccount: registers again instead of signing in to the last account.
    public func signIn(
        useAnotherAccount: Bool = false, open: @Sendable (URL) async -> Void
    ) async throws {
        var record = try loadedRecord()
        // The host ID must exist before the first sign-in and never change.
        try save(record)
        let registration = useAnotherAccount ? nil : record.registration
        let knownClientID = registration?.clientID ?? (useAnotherAccount ? nil : unfinishedClientID)

        let receiver = try await LoopbackReceiver()
        defer { receiver.stop() }
        let attempt = Attempt(redirectURI: receiver.redirectURI)
        await open(
            Self.authorizationURL(
                attempt, hostID: record.hostID, clientID: knownClientID, registration: registration,
                idTokenHint: registration == nil ? nil : record.tokens?.id,
                askAgain: registration != nil
                    && !(record.tokens?.scopes.contains(Self.planScope) ?? true)
            ))

        let callback = try await Self.withTimeout(.seconds(600)) {
            try await receiver.callback(state: attempt.state)
        }
        do {
            let clientID = try Self.clientID(from: callback.parameters, known: knownClientID)
            if registration == nil { unfinishedClientID = clientID }
            guard let code = callback.parameters["code"], !code.isEmpty else {
                throw Self.signInFailed
            }
            let (tokens, claims) = try await exchange(code, clientID: clientID, attempt: attempt)
            if let registration, registration.subject != claims.subject {
                throw ModelError.failed(
                    reason: "That is a different ChatGPT account. Choose Use Another Account.")
            }
            try Task.checkCancellation()
            let replaced = record.registration?.clientID == clientID ? nil : record
            isSignInRefused = false
            record.registration = Registration(
                clientID: clientID, subject: claims.subject, email: claims.email)
            record.tokens = tokens
            try save(record)
            unfinishedClientID = nil
            callback.respond(
                title: "You’re signed in", message: "You can close this tab and return to Solon.")
            if let old = replaced?.tokens?.refresh, let clientID = replaced?.registration?.clientID
            {
                _ = await revoke(old, clientID: clientID)
            }
        } catch {
            callback.respond(
                title: "Sign-in did not finish", message: "Return to Solon to try again.")
            throw error
        }
    }

    /// Forgets the tokens. Returns false if OpenAI could not confirm that it ended the session.
    @discardableResult
    public func signOut() async throws -> Bool {
        var record = try loadedRecord()
        let token = record.tokens?.refresh
        // First, so that nothing uses the account while OpenAI is asked to end the session.
        record.tokens = nil
        isSignInRefused = false
        keep(record)
        try save(record)
        guard let token, let clientID = record.registration?.clientID else { return true }
        return await revoke(token, clientID: clientID)
    }

    // MARK: Using the account

    /// A valid access token, refreshed when it is about to expire.
    ///
    /// - Parameter rejected: a token the API refused, which must not be returned again.
    func accessToken(replacing rejected: String? = nil) async throws -> String {
        guard let tokens = try loadedRecord().tokens else {
            throw ModelError.signInNeeded(service: "ChatGPT")
        }
        guard tokens.scopes.contains(Self.planScope) else {
            throw ModelError.failed(
                reason: "Solon may not use your ChatGPT plan yet. Allow it in Settings → AI.")
        }
        guard !isSignInRefused else { throw ModelError.signInNeeded(service: "ChatGPT") }
        if hasUnsavedTokens, let record { try? save(record) }
        let isFresh = tokens.expiresAt.timeIntervalSince(now()) > 120
        if isFresh, tokens.access != rejected { return tokens.access }
        do {
            return try await refresh().access
        } catch
            where tokens.access != rejected && tokens.expiresAt > now()
            && self.record?.tokens == tokens
        {
            // A network problem while the old token still has a moment left.
            return tokens.access
        }
    }

    /// The API refuses even a new token. The tokens stay, because this may be temporary.
    func requireSignIn() {
        isSignInRefused = true
        if let record { keep(record) }
    }

    /// One refresh at a time: each refresh token works once.
    private func refresh() async throws -> Tokens {
        if let refreshing { return try await refreshing.value }
        let task = Task { try await performRefresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> Tokens {
        let record = try loadedRecord()
        guard let old = record.tokens, let token = old.refresh,
            let clientID = record.registration?.clientID
        else { throw ModelError.signInNeeded(service: "ChatGPT") }

        let (data, response) = try await http.data(
            for: Self.form(
                "\(Self.issuer)/api/accounts/oauth/token",
                [
                    "grant_type": "refresh_token", "client_id": clientID, "refresh_token": token,
                    "resource": Self.resource,
                ]))
        guard var latest = self.record, latest.tokens == old else {
            // The user signed out or in again meanwhile, so nobody will use the new token.
            if let reply = try? JSONDecoder().decode(TokenReply.self, from: data),
                let unused = reply.refresh_token
            {
                _ = await revoke(unused, clientID: clientID)
            }
            if let tokens = self.record?.tokens { return tokens }
            throw ModelError.signInNeeded(service: "ChatGPT")
        }
        if response.statusCode == 200,
            let reply = try? JSONDecoder().decode(TokenReply.self, from: data)
        {
            let tokens = Tokens(
                access: reply.access_token, refresh: reply.refresh_token ?? token,
                id: reply.id_token ?? old.id,
                scopes: reply.scope.map(Self.split) ?? old.scopes,
                expiresAt: now().addingTimeInterval(reply.expires_in))
            latest.tokens = tokens
            // The old refresh token is used up, so the new one must be kept even if the Keychain
            // cannot be written right now.
            keep(latest)
            hasUnsavedTokens = true
            try? save(latest)
            return tokens
        }
        if Self.unusableTokenCodes.contains(Self.errorCode(data) ?? "") {
            latest.tokens = nil
            try save(latest)
            throw ModelError.signInNeeded(service: "ChatGPT")
        }
        // Possibly temporary, so the user stays signed in.
        throw ModelError.failed(reason: "Solon could not renew your ChatGPT sign-in. Try again.")
    }

    private static let unusableTokenCodes: Set<String> = [
        "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
        "refresh_token_invalidated", "refresh_token_reused",
    ]

    // MARK: Requests

    /// Fresh random values for one sign-in, so that a stolen or replayed reply is useless.
    struct Attempt {
        var redirectURI: String
        var state = Data.random(32).base64URL
        var nonce = Data.random(32).base64URL
        var verifier = Data.random(48).base64URL
        var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).base64URL }
    }

    static func authorizationURL(
        _ attempt: Attempt, hostID: String, clientID: String?, registration: Registration?,
        idTokenHint: String?, askAgain: Bool
    ) -> URL {
        var values = [
            ("client_id", clientID ?? registrationClientID),
            ("ext_agent_host_id", hostID),
            ("response_type", "code"),
            ("redirect_uri", attempt.redirectURI),
            ("scope", scopes),
            ("resource", resource),
            ("state", attempt.state),
            ("nonce", attempt.nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", attempt.challenge),
        ]
        if clientID == nil { values.append(("agent_name_hint", "Solon")) }
        if let idTokenHint { values.append(("id_token_hint", idTokenHint)) }
        if let email = registration?.email { values.append(("login_hint", email)) }
        if askAgain { values.append(("prompt", "consent")) }
        return URL(known: "\(issuer)/api/accounts/authorize?\(encode(values))")
    }

    /// Checks the browser's reply, and returns the client ID to exchange the code with.
    static func clientID(from callback: [String: String], known: String?) throws -> String {
        if let issuer = callback["iss"], issuer != Self.issuer { throw signInFailed }
        if let error = callback["error"] {
            throw error == "access_denied"
                ? ModelError.failed(reason: "You did not allow Solon to use ChatGPT.")
                : signInFailed
        }
        let issued = callback["client_id"].flatMap { $0.isEmpty ? nil : $0 }
        if let known {
            guard issued == nil || issued == known else { throw signInFailed }
            return known
        }
        guard let issued, issued != registrationClientID else { throw signInFailed }
        return issued
    }

    private struct TokenReply: Decodable {
        var access_token: String
        var refresh_token: String?
        var id_token: String?
        var scope: String?
        var expires_in: Double
    }

    private func exchange(
        _ code: String, clientID: String, attempt: Attempt
    ) async throws -> (Tokens, IDTokenVerifier.Claims) {
        let (data, response) = try await http.data(
            for: Self.form(
                "\(Self.issuer)/api/accounts/oauth/token",
                [
                    "grant_type": "authorization_code", "client_id": clientID, "code": code,
                    "code_verifier": attempt.verifier, "redirect_uri": attempt.redirectURI,
                    "resource": Self.resource,
                ]))
        guard response.statusCode == 200,
            let reply = try? JSONDecoder().decode(TokenReply.self, from: data),
            let idToken = reply.id_token
        else { throw Self.signInFailed }

        let (keyData, _) = try await http.data(
            for: URLRequest(url: URL(known: "\(Self.issuer)/.well-known/jwks.json")))
        guard
            let keys = try? JSONDecoder().decode(IDTokenVerifier.KeySet.self, from: keyData),
            let claims = try? IDTokenVerifier(issuer: Self.issuer, now: now)
                .verify(idToken, keys: keys, audience: clientID, nonce: attempt.nonce)
        else { throw Self.signInFailed }
        let tokens = Tokens(
            access: reply.access_token, refresh: reply.refresh_token, id: idToken,
            scopes: Self.split(reply.scope ?? ""),
            expiresAt: now().addingTimeInterval(reply.expires_in))
        return (tokens, claims)
    }

    private func revoke(_ token: String, clientID: String) async -> Bool {
        let request = Self.form(
            "\(Self.issuer)/api/accounts/oauth/revoke",
            ["token": token, "token_type_hint": "refresh_token", "client_id": clientID])
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
            if let (_, response) = try? await http.data(for: request) {
                if response.statusCode == 200 { return true }
                if response.statusCode < 500 { return false }
            }
        }
        return false
    }

    private static let signInFailed = ModelError.failed(
        reason: "Signing in to ChatGPT did not finish. Try again.")

    private static func errorCode(_ data: Data) -> String? {
        // OAuth sends the code as a string, and the API as an object.
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return object?["error"] as? String
            ?? (object?["error"] as? [String: Any])?["code"] as? String
    }

    private static func split(_ scope: String) -> [String] {
        scope.split(separator: " ").map(String.init)
    }

    private static func form(_ url: String, _ values: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(known: url))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(encode(values.sorted { $0.key < $1.key }.map { ($0, $1) }).utf8)
        return request
    }

    private static func encode(_ values: [(String, String)]) -> String {
        // Stricter than URLComponents, which leaves "+" as it is and so turns it into a space.
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return values.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
    }

    private static func withTimeout<T: Sendable>(
        _ duration: Duration, _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: duration)
                throw ModelError.failed(reason: "Signing in took too long. Try again.")
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw CancellationError() }
            return value
        }
    }

    // MARK: Saving

    private func loadedRecord() throws -> Record {
        if let record { return record }
        let saved = try store.read(Self.secretName).flatMap {
            try? JSONDecoder().decode(Record.self, from: $0)
        }
        let record = saved ?? Record(hostID: "urn:uuid:\(UUID().uuidString.lowercased())")
        keep(record)
        return record
    }

    private func save(_ record: Record) throws {
        try store.write(try JSONEncoder().encode(record), for: Self.secretName)
        hasUnsavedTokens = false
        keep(record)
    }

    private func keep(_ record: Record) {
        self.record = record
        let email = record.registration?.email
        let status: Status =
            switch record.tokens {
            case nil: .signedOut
            case _? where isSignInRefused: .signInAgain(email: email)
            case let tokens? where tokens.scopes.contains(Self.planScope): .ready(email: email)
            case _?: .planNotAllowed(email: email)
            }
        current.withLock { $0 = (status, record.registration?.clientID) }
    }
}
