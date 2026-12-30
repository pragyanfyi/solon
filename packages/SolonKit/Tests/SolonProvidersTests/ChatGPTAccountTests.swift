import Foundation
import Synchronization
import Testing

@testable import SolonProviders

/// Signs in through the real local callback, with a browser and an OpenAI that are fakes.
struct ChatGPTAccountTests {
    private static let issuer = TestIssuer()
    private static let start = Date(timeIntervalSince1970: 2_000_000)

    /// What the fake OpenAI should do, and what it was asked.
    private final class World: Sendable {
        struct State {
            var now = ChatGPTAccountTests.start
            var nonce = ""
            var subject = "user"
            var scope = ChatGPTAccount.scopes
            var refreshes = 0
            var refreshReply: FakeHTTP.Reply?
            var revokeStatus = 200
            var authorizations: [[String: String]] = []
        }
        let state = Mutex(State())
        let store = MemoryStore()

        func reply(to request: URLRequest) -> FakeHTTP.Reply {
            state.withLock { state in
                switch request.url!.path {
                case "/.well-known/jwks.json": return (200, ChatGPTAccountTests.issuer.jwks)
                case "/api/accounts/oauth/revoke": return (state.revokeStatus, "")
                default: break
                }
                if request.form["grant_type"] == "refresh_token" {
                    state.refreshes += 1
                    if let reply = state.refreshReply { return reply }
                    return (
                        200,
                        #"{"access_token":"a\#(state.refreshes)","refresh_token":"r\#(state.refreshes)","expires_in":3600}"#
                    )
                }
                let token = ChatGPTAccountTests.issuer.token([
                    "iss": ChatGPTAccount.issuer, "sub": state.subject,
                    "aud": request.form["client_id"]!, "nonce": state.nonce,
                    "exp": state.now.timeIntervalSince1970 + 600, "email": "a@example.com",
                ])
                return (
                    200,
                    #"{"access_token":"a0","refresh_token":"r0","id_token":"\#(token)","expires_in":3600,"scope":"\#(state.scope)"}"#
                )
            }
        }

        func account() -> (ChatGPTAccount, FakeHTTP) {
            let http = FakeHTTP { [self] in reply(to: $0) }
            return (
                ChatGPTAccount(
                    store: store, http: http, now: { [self] in state.withLock { $0.now } }), http
            )
        }

        /// The user approves in the browser. Returns the page they end on.
        func approve(_ url: URL, change: ([String: String]) -> [String: String] = { $0 }) async {
            let query = Dictionary(
                uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!
                    .queryItems!.map { ($0.name, $0.value!) })
            state.withLock {
                $0.nonce = query["nonce"]!
                $0.authorizations.append(query)
            }
            let reply = change(["code": "c", "state": query["state"]!, "client_id": "oaiapp_1"])
            var callback = URLComponents(string: query["redirect_uri"]!)!
            callback.queryItems = reply.map { URLQueryItem(name: $0, value: $1) }
            let target = callback.url!
            Task { _ = try? await URLSession.shared.data(from: target) }
        }
    }

    private let world = World()

    @Test func firstSignInRegistersAndSavesTheAccount() async throws {
        let (account, http) = world.account()
        try await account.signIn { await world.approve($0) }
        #expect(account.status == .ready(email: "a@example.com"))
        #expect(try await account.accessToken() == "a0")

        let sent = world.state.withLock { $0.authorizations[0] }
        #expect(sent["client_id"] == "dynamic_agent_client")
        #expect(sent["agent_name_hint"] == "Solon")
        #expect(sent["ext_agent_host_id"]?.hasPrefix("urn:uuid:") == true)
        #expect(sent["redirect_uri"]?.hasPrefix("http://127.0.0.1:") == true)
        let exchange = try #require(http.requests.first).form
        #expect(exchange["client_id"] == "oaiapp_1")
        #expect(exchange["redirect_uri"] == sent["redirect_uri"])

        // After a restart.
        let (again, _) = world.account()
        #expect(again.status == .notLoaded)
        try await again.load()
        #expect(again.status == .ready(email: "a@example.com"))
    }

    @Test func signingInAgainReusesTheRegistration() async throws {
        let (account, http) = world.account()
        try await account.signIn { await world.approve($0) }
        #expect(try await account.signOut())
        #expect(account.status == .signedOut)
        #expect(http.requests.last?.form["token"] == "r0")
        await #expect(throws: ModelError.signInNeeded(service: "ChatGPT")) {
            try await account.accessToken()
        }

