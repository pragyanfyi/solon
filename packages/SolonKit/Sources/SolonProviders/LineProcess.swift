import Foundation
import Synchronization

/// A child process that talks in lines, such as an agent CLI.
///
/// Input stays open until `closeInput()`, so it suits both one question and a long
/// conversation. The caller must end the process, by closing its input or with `terminate()`:
/// letting go of this object does not stop it.
final class LineProcess: Sendable {
    /// Complete lines from standard output, for a single reader. Ends once the process has
    /// closed its output, so `errorTail` is complete by then.
    let lines: AsyncStream<String>

    private let process: Process
    private let input: FileHandle
    private let inputQueue = DispatchQueue(label: "solon.line-process.input")
    private let errors: ErrorTail
    private let exit: Task<Int32, Never>
    private let killDelay: Duration

    /// Starts the executable directly, never through a shell.
    ///
    /// - Parameter killDelay: How long `terminate()` waits before it forces the process to quit.
    init(
        executable: URL, arguments: [String], environment: [String: String], directory: URL,
        killDelay: Duration = .seconds(2)
    ) throws {
        let process = Process()
        let (stdin, stdout, stderr) = (Pipe(), Pipe(), Pipe())
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let (lines, lineContinuation) = AsyncStream<String>.makeStream()
        let (exits, exitContinuation) = AsyncStream<Int32>.makeStream()
        process.terminationHandler = { process in
            exitContinuation.yield(process.terminationStatus)
            exitContinuation.finish()
            // A helper left behind by the process can hold the output open forever.
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { lineContinuation.finish() }
        }
        // Writing to a process that has quit must be an error, not a signal that kills Solon.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()

        let errors = ErrorTail()
        let readers = DispatchGroup()
        Self.read(stdout.fileHandleForReading, label: "output", group: readers) {
            var splitter = LineSplitter()
            return { chunk in
                for line in splitter.add(chunk) { lineContinuation.yield(line) }
                if chunk.isEmpty, let rest = splitter.finish() { lineContinuation.yield(rest) }
            }
        }
        // Read errors too, or the process would block once that pipe is full.
        Self.read(stderr.fileHandleForReading, label: "errors", group: readers) {
            { chunk in errors.append(chunk) }
        }
        readers.notify(queue: .global()) { lineContinuation.finish() }

        self.process = process
        self.input = stdin.fileHandleForWriting
        self.lines = lines
        self.errors = errors
        self.exit = Task { await exits.first { _ in true } ?? -1 }
        self.killDelay = killDelay
    }

    /// The end of standard error. Use it to recognise a failure; never show or log it.
    var errorTail: String { errors.text }

    /// Waits for the process to end. The value is a signal number if a signal ended it.
    var exitStatus: Int32 {
        get async { await exit.value }
    }

    /// Queues text for standard input, in order, without blocking the caller. If the process
    /// has already quit the text is dropped; `exitStatus` tells the story.
    func send(_ text: String) {
        inputQueue.async { [input] in try? input.write(contentsOf: Data(text.utf8)) }
    }

    /// Tells the process that no more input is coming, once everything queued is written.
    func closeInput() {
        inputQueue.async { [input] in try? input.close() }
    }

    /// Asks the process to quit, and forces it to if it has not after `killDelay`.
    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        Task.detached { [process, killDelay] in
            try? await Task.sleep(for: killDelay)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// Reads until the end on a thread of its own. The handler gets an empty chunk last.
    private static func read(
        _ handle: FileHandle, label: String, group: DispatchGroup,
        handler makeHandler: @escaping @Sendable () -> (Data) -> Void
    ) {
        DispatchQueue(label: "solon.line-process.\(label)").async(group: group) {
            let handle = handle
            let handler = makeHandler()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                // `FileHandle.read(upToCount:)` waits for a full buffer, which defeats streaming.
                let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                handler(Data(buffer.prefix(max(count, 0))))
                if count <= 0 { return }
            }
        }
    }
}

private final class ErrorTail: Sendable {
    private let data = Mutex(Data())

    var text: String { data.withLock { String(decoding: $0, as: UTF8.self) } }

    func append(_ chunk: Data) {
        data.withLock { $0 = Data(($0 + chunk).suffix(4096)) }
    }
}
