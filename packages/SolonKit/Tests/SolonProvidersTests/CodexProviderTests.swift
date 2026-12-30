import Foundation
import Testing

@testable import SolonProviders

private let ready = #"{"id":1,"result":{"userAgent":"codex"}}"#
private let config = #"{"id":2,"result":{"config":{"model":null},"origins":{}}}"#
private let thread = #"{"id":3,"result":{"thread":{"id":"t1"}}}"#
private let noTools = #"{"id":4,"result":{"data":[],"nextCursor":null}}"#
private let turnStarted = #"{"id":5,"result":{"turn":{"id":"u1","status":"inProgress"}}}"#
private let done =
    #"{"method":"turn/completed","params":{"threadId":"t1","turn":{"id":"u1","status":"completed"}}}"#

private func delta(_ text: String, item: String = "m1") -> String {
    #"{"method":"item/agentMessage/delta","params":{"itemId":"\#(item)","delta":"\#(text)"}}"#
}

private func item(
    _ event: String, _ type: String, id: String = "m1", text: String = "", phase: String? = nil
) -> String {
    let phase = phase.map { #","phase":"\#($0)""# } ?? ""
    return #"{"method":"item/\#(event)","params":{"item":{"type":"\#(type)","id":"\#(id)","#
        + #""text":"\#(text)"\#(phase)}}}"#
}

private func failed(_ info: String) -> String {
    #"{"method":"turn/completed","params":{"turn":{"id":"u1","status":"failed","#
        + #""error":{"message":"secret detail","codexErrorInfo":\#(info)}}}}"#
}

private func object(_ line: String) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
}

struct CodexSessionTests {
    private func updates(
        _ lines: [String], goal: CodexSession.Goal? = nil
    ) -> [CodexSession.Update] {
        var session = CodexSession(
            goal ?? .answer(ModelRequest(prompt: "Hi"), model: nil, directory: "/empty"))
        return lines.compactMap { session.read($0) }
    }

    @Test func startsAThreadThatIsNotKeptAndCannotChangeAnything() throws {
        let goal = CodexSession.Goal.answer(
            ModelRequest(instructions: "Be brief", prompt: "Say \"hi\"\nnow"), model: "m",
            directory: "/empty")
        let servers =
            #"{"id":2,"result":{"config":{"mcp_servers":{"my.files":{"command":"x","#
            + #""env":{"TOKEN":"secret"}},"web":{"url":"y"}}},"origins":{}}}"#
        let sent = updates([ready, servers, thread, noTools], goal: goal)
        let lines = sent.flatMap { update -> [String] in
            if case .send(let lines) = update { lines } else { [] }
        }
        try #require(lines.count == 5)
        #expect(try object(lines[0])["method"] as? String == "initialized")
        #expect(try object(lines[0])["id"] == nil)
        #expect(try object(lines[1])["method"] as? String == "config/read")
        let start = try object(lines[2])
        let settings = try #require(start["params"] as? [String: Any])
        #expect(start["method"] as? String == "thread/start")
        #expect(settings["ephemeral"] as? Bool == true)
        #expect(settings["sandbox"] as? String == "read-only")
        #expect(settings["approvalPolicy"] as? String == "on-request")
        #expect(settings["cwd"] as? String == "/empty")
        #expect(settings["model"] as? String == "m")
        let instructions = try #require(settings["developerInstructions"] as? String)
        #expect(instructions.hasPrefix("Be brief\n"))

        // Every server of the user's own is off, whatever its name, and its settings stay out.
        let overrides = try #require(settings["config"] as? [String: [String: [String: Bool]]])
        #expect(
            overrides == [
                "mcp_servers": ["my.files": ["enabled": false], "web": ["enabled": false]]
            ])
        #expect(!lines[2].contains("secret"))

        // Then Solon checks that no tools are left, before it sends the question.
        #expect(try object(lines[3])["method"] as? String == "mcpServerStatus/list")

