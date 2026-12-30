import AppKit
import SolonCore
import UniformTypeIdentifiers

/// Opens a file with its default app, or asks first if that would run it.
public struct OpenFileAction: Action {
    public let id: ActionID
    public let title: String
    public let url: URL
    /// Opening the file runs what is in it, so a stray ⏎ must not be enough.
    public let risk: RiskLevel

    /// Asks the system about the file, so do not call this on the main actor.
    public init(url: URL, name: String? = nil) {
        self.url = url
        self.risk = Self.isProgram(url) ? .destructive : .safe
        self.title = name ?? url.finderName
        self.id = ActionID("file.open.\(url.path)")
    }

    public var subtitle: String? { parentFolder(of: url) }
    public var icon: ActionIcon { .file(url) }
    public var alternative: (any Action)? { RevealFileAction(url: url, name: title) }

    public func preview(for invocation: ActionInvocation) -> ActionPreview {
        ActionPreview(
            title: "Run “\(title)”?",
            steps: ["This file is a program. Opening it can change anything on your Mac."],
            confirmTitle: "Run")
    }

    /// Whether opening a file runs it. Scripts usually open in an editor, but not if the user
    /// chose a terminal for them.
    static func isProgram(_ url: URL) -> Bool {
        let runnable: Set = ["app", "command", "tool", "terminal", "jar", "workflow", "action"]
        // Links can point to a program, or to a file on another computer.
        let links: Set = ["fileloc", "inetloc"]
        let fileExtension = url.pathExtension.lowercased()
        if runnable.contains(fileExtension) || links.contains(fileExtension) { return true }
        let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        if type?.conforms(to: .unixExecutable) == true { return true }
        let app = NSWorkspace.shared.urlForApplication(toOpen: url).flatMap(Bundle.init)
        return app?.bundleIdentifier.map(terminals.contains) ?? false
    }

    private static let terminals: Set = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "dev.warp.Warp-Stable", "org.alacritty",
        "com.github.wez.wezterm", "com.apple.JavaLauncher",
    ]

    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        try await NSWorkspace.shared.open(url, configuration: configuration)
        return .dismiss
    }
}

/// Shows a file in Finder, selected in its folder.
public struct RevealFileAction: Action {
    public let id: ActionID
    public let title: String
    public let url: URL

    public init(url: URL, name: String? = nil) {
        self.url = url
        self.title = "Show in Finder"
        self.id = ActionID("file.reveal.\(url.path)")
    }

    public var subtitle: String? { parentFolder(of: url) }

    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        // Finder silently does nothing when the file is gone.
        guard try url.checkResourceIsReachable() else { throw CocoaError(.fileNoSuchFile) }
        await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        return .dismiss
    }
}

/// The folder a file is in, with the home folder shortened to `~`.
private func parentFolder(of url: URL) -> String {
    (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
}
