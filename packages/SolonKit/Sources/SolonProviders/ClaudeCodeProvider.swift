import Foundation

/// Claude, through the `claude` command the user has already installed and signed in to.
///
/// Solon never touches the sign-in: it runs the unmodified CLI, which uses its own. Every
/// tool is off, so Claude can only write text.
public struct ClaudeCodeProvider: InstalledToolProvider, ModelListing {
    public typealias Status = InstalledToolStatus

    static let name = "Claude Code"
    static let failedReason = "Claude Code could not answer. Try again."
    static let signedOutReason =
        "Claude Code is not signed in. Run `claude auth login` in Terminal, then try again."
    static let notInstalledReason =
        "Claude Code is not installed. Install it from claude.com/claude-code, then try again."
    static let outdatedReason =
        "This version of Claude Code is too old. Run `claude update` in Terminal, then try again."

    /// An alias such as `sonnet`, or a full model name. Nil means the CLI's default.
    private let chosenModel: @Sendable () -> String?
    private var model: String? { chosenModel() }

    private let searchDirectories: [URL]
    private let environment: [String: String]
    private let statusTimeout: Duration

    public init(chosenModel: @escaping @Sendable () -> String? = { nil }) {
        let environment = ProcessInfo.processInfo.environment
        self.init(
            chosenModel: chosenModel,
            searchDirectories: Self.installDirectories(environment: environment),
            environment: environment)
    }

    init(
        chosenModel: @escaping @Sendable () -> String? = { nil }, searchDirectories: [URL],
        environment: [String: String],
        statusTimeout: Duration = .seconds(15)
    ) {
        self.chosenModel = chosenModel
        self.searchDirectories = searchDirectories
        self.environment = environment
        self.statusTimeout = statusTimeout
    }

    public var id: String { "claude-code" }
    public var displayName: String { Self.name }

    /// Aliases, so that they keep meaning the newest model of each kind.
    public func models() -> [ModelOption] {
        [
            ModelOption(id: "opus", name: "Opus"), ModelOption(id: "sonnet", name: "Sonnet"),
            ModelOption(id: "haiku", name: "Haiku"),
        ]
    }

    /// Only looks for the executable, so it is quick. A signed-out CLI counts as available
    /// here and fails with advice when used; `status()` tells the two apart.
    public var availability: ModelAvailability {
        executable == nil ? .unavailable(reason: Self.notInstalledReason) : .available
    }

    /// Asks the CLI whether it is signed in. Launches a process, so call it from Settings
    /// and not on every keystroke. Throws if the CLI gives no usable answer.
    public func status() async throws -> Status {
        guard let executable else { return .notInstalled }
        let workspace = try Workspace()
        defer { workspace.remove() }
        // Ignores the user's settings, as answers do: a sign-in that only they provide, such
        // as a key helper script, would not work there.
        let process = try launch(
            executable, ["--setting-sources", "", "auth", "status", "--json"], in: workspace)
        process.closeInput()

        let output = await withTaskCancellationHandler {
            let timeout = Task {
                try await Task.sleep(for: statusTimeout)
                process.terminate()
            }
            defer { timeout.cancel() }
            var output = ""
            for await line in process.lines { output += line + "\n" }
            _ = await process.exitStatus
            return output
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()

        // The rest of the reply names the account, so it is never decoded.
        struct Reply: Decodable {
            var loggedIn: Bool
            var authMethod: String?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(output.utf8)) else {
            throw Self.exitError(process)
        }
        return reply.loggedIn ? .ready(authMethod: reply.authMethod) : .signedOut
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task { await run(request, continuation) }
            continuation.onTermination = { reason in
                // After a normal finish the process is left to quit by itself.
                if case .cancelled = reason { task.cancel() }
            }
        }
    }