        // One message is one line, whatever the prompt holds.
        #expect(lines[4].filter { $0 == "\n" }.count == 1)
        let turn = try #require(object(lines[4])["params"] as? [String: Any])
        #expect(turn["threadId"] as? String == "t1")
        let input = try #require(turn["input"] as? [[String: String]])
        #expect(input == [["type": "text", "text": "Say \"hi\"\nnow"]])
    }

    @Test(arguments: [
        #"{"data":[{"name":"files","tools":{"write":{"name":"write"}}}],"nextCursor":null}"#,
        #"{"data":[{"name":"files"}],"nextCursor":null}"#,
        #"{"data":[],"nextCursor":"more"}"#,
    ])
    func doesNotAskWhenToolsMayBeLeft(result: String) {
        #expect(
            updates([thread, #"{"id":4,"result":\#(result)}"#]).last
                == .failed(.unavailable(reason: CodexSession.toolsLeftReason)))
    }

    @Test func aServerWithoutToolsIsFine() {
        let off = #"{"id":4,"result":{"data":[{"name":"files","tools":{}}],"nextCursor":null}}"#
        guard case .send = updates([thread, off]).last else {
            Issue.record("Expected the question to be sent")
            return
        }
    }

    @Test func eachUpdateIsTheFullTextSoFar() {
        #expect(
            updates([
                turnStarted, item("started", "userMessage", id: "u"), item("started", "reasoning"),
                item("started", "agentMessage"), delta("Hel"), delta("lo"),
                item("completed", "agentMessage", text: "Hello!"), done,
            ]) == [.text("Hel"), .text("Hello"), .text("Hello!"), .finished("Hello!")])
    }

    @Test func leavesOutCommentsOnTheWork() {
        #expect(
            updates([
                item("started", "agentMessage", id: "c", phase: "commentary"),
                delta("Let me think", item: "c"),
                item("completed", "agentMessage", id: "c", text: "Hm", phase: "commentary"),
                delta("Yes"), done,
            ]) == [.text("Yes"), .finished("Yes")])
    }

    @Test func anEmptyAnswerIsAFailure() {
        #expect(updates([done]) == [.failed(.emptyReply)])
    }

    @Test(arguments: [
        "commandExecution", "fileChange", "mcpToolCall", "webSearch", "dynamicToolCall",
        "imageView", "somethingNew",
    ])
    func stopsWhenAToolStarts(type: String) {
        #expect(
            updates([item("started", type)])
                == [.failed(.unavailable(reason: CodexSession.toolReason))])
    }

    @Test(arguments: [#""a-1""#, "7"])
    func neverApprovesARequest(id: String) {
        let request =
            #"{"id":\#(id),"method":"item/commandExecution/requestApproval","params":{}}"#
        #expect(updates([request]) == [.failed(.unavailable(reason: CodexSession.toolReason))])
    }

    @Test func ignoresWhatItDoesNotKnow() {
        #expect(
            updates([
                "not json", "[]", #"{"method":"thread/started","params":{"thread":{"id":"t"}}}"#,
                #"{"method":"thread/tokenUsage/updated","params":{"tokenUsage":{}}}"#,
                #"{"id":99,"result":{}}"#,
            ]).isEmpty)
    }

    @Test func mapsFailuresWithoutTheirRawText() {
        let cases: [(String, ModelError)] = [
            (#""usageLimitExceeded""#, .usageLimit(service: "Codex")),
            (#""contextWindowExceeded""#, .inputTooLong),
            (#""serverOverloaded""#, .busy),
            (#""unauthorized""#, .unavailable(reason: CodexProvider.signedOutReason)),
            (#""cyberPolicy""#, .declined),
            (#"{"httpConnectionFailed":{"httpStatusCode":null}}"#, .offline),
            (#"{"httpConnectionFailed":{"httpStatusCode":503}}"#, .busy),
            (
                #"{"responseStreamConnectionFailed":{"httpStatusCode":401}}"#,
                .unavailable(reason: CodexProvider.signedOutReason)
            ),
            (#""other""#, .failed(reason: CodexProvider.failedReason)),
            ("null", .failed(reason: CodexProvider.failedReason)),
        ]
        for (info, error) in cases {
            #expect(updates([failed(info)]) == [.failed(error)], "\(info)")
        }
        #expect(
            updates([#"{"id":2,"error":{"code":-32600,"message":"secret detail"}}"#])
                == [.failed(.failed(reason: CodexProvider.failedReason))])
        #expect(
            updates([#"{"id":4,"error":{"code":-32601,"message":"no such method"}}"#])
                == [.failed(.unavailable(reason: CodexProvider.outdatedReason))])
    }

    @Test(arguments: [2, 3, 4])
    func anUnreadableReplyIsAFailureAndNotAnEndlessWait(id: Int) {
        let reply = #"{"id":\#(id),"result":{"data":7,"thread":7,"config":7}}"#
        #expect(updates([reply]) == [.failed(.failed(reason: CodexProvider.failedReason))])
    }

    @Test func anUnreadableToolIsStillNoticed() {
        let reason = ModelError.unavailable(reason: CodexSession.toolReason)
        #expect(
            updates([#"{"method":"item/started","params":{"item":7}}"#]) == [.failed(reason)])
        #expect(updates([#"{"id":1,"method":"new","params":[]}"#]) == [.failed(reason)])
    }

    @Test func tellsWhetherTheUserIsSignedIn() {
        let cases: [(String, InstalledToolStatus)] = [
            (
                #"{"account":{"type":"chatgpt","email":"a@b.c"},"requiresOpenaiAuth":true}"#,
                .ready(authMethod: "chatgpt")
            ),
            (#"{"account":null,"requiresOpenaiAuth":true}"#, .signedOut),
            // Another service, set up in Codex's own settings.
            (#"{"account":null,"requiresOpenaiAuth":false}"#, .ready(authMethod: nil)),
        ]
        for (result, status) in cases {
            #expect(
                updates([#"{"id":2,"result":\#(result)}"#], goal: .account) == [.account(status)])
        }
    }

    @Test func listsTheModelsMeantToBeChosen() {
        let list =
            #"{"id":2,"result":{"data":[{"id":"a","displayName":"A","hidden":false},"#
            + #"{"id":"b","displayName":"B","hidden":true},{"id":"c"}]}}"#
        #expect(
            updates([list], goal: .models)
                == [.models([ModelOption(id: "a", name: "A"), ModelOption(id: "c", name: "c")])])
    }
}

/// The real process handling, with a script in place of Codex.
struct CodexProviderTests {
    private func provider(_ cli: FakeCLI, timeout: Duration = .seconds(15)) -> CodexProvider {
        CodexProvider(
            searchDirectories: [cli.directory], environment: ["PATH": "/usr/bin:/bin"],
            statusTimeout: timeout)
    }

    /// Answers each request in turn, like the real server, and then waits for more.
    private func conversation(_ replies: [String]) -> String {
        #"""
        echo $$ > "$HERE/pid"
        printf '%s\n' "$@" > "$HERE/arguments"
        pwd > "$HERE/directory"
        ls -A > "$HERE/files"
        read -r line; printf '%s\n' "$line" >> "$HERE/input"
        echo '\#(ready)'
        read -r line; printf '%s\n' "$line" >> "$HERE/input"
        read -r line; printf '%s\n' "$line" >> "$HERE/input"
        \#(replies.map { "echo '\($0)'" }.joined(separator: "\n"))
        while read -r line; do :; done
        """#
    }

    private func answer(_ provider: CodexProvider) async throws -> [String] {
        var updates: [String] = []
        for try await text in provider.stream(ModelRequest(prompt: "Hi")) { updates.append(text) }
        return updates
    }

    @Test func answersAndThenStopsCodex() async throws {
        let cli = try FakeCLI(
            conversation([config, thread, noTools, delta("He"), delta("y"), done]), name: "codex")
        defer { cli.remove() }
        #expect(try await answer(provider(cli)) == ["He", "Hey"])
        #expect(try await hasEnded(cli.processIdentifier()))

        // It ran in an empty folder that is gone again, with tools turned off.
        #expect(cli.read("files") == "")
        let directory = try #require(cli.read("directory")).dropLast()
        for _ in 0..<500 where FileManager.default.fileExists(atPath: String(directory)) {
            // The answer does not wait for this.
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: String(directory)))
        let arguments = try #require(cli.read("arguments")).split(separator: "\n")
        #expect(arguments.last == "app-server")
        #expect(arguments.contains("features.shell_tool=false"))
        #expect(arguments.contains("notify=[]"))
        #expect(arguments.contains(#"web_search="disabled""#))
        // Other processes can read a command line, so the question must not be on it.
        #expect(!arguments.contains("Hi"))
    }

    @Test func stopsCodexWhenItStartsATool() async throws {
        let cli = try FakeCLI(
            conversation([
                config, thread, noTools, delta("He"), item("started", "commandExecution"),
            ]), name: "codex")
        defer { cli.remove() }
        await #expect(throws: ModelError.unavailable(reason: CodexSession.toolReason)) {
            try await answer(provider(cli))
        }
        #expect(try await hasEnded(cli.processIdentifier()))
    }

    @Test func cancellingStopsCodex() async throws {
        let cli = try FakeCLI(conversation([config, thread]), name: "codex")
        defer { cli.remove() }
        let provider = provider(cli)
        let task = Task { try await answer(provider) }
        let pid = try await cli.processIdentifier()
        task.cancel()
        _ = await task.result
        #expect(try await hasEnded(pid))
    }

    @Test func readsTheSignIn() async throws {
        let cli = try FakeCLI(
            conversation([#"{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}"#]),
            name: "codex")
        defer { cli.remove() }
        #expect(try await provider(cli).status() == .signedOut)
        #expect(try #require(cli.read("input")).contains("read"))
    }

    @Test func aSilentCodexDoesNotHoldUpSettings() async throws {
        let cli = try FakeCLI("while read -r line; do :; done", name: "codex")
        defer { cli.remove() }
        await #expect(throws: ModelError.failed(reason: CodexProvider.failedReason)) {
            try await provider(cli, timeout: .milliseconds(200)).status()
        }
    }

    @Test func asksForAnUpdateWhenCodexIsTooOld() async throws {
        let cli = try FakeCLI(
            "echo \"error: unrecognized subcommand 'app-server'\" >&2; exit 2", name: "codex")
        defer { cli.remove() }
        await #expect(throws: ModelError.unavailable(reason: CodexProvider.outdatedReason)) {
            try await answer(provider(cli))
        }
    }

    @Test func isUnavailableWhenNotInstalled() async throws {
        let cli = try FakeCLI("exit 0")
        defer { cli.remove() }
        let provider = provider(cli)
        #expect(provider.availability == .unavailable(reason: CodexProvider.notInstalledReason))
        #expect(try await provider.status() == .notInstalled)
        await #expect(throws: ModelError.unavailable(reason: CodexProvider.notInstalledReason)) {
            try await answer(provider)
        }
    }
}
