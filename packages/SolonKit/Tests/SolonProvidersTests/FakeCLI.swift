import Foundation

/// A stand-in for an agent CLI: a script such as `claude` in its own directory.
struct FakeCLI {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "solon-fake-cli-\(UUID().uuidString)", directoryHint: .isDirectory)

    let name: String
    var executable: URL { directory.appending(path: name) }

    /// The script can use `$HERE`, this fake's directory, to leave files for the test to read.
    init(_ script: String, name: String = "claude") throws {
        self.name = name
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "#!/bin/sh\nHERE='\(directory.path)'\n\(script)\n"
            .write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func read(_ file: String) -> String? {
        try? String(contentsOf: directory.appending(path: file), encoding: .utf8)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The process number the script wrote to `pid`, once it has started.
    func processIdentifier() async throws -> pid_t {
        for _ in 0..<500 {
            if let text = read("pid"), text.hasSuffix("\n"), let pid = pid_t(text.dropLast()) {
                return pid
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CancellationError()
    }
}

/// Whether the process ends within a few seconds.
func hasEnded(_ pid: pid_t) async throws -> Bool {
    for _ in 0..<800 {
        if kill(pid, 0) != 0 { return true }
        try await Task.sleep(for: .milliseconds(10))
    }
    return false
}
