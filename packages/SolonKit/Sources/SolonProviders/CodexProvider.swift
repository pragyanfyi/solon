import Foundation

/// OpenAI's models, through the `codex` command the user has already installed and signed in to.
///
/// Solon never touches the sign-in: it runs the unmodified CLI, which uses its own. Tools are
/// turned off, and Solon stops Codex if it starts one anyway.
public struct CodexProvider: InstalledToolProvider, ModelListing {
    static let name = "Codex"
    static let failedReason = "Codex could not answer. Try again."
    static let signedOutReason =
        "Codex is not signed in. Run `codex login` in Terminal, then try again."
    static let notInstalledReason = "Codex is not installed."
    static let outdatedReason =
        "This version of Codex does not work with Solon. Update Codex, then try again."
    static let defaultInstructions =
        "Answer the user's question directly and concisely. You have no tools: "
        + "you cannot open files, run commands or browse the web."

    private let chosenModel: @Sendable () -> String?
    private let searchDirectories: [URL]
    private let environment: [String: String]
    private let statusTimeout: Duration

    public init(chosenModel: @escaping @Sendable () -> String? = { nil }) {
        let environment = ProcessInfo.processInfo.environment
        self.init(
            chosenModel: chosenModel,
            searchDirectories: InstalledTool.directories(environment: environment),
            environment: environment)
    }

    init(
        chosenModel: @escaping @Sendable () -> String? = { nil }, searchDirectories: [URL],
        environment: [String: String], statusTimeout: Duration = .seconds(15)
    ) {
        self.chosenModel = chosenModel
        self.searchDirectories = searchDirectories
        self.environment = environment
        self.statusTimeout = statusTimeout
    }

    public var id: String { "codex" }
    public var displayName: String { Self.name }

    private var executable: URL? {
        InstalledTool.executable(named: "codex", in: searchDirectories)
    }

    /// Only looks for the executable, so it is quick. `status()` tells whether it is signed in.
    public var availability: ModelAvailability {
        executable == nil ? .unavailable(reason: Self.notInstalledReason) : .available
    }

    public func status() async throws -> InstalledToolStatus {
        guard executable != nil else { return .notInstalled }
        var status: InstalledToolStatus?
        try await run({ _ in .account }, timeout: statusTimeout) {
            if case .account(let found) = $0 { status = found }
        }
        guard let status else { throw ModelError.failed(reason: Self.failedReason) }
        return status
    }

    public func models() async throws -> [ModelOption] {
        var models: [ModelOption] = []
        try await run({ _ in .models }, timeout: statusTimeout) {
            if case .models(let found) = $0 { models = found }
        }
        return models
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var latest = ""
                    let model = chosenModel()
                    try await run({ .answer(request, model: model, directory: $0) }) { update in
                        switch update {
                        case .text(let text):
                            continuation.yield(text)
                            latest = text
                        case .finished(let text):
                            if text != latest { continuation.yield(text) }
                            // Now, because Codex can take a while to quit.
                            continuation.finish()
                        default: break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { task.cancel() }
            }
        }
    }

    /// Starts Codex, follows one conversation to its end, and stops Codex again.
    ///
    /// - Parameters:
    ///   - goal: what to ask for, given the folder Codex runs in.
    ///   - timeout: for everything up to the question to the model, so a silent CLI cannot hang.
    private func run(
        _ goal: (String) -> CodexSession.Goal, timeout: Duration = .seconds(30),
        onUpdate: (CodexSession.Update) -> Void
    ) async throws {
        try Task.checkCancellation()
        guard let executable else {
            throw ModelError.unavailable(reason: Self.notInstalledReason)
        }
        let workspace: ToolWorkspace
        do {
            workspace = try ToolWorkspace(name: "codex")
        } catch {
            // The system's message would show file paths.
            throw ModelError.failed(reason: Self.failedReason)
        }
        defer { workspace.remove() }
        let process: LineProcess
        do {
            process = try LineProcess(
                executable: executable, arguments: Self.arguments,
                environment: InstalledTool.environment(
                    environment, running: executable, directories: searchDirectories),
                directory: workspace.emptyDirectory)
        } catch {
            // Such as a damaged executable.
            throw ModelError.failed(reason: Self.failedReason)
        }
        try await withTaskCancellationHandler {
            let deadline = Task {
                try await Task.sleep(for: timeout)
                process.terminate()
            }
            defer {
                deadline.cancel()
                // The server waits for more requests, so it has to be told to stop.
                process.closeInput()
                process.terminate()
            }
            try await follow(
                process, goal(workspace.emptyDirectory.path), setup: deadline, onUpdate)
        } onCancel: {
            process.terminate()
        }
        _ = await process.exitStatus
    }

    private func follow(
        _ process: LineProcess, _ goal: CodexSession.Goal, setup: Task<Void, any Error>,
        _ onUpdate: (CodexSession.Update) -> Void
    ) async throws {
        var session = CodexSession(goal)
        process.send(CodexSession.start())
        for await line in process.lines {
            guard let update = session.read(line) else { continue }
            if session.hasAsked { setup.cancel() }
            switch update {
            case .send(let lines): for line in lines { process.send(line) }
            case .failed(let error): throw error
            case .text: onUpdate(update)
            case .account, .models, .finished: return onUpdate(update)
            }
        }
        try Task.checkCancellation()
        let errors = process.errorTail
        let isOld = ["unrecognized subcommand", "unexpected argument"].contains {
            errors.contains($0)
        }
        throw isOld
            ? ModelError.unavailable(reason: Self.outdatedReason)
            : ModelError.failed(reason: Self.failedReason)
    }

    /// Settings for this run only. They win over the user's own `config.toml`, which stays as
    /// it is. https://learn.chatgpt.com/docs/config-file/config-reference
    static let arguments: [String] = {
        let settings = [
            "features.shell_tool=false", "features.view_image=false", "features.apps=false",
            "features.hooks=false", "features.multi_agent=false", "agents.enabled=false",
            "features.goals=false", "features.plugins=false", "features.remote_plugin=false",
            "features.memories=false",
            #"web_search="disabled""#, "skills.include_instructions=false",
            "project_doc_max_bytes=0",
            // Would start a program of the user's after each answer.
            "notify=[]",
            // Otherwise the user's settings can let Codex approve its own requests.
            #"approvals_reviewer="user""#,
        ]
        return settings.flatMap { ["-c", $0] } + ["app-server"]
    }()
}
