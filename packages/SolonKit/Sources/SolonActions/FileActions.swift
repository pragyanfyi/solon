import AppKit
import SolonCore

/// Opens a file with its default app.
public struct OpenFileAction: Action {
    public let id: ActionID
    public let title: String
    public let url: URL

    public init(url: URL, name: String? = nil) {
        self.url = url
        self.title = name ?? url.finderName
        self.id = ActionID("file.open.\(url.path)")
    }

    public var subtitle: String? { parentFolder(of: url) }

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
        self.title = "Show \(name ?? url.finderName) in Finder"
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
