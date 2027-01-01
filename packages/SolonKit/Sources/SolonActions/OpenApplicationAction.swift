import AppKit
import SolonCore

/// Opens (or brings forward) an application.
public struct OpenApplicationAction: Action {
    public let id: ActionID
    public let title: String
    public let url: URL

    public init(url: URL, name: String? = nil) {
        self.url = url
        self.title = name ?? url.deletingPathExtension().lastPathComponent
        let bundleID = Bundle(url: url)?.bundleIdentifier
        self.id = ActionID("app.\(bundleID ?? url.path)")
    }

    public var category: ActionCategory { .application }
    public var verb: String { "Open" }
    public var icon: ActionIcon { .file(url) }

    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        try await open()
        return .dismiss
    }

    func open() async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
