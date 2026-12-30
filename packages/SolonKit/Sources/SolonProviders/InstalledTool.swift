import Foundation

/// Finds command-line tools the user installed.
enum InstalledTool {
    /// Apps do not get the shell's PATH, so look where the installers put tools: native
    /// installers, Homebrew, then npm and other package managers. PATH still helps when Solon
    /// is started from a terminal.
    static func directories(environment: [String: String]) -> [URL] {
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

    static func executable(named name: String, in directories: [URL]) -> URL? {
        directories.lazy
            .map { $0.appending(path: name, directoryHint: .notDirectory) }
            .first { url in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                    && !isDirectory.boolValue
                    && FileManager.default.isExecutableFile(atPath: url.path)
            }
    }

    /// An npm install can be a script that needs `node`, from the same folder or another.
    static func environment(
        _ environment: [String: String], running executable: URL, directories: [URL]
    ) -> [String: String] {
        var environment = environment
        let folders = [executable.deletingLastPathComponent()] + directories
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = (folders.map(\.path) + [path]).joined(separator: ":")
        return environment
    }
}

/// A private temporary folder for one run of a tool: an empty directory to run in, and a file
/// for instructions beside it.
struct ToolWorkspace {
    let root: URL
    let emptyDirectory: URL
    let instructions: URL

    init(name: String) throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "solon-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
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
