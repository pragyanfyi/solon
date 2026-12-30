import Foundation
import Testing

@testable import SolonProviders

private let start =
    #"{"type":"system","subtype":"init","tools":[],"mcp_servers":[],"model":"m"}"#
private let messageStart = #"{"type":"stream_event","event":{"type":"message_start"}}"#
private let success = result("Hi")

private func result(_ text: String) -> String {
    #"{"type":"result","subtype":"success","is_error":false,"result":"\#(text)"}"#
}

private func delta(_ text: String) -> String {
    #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"#
        + #""delta":{"type":"text_delta","text":"\#(text)"}}}"#
}

private func stop(_ reason: String) -> String {
    #"{"type":"stream_event","event":{"type":"message_delta","delta":{"stop_reason":"\#(reason)"}}}"#
}

private func failure(_ category: String, _ message: String = "secret detail") -> [String] {
    [
        #"{"type":"assistant","error":"\#(category)","message":{"content":[]}}"#,
        #"{"type":"result","subtype":"success","is_error":true,"result":"\#(message)"}"#,
    ]
}

struct ClaudeCodeReplyTests {
    private func updates(_ lines: [String]) -> [ClaudeCodeReply.Update] {
        var reply = ClaudeCodeReply(model: "sonnet")
        return lines.compactMap { reply.read($0) }
    }

    @Test func eachUpdateIsTheFullTextSoFar() {
        #expect(
            updates([
                start, messageStart, delta("Hel"), delta("lo"), stop("end_turn"), result("Hello"),
            ])
                == [.text("Hel"), .text("Hello"), .finished("Hello")])
    }

    @Test func ignoresThinkingAndUnknownLines() {
        let thinking =
            #"{"type":"stream_event","event":{"type":"content_block_delta","#
            + #""delta":{"type":"thinking_delta","thinking":"hm"}}}"#
        #expect(updates(["not json", #"{"type":"new"}"#, thinking]).isEmpty)
    }

    @Test func usesTheSummaryWhenNothingWasStreamed() {
        #expect(updates([start, success]) == [.finished("Hi")])
    }

    @Test func startsOverWhenTheReplyIsRetried() {
        #expect(
            updates([messageStart, delta("Bro"), messageStart, delta("Good")])
                == [.text("Bro"), .text("Good")])
    }

    @Test func carriesOnAfterTheLengthLimit() {
        #expect(
            updates([
                messageStart, delta("One "), stop("max_tokens"),
                messageStart, delta("tw"),
                messageStart, delta("two"), result("two"),
            ]) == [.text("One "), .text("One tw"), .text("One two"), .finished("One two")])
    }

    @Test func prefersTheSummaryWhenTheStreamBroke() {
        #expect(
            updates([messageStart, delta("Bro"), result("Broken no more")])
                == [.text("Bro"), .finished("Broken no more")])
    }

    @Test(arguments: [
        #"{"type":"system","subtype":"init","tools":["Read"],"mcp_servers":[]}"#,
        #"{"type":"system","subtype":"init","tools":[],"mcp_servers":[{"name":"x","status":"ok"}]}"#,
        #"{"type":"system","subtype":"init"}"#,
    ])
    func refusesToRunUnlessToolsAreOff(line: String) {
        guard case .failed(.unavailable) = updates([line]).first else {
            Issue.record("Expected a failure")
            return
        }
    }

    @Test func mapsFailuresWithoutTheirRawText() {
        let name = "Claude Code"
        let cases: [([String], ModelError)] = [
            (
                failure("authentication_failed"),
                .unavailable(reason: ClaudeCodeProvider.signedOutReason)
            ),
            (
                failure("rate_limit", "You've hit your weekly limit · resets Mon"),
                .usageLimit(service: name)
            ),
            (
                [#"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected"}}"#]
                    + failure("rate_limit"), .usageLimit(service: name)
            ),
            (failure("billing_error"), .usageLimit(service: name)),
            (
                failure(
                    "rate_limit", "Server is temporarily limiting requests (not your usage limit)"),
                .busy
            ),
            (failure("overloaded"), .busy),
            (failure("invalid_request", "Prompt is too long"), .inputTooLong),
            (failure("server_error"), .failed(reason: ClaudeCodeProvider.failedReason)),
        ]
        for (lines, expected) in cases {
            #expect(updates(lines) == [.failed(expected)])
            #expect(expected.errorDescription?.contains("secret") == false)
        }
        guard case .failed(.unavailable(let reason)) = updates(failure("model_not_found")).last
        else {
            Issue.record("Expected advice about the model")
            return
        }
        #expect(reason.contains("“sonnet”"))
    }

    @Test(arguments: [
        #"{"type":"result","is_error":false,"result":"Hi","stop_reason":"max_tokens"}"#,
        #"{"type":"result","subtype":"error_max_turns","is_error":false}"#,
    ])
    func aCutOffAnswerIsNotComplete(line: String) {
        #expect(
            updates([messageStart, delta("Hi"), line]) == [.text("Hi"), .failed(.interrupted)])
    }

    @Test func reportsRefusalsAndEmptyReplies() {
        let refusal = #"{"type":"result","is_error":false,"result":"","stop_reason":"refusal"}"#
        let empty = #"{"type":"result","is_error":false,"result":""}"#
        #expect(updates([refusal]) == [.failed(.declined)])
        #expect(updates([empty]) == [.failed(.emptyReply)])
    }
}

