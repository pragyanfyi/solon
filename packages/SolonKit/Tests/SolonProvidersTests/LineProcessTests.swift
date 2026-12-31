import Foundation
import Testing

@testable import SolonProviders

@Suite(.timeLimit(.minutes(1)))
struct LineProcessTests {
    private func start(
        _ cli: FakeCLI, killDelay: Duration = .seconds(2)
    ) throws -> LineProcess {
        try LineProcess(
            executable: cli.executable, arguments: [], environment: ["PATH": "/usr/bin:/bin"],
            directory: cli.directory, killDelay: killDelay)
    }

    @Test func holdsATwoWayConversation() async throws {
        let cli = try FakeCLI(#"while read -r line; do echo "got $line"; done; exit 3"#)
        defer { cli.remove() }
        let process = try start(cli)
        var lines = process.lines.makeAsyncIterator()

        process.send("one\n")
        #expect(await lines.next() == "got one")
        process.send("two\n")
        #expect(await lines.next() == "got two")
        process.closeInput()

        #expect(await lines.next() == nil)
        #expect(await process.exitStatus == 3)
    }

    @Test func drainsErrorsAndKeepsOnlyTheirEnd() async throws {
        // Far more than a pipe holds, so an unread pipe would hang the script.
        let cli = try FakeCLI("head -c 1000000 /dev/zero | tr '\\0' x >&2; echo end >&2; echo ok")
        defer { cli.remove() }
        let process = try start(cli)

        var lines: [String] = []
        for await line in process.lines { lines.append(line) }

        #expect(lines == ["ok"])
        #expect(process.errorTail.hasSuffix("xend\n"))
        #expect(process.errorTail.utf8.count == 4096)
    }

    @Test func survivesWritingToAProcessThatHasQuit() async throws {
        let cli = try FakeCLI("exec 0<&-; exit 0")
        defer { cli.remove() }
        let process = try start(cli)
        _ = await process.exitStatus
        process.send(String(repeating: "x", count: 1_000_000))
        process.closeInput()
        for await _ in process.lines {}
    }

    @Test func forcesAProcessThatIgnoresTerminationToQuit() async throws {
        let cli = try FakeCLI("trap '' TERM; echo ready; while :; do sleep 0.05; done")
        defer { cli.remove() }
        let process = try start(cli, killDelay: .milliseconds(200))
        var lines = process.lines.makeAsyncIterator()
        #expect(await lines.next() == "ready")

        process.terminate()

        #expect(await process.exitStatus == SIGKILL)
    }

    @Test func endsTheLinesWhenAHelperKeepsTheOutputOpen() async throws {
        let cli = try FakeCLI("sleep 20 & echo $! > \"$HERE/pid\"; echo done")
        defer { cli.remove() }
        let process = try start(cli)
        var lines: [String] = []
        for await line in process.lines { lines.append(line) }
        #expect(lines == ["done"])
        kill(try await cli.processIdentifier(), SIGKILL)
    }

    @Test func linesKeepSeparatorsThatBelongToTheText() {
        var splitter = LineSplitter()
        var lines = splitter.add(Data("a\u{2028}b\u{85}c\r\n\nd".utf8))
        if let last = splitter.finish() { lines.append(last) }
        #expect(lines == ["a\u{2028}b\u{85}c", "d"])
    }

    @Test func splitsLinesAcrossChunksAndCharacters() {
        var splitter = LineSplitter()
        let bytes = Data("é\nab\n\nlast".utf8)
        var lines: [String] = []
        for byte in bytes { lines += splitter.add(Data([byte])) }
        #expect(lines == ["é", "ab"])
        #expect(splitter.finish() == "last")
        #expect(splitter.finish() == nil)

        var whole = LineSplitter()
        #expect(whole.add(bytes) == ["é", "ab"])
        #expect(whole.finish() == "last")
    }
}