    private func run(
        _ request: ModelRequest,
        _ continuation: AsyncThrowingStream<String, any Error>.Continuation
    ) async {
        do {
            try Task.checkCancellation()
            guard let executable else {
                throw ModelError.unavailable(reason: Self.notInstalledReason)
            }
            // The CLI refuses more than 10 MB of input.
            guard request.prompt.utf8.count < 10_000_000 else { throw ModelError.inputTooLong }
            let workspace = try Workspace()
            defer { workspace.remove() }
            try workspace.write(instructions: request.instructions ?? Self.defaultInstructions)
            let process = try launch(
                executable, Self.arguments(model: model, instructions: workspace.instructions),
                in: workspace)

            await withTaskCancellationHandler {
                process.send(Self.input(for: request.prompt))
                process.closeInput()
                do {
                    try await readReply(from: process) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
                // The answer is complete, so do not let a slow exit linger.
                let deadline = Task {
                    try await Task.sleep(for: .seconds(5))
                    process.terminate()
                }
                _ = await process.exitStatus
                deadline.cancel()
            } onCancel: {
                process.terminate()
            }
        } catch let error as ModelError {
            continuation.finish(throwing: error)
        } catch is CancellationError {
            continuation.finish(throwing: CancellationError())
        } catch {
            // Such as a damaged executable. The system's message would show file paths.
            continuation.finish(throwing: ModelError.failed(reason: Self.failedReason))
        }
    }

    private func readReply(
        from process: LineProcess, onText: (String) -> Void
    ) async throws {
        var reply = ClaudeCodeReply(model: model)
        var latest = ""
        for await line in process.lines {
            switch reply.read(line) {
            case .text(let text):
                onText(text)
                latest = text
            case .finished(let text):
                if text != latest { onText(text) }
                return
            case .failed(let error):
                process.terminate()
                throw error
            case nil: break
            }
        }
        try Task.checkCancellation()
        throw Self.exitError(process)
    }

    /// Why the CLI ended without saying anything useful.
    private static func exitError(_ process: LineProcess) -> ModelError {
        process.errorTail.contains("unknown option")
            ? .unavailable(reason: outdatedReason) : .failed(reason: failedReason)
    }

    private func launch(
        _ executable: URL, _ arguments: [String], in workspace: Workspace
    ) throws -> LineProcess {
        var environment = environment
        // An npm install can be a script that needs `node`, from the same folder or another.
        let folders = [executable.deletingLastPathComponent()] + searchDirectories
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = (folders.map(\.path) + [path]).joined(separator: ":")
        // Otherwise the CLI itself reads files that the prompt mentions as `@path`.
        environment["CLAUDE_CODE_DISABLE_ATTACHMENTS"] = "1"
        // Saves a second request to the model, which would name the session.
        environment["CLAUDE_CODE_DISABLE_TERMINAL_TITLE"] = "1"
        return try LineProcess(
            executable: executable, arguments: arguments, environment: environment,
            directory: workspace.emptyDirectory)
    }
}

// MARK: - Arguments and input

extension ClaudeCodeProvider {
    /// Replaces the CLI's own instructions, which are about writing code with tools.
    static let defaultInstructions =
        "Answer the user's question directly and concisely. You have no tools: "
        + "you cannot open files, run commands or browse the web."

    /// Never holds the prompt or instructions: other processes can read a command line.
    static func arguments(model: String?, instructions: URL) -> [String] {
        var arguments = [
            "--print",
            "--input-format", "text",
            "--output-format", "stream-json",
            "--include-partial-messages",
            "--verbose",  // Required by stream-json.
            "--tools", "",  // No built-in tools.
            "--strict-mcp-config",  // No MCP servers, as none are passed.
            "--setting-sources", "",  // No user or project settings, so no hooks from them.
            "--safe-mode",  // No CLAUDE.md, skills, plugins, hooks or memory.
            "--restricted",  // Keeps the CLI's own file access inside the empty directory.
            "--disable-slash-commands",
            "--no-session-persistence",
            "--system-prompt-file", instructions.path,
        ]
        if let model, !model.isEmpty { arguments.append("--model=\(model)") }
        return arguments
    }

    /// The CLI treats a prompt such as `/usage` as a command, unless something precedes it.
    static func input(for prompt: String) -> String {
        prompt.hasPrefix("/") ? "\n" + prompt : prompt
    }
}

// MARK: - Finding the CLI

extension ClaudeCodeProvider {
    /// Apps do not get the shell's PATH, so look where the installers put `claude`: the native
    /// installer, Homebrew, then npm and other package managers. PATH still helps when Solon
    /// is started from a terminal.
    static func installDirectories(environment: [String: String]) -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let known =
            [".local/bin", ".claude/local"].map { home.appending(path: $0) }
            + ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(filePath: $0) }
            + [
                ".npm-global/bin", ".bun/bin", ".volta/bin", "Library/pnpm", ".asdf/shims",
                ".local/share/mise/shims", ".local/share/fnm/aliases/default/bin",
                "Library/Application Support/fnm/aliases/default/bin",
            ].map { home.appending(path: $0) }
        let path = (environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }
            .map { URL(filePath: String($0)) }
        return known + nodeVersions(in: home.appending(path: ".nvm/versions/node")) + path
    }

    /// nvm keeps a folder of global commands for each version of Node. Newest first.
    static func nodeVersions(in directory: URL) -> [URL] {
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { directory.appending(path: $0).appending(path: "bin") }
    }

    private var executable: URL? {
        searchDirectories.lazy
            .map { $0.appending(path: "claude", directoryHint: .notDirectory) }
            .first { url in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                    && !isDirectory.boolValue
                    && FileManager.default.isExecutableFile(atPath: url.path)
            }
    }
}

// MARK: - Workspace

/// A private temporary folder for one run: an empty directory to run in, and the instructions
/// beside it.
private struct Workspace {
    let root: URL
    let emptyDirectory: URL
    let instructions: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "solon-claude-\(UUID().uuidString)", directoryHint: .isDirectory)
        emptyDirectory = root.appending(path: "empty", directoryHint: .isDirectory)
        instructions = root.appending(path: "instructions.txt")
        for directory in [root, emptyDirectory] {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        }
    }

    func write(instructions text: String) throws {
        try Data(text.utf8).write(to: instructions)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