@Suite(.timeLimit(.minutes(1)))
struct ClaudeCodeProviderTests {
    private func provider(_ cli: FakeCLI, model: String? = nil) -> ClaudeCodeProvider {
        ClaudeCodeProvider(
            chosenModel: { model }, searchDirectories: [cli.directory],
            environment: ["PATH": "/usr/bin:/bin"], statusTimeout: .seconds(20))
    }

    private func answer(_ provider: ClaudeCodeProvider, _ request: ModelRequest) async throws
        -> [String]
    {
        var texts: [String] = []
        for try await text in provider.stream(request) { texts.append(text) }
        return texts
    }

    private func printing(_ lines: [String]) -> String {
        "cat > /dev/null\ncat <<'EVENTS'\n" + lines.joined(separator: "\n") + "\nEVENTS"
    }

    @Test func sendsThePromptAndInstructionsPrivately() async throws {
        let cli = try FakeCLI(
            #"""
            printf '%s\n' "$@" > "$HERE/arguments"
            pwd > "$HERE/directory"
            ls -A > "$HERE/files"
            echo "$CLAUDE_CODE_DISABLE_ATTACHMENTS" > "$HERE/attachments"
            while [ $# -gt 0 ]; do
              [ "$1" = --system-prompt-file ] && cat "$2" > "$HERE/instructions"
              shift
            done
            cat > "$HERE/input"
            """# + "\n"
                + printing([start, messageStart, delta("Hel"), delta("lo"), result("Hello")]))
        defer { cli.remove() }

        let texts = try await answer(
            provider(cli, model: "sonnet"),
            ModelRequest(instructions: "be-brief", prompt: "my-prompt"))

        #expect(texts == ["Hel", "Hello"])
        #expect(cli.read("input") == "my-prompt")
        #expect(cli.read("instructions") == "be-brief")
        #expect(cli.read("files") == "")
        #expect(cli.read("attachments") == "1\n")
        let arguments = try #require(cli.read("arguments"))
        #expect(!arguments.contains("my-prompt"))
        #expect(!arguments.contains("be-brief"))
        #expect(arguments.contains("--tools\n\n--strict-mcp-config\n"))
        #expect(arguments.contains("--model=sonnet\n"))
    }

    @Test func removesItsTemporaryFolder() async throws {
        let cli = try FakeCLI(#"pwd > "$HERE/directory""# + "\n" + printing([start, success]))
        defer { cli.remove() }
        _ = try await answer(provider(cli), ModelRequest(prompt: "Hi"))
        let directory = try #require(cli.read("directory")).dropLast()
        for _ in 0..<500 where FileManager.default.fileExists(atPath: String(directory)) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: String(directory)))
    }

    @Test func leavesTheModelToTheCLIByDefault() {
        let instructions = URL(filePath: "/tmp/i")
        for model in [nil, ""] {
            let arguments = ClaudeCodeProvider.arguments(model: model, instructions: instructions)
            #expect(!arguments.contains { $0.hasPrefix("--model") })
        }
    }

    @Test func keepsAPromptFromRunningAsACommand() {
        #expect(ClaudeCodeProvider.input(for: "/usage") == "\n/usage")
        #expect(ClaudeCodeProvider.input(for: "What is /usage?") == "What is /usage?")
    }

    @Test func cancellingStopsTheProcess() async throws {
        let cli = try FakeCLI(
            "echo $$ > \"$HERE/pid\"\necho '\(delta("Hi"))'\nexec sleep 30")
        defer { cli.remove() }
        let provider = provider(cli)
        let reader = Task {
            for try await _ in provider.stream(ModelRequest(prompt: "Hi")) {}
        }
        let pid = try await cli.processIdentifier()

        reader.cancel()

        #expect(try await hasEnded(pid))
    }

    @Test func droppingTheStreamStopsTheProcess() async throws {
        let cli = try FakeCLI(
            "echo $$ > \"$HERE/pid\"\necho '\(delta("Hi"))'\nexec sleep 30")
        defer { cli.remove() }
        for try await text in provider(cli).stream(ModelRequest(prompt: "Hi")) {
            #expect(text == "Hi")
            break
        }
        #expect(try await hasEnded(cli.processIdentifier()))
    }

    @Test(arguments: [
        (
            "echo 'secret detail' >&2; exit 1",
            ModelError.failed(reason: ClaudeCodeProvider.failedReason)
        ),
        (
            "echo \"error: unknown option '--safe-mode'\" >&2; exit 1",
            .unavailable(reason: ClaudeCodeProvider.outdatedReason)
        ),
    ])
    func explainsAnExitWithoutAnAnswer(script: String, expected: ModelError) async throws {
        let cli = try FakeCLI(script)
        defer { cli.remove() }
        await #expect(throws: expected) {
            try await answer(provider(cli), ModelRequest(prompt: "Hi"))
        }
    }

    @Test func rejectsAPromptTheCLICannotRead() async throws {
        let cli = try FakeCLI("exit 1")
        defer { cli.remove() }
        await #expect(throws: ModelError.inputTooLong) {
            let prompt = String(repeating: "x", count: 10_000_000)
            return try await answer(provider(cli), ModelRequest(prompt: prompt))
        }
    }

    // MARK: Finding the CLI

    @Test func isUnavailableWithoutAnExecutable() async throws {
        let cli = try FakeCLI("exit 0")
        defer { cli.remove() }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: cli.executable.path)
        let provider = provider(cli)
        let unavailable = ModelError.unavailable(reason: ClaudeCodeProvider.notInstalledReason)

        #expect(!provider.availability.isAvailable)
        #expect(try await provider.status() == .notInstalled)
        await #expect(throws: unavailable) {
            try await answer(provider, ModelRequest(prompt: "Hi"))
        }
    }

    @Test func looksInInstallLocationsBeforeThePath() {
        let paths = ClaudeCodeProvider.installDirectories(
            environment: ["PATH": "/custom/bin:relative"]
        ).map(\.path)
        #expect(paths.first?.hasSuffix("/.local/bin") == true)
        #expect(paths.contains("/opt/homebrew/bin"))
        #expect(paths.contains("/usr/local/bin"))
        #expect(paths.last == "/custom/bin")
    }

    @Test func prefersTheNewestNodeVersion() throws {
        let cli = try FakeCLI("exit 0")
        defer { cli.remove() }
        let root = cli.directory.appending(path: "node")
        for version in ["v9.1.0", "v22.3.0"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: version), withIntermediateDirectories: true)
        }
        let versions = ClaudeCodeProvider.nodeVersions(in: root)
        #expect(
            versions.map { $0.pathComponents.suffix(2) } == [
                ["v22.3.0", "bin"], ["v9.1.0", "bin"],
            ])
        #expect(ClaudeCodeProvider.nodeVersions(in: root.appending(path: "none")).isEmpty)
    }

    // MARK: Status

    @Test func readsTheSignInStatus() async throws {
        let ready = try FakeCLI(
            #"echo '{"loggedIn": true,'; echo '"authMethod": "claude.ai", "email": "a@b.c"}'"#)
        // The CLI exits with 1 when signed out.
        let signedOut = try FakeCLI(#"echo '{"loggedIn":false,"authMethod":"none"}'; exit 1"#)
        let broken = try FakeCLI("echo nonsense")
        let outdated = try FakeCLI("echo \"error: unknown option '--x'\" >&2; exit 1")
        defer { for cli in [ready, signedOut, broken, outdated] { cli.remove() } }

        #expect(provider(ready).availability == .available)
        #expect(try await provider(ready).status() == .ready(authMethod: "claude.ai"))
        #expect(try await provider(signedOut).status() == .signedOut)
        await #expect(throws: ModelError.failed(reason: ClaudeCodeProvider.failedReason)) {
            try await provider(broken).status()
        }
        let advice = ModelError.unavailable(reason: ClaudeCodeProvider.outdatedReason)
        await #expect(throws: advice) { try await provider(outdated).status() }
    }

    @Test func givesUpOnAStatusThatNeverComes() async throws {
        let cli = try FakeCLI("exec sleep 30")
        defer { cli.remove() }
        let provider = ClaudeCodeProvider(
            searchDirectories: [cli.directory], environment: [:],
            statusTimeout: .milliseconds(100))
        await #expect(throws: ModelError.failed(reason: ClaudeCodeProvider.failedReason)) {
            try await provider.status()
        }
    }
}