        // Returning sign-ins may leave out the client ID.
        try await account.signIn {
            await world.approve($0) { $0.filter { $0.key != "client_id" } }
        }
        let sent = world.state.withLock { $0.authorizations }
        #expect(sent[1]["client_id"] == "oaiapp_1")
        #expect(sent[1]["agent_name_hint"] == nil)
        #expect(sent[1]["ext_agent_host_id"] == sent[0]["ext_agent_host_id"])
        #expect(account.status == .ready(email: "a@example.com"))
    }

    @Test func anotherIdentityDoesNotReplaceTheAccount() async throws {
        let (account, _) = world.account()
        try await account.signIn { await world.approve($0) }
        world.state.withLock { $0.subject = "someone else" }
        await #expect(throws: ModelError.self) {
            try await account.signIn { await world.approve($0) }
        }
        #expect(try await account.accessToken() == "a0")
    }

    @Test(arguments: [
        ["error": "access_denied"], ["client_id": "dynamic_agent_client"], ["client_id": ""],
        ["code": ""], ["iss": "https://evil.example"],
    ])
    func badRepliesAreRefused(_ change: [String: String]) async {
        let (account, http) = world.account()
        await #expect(throws: ModelError.self) {
            try await account.signIn {
                await world.approve($0) { $0.merging(change) { $1 } }
            }
        }
        #expect(account.status == .signedOut)
        #expect(http.requests.isEmpty)
    }

    /// Any web page can call the local address.
    @Test func aCallbackWithTheWrongStateIsIgnored() async throws {
        let (account, _) = world.account()
        try await account.signIn { url in
            await world.approve(url) { $0.merging(["state": "guess"]) { $1 } }
            await world.approve(url)
        }
        #expect(account.status == .ready(email: "a@example.com"))
    }

    @Test func cancellingEndsTheSignIn() async {
        let (account, _) = world.account()
        let task = Task { try await account.signIn { _ in } }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(account.status == .signedOut)
    }

    @Test func signInWithoutPlanAccessIsNotUsed() async throws {
        world.state.withLock { $0.scope = "openid profile email" }
        let (account, _) = world.account()
        try await account.signIn { await world.approve($0) }
        #expect(account.status == .planNotAllowed(email: "a@example.com"))
        await #expect(throws: ModelError.self) { try await account.accessToken() }

        world.state.withLock { $0.scope = ChatGPTAccount.scopes }
        try await account.signIn { await world.approve($0) }
        #expect(world.state.withLock { $0.authorizations[1]["prompt"] } == "consent")
        #expect(account.status == .ready(email: "a@example.com"))
    }

    @Test func refreshesOnceForManyRequests() async throws {
        let (account, _) = world.account()
        try await account.signIn { await world.approve($0) }
        world.state.withLock { $0.now += 3590 }
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await account.accessToken() } }
            return try await group.reduce(into: Set()) { $0.insert($1) }
        }
        #expect(tokens == ["a1"])
        #expect(world.state.withLock { $0.refreshes } == 1)

        // The next refresh must use the new token.
        #expect(try await account.accessToken(replacing: "a1") == "a2")
    }

    @Test func onlyAnUnusableRefreshTokenSignsTheUserOut() async throws {
        let (account, _) = world.account()
        try await account.signIn { await world.approve($0) }
        world.state.withLock {
            $0.now += 7200
            $0.refreshReply = (503, "")
        }
        await #expect(throws: ModelError.self) { try await account.accessToken() }
        #expect(account.status == .ready(email: "a@example.com"))

        world.state.withLock { $0.refreshReply = (400, #"{"error":"invalid_grant"}"#) }
        await #expect(throws: ModelError.signInNeeded(service: "ChatGPT")) {
            try await account.accessToken()
        }
        #expect(account.status == .signedOut)
    }

    @Test func tokensSurviveAKeychainThatCannotBeWritten() async throws {
        let (account, _) = world.account()
        try await account.signIn { await world.approve($0) }
        world.state.withLock { $0.now += 7200 }
        world.store.isLocked.withLock { $0 = true }
        #expect(try await account.accessToken() == "a1")
        world.store.isLocked.withLock { $0 = false }
        #expect(try await account.accessToken() == "a1")

        let (again, _) = world.account()
        #expect(try await again.accessToken() == "a1")
    }

    @Test func aRefusedNewTokenAsksForSignIn() async throws {
        let (account, _) = world.account()
        try await account.signIn { await world.approve($0) }
        await account.requireSignIn()
        #expect(account.status == .signInAgain(email: "a@example.com"))
        await #expect(throws: ModelError.signInNeeded(service: "ChatGPT")) {
            try await account.accessToken()
        }
        try await account.signIn { await world.approve($0) }
        #expect(try await account.accessToken() == "a0")
    }

    @Test func anotherAccountRegistersAgainAndEndsTheOldSession() async throws {
        let (account, http) = world.account()
        try await account.signIn { await world.approve($0) }
        world.state.withLock { $0.subject = "someone else" }
        try await account.signIn(useAnotherAccount: true) {
            await world.approve($0) { $0.merging(["client_id": "oaiapp_2"]) { $1 } }
        }
        #expect(
            world.state.withLock { $0.authorizations[1]["client_id"] } == "dynamic_agent_client")
        #expect(account.clientID == "oaiapp_2")
        #expect(http.requests.last?.form["client_id"] == "oaiapp_1")
        #expect(http.requests.last?.form["token"] == "r0")
    }

    @Test func signOutSaysWhenOpenAIDidNotConfirm() async throws {
        let (account, _) = world.account()
        try await account.signIn { await world.approve($0) }
        world.state.withLock { $0.revokeStatus = 400 }
        #expect(try await account.signOut() == false)
        #expect(account.status == .signedOut)
    }
}
