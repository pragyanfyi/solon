import AppKit
import SolonCore

/// Opens a web page in the user's browser.
struct OpenURLCapability: Capability {
    let id: CapabilityID = "url.open"
    let description = "Opens a web page in the default browser."
    let inputs = [
        InputDefinition(
            "url", .url, description: "The full web address, starting with https:// or http://.")
    ]
    let output: ValueType? = nil
    let risk = RiskLevel.safe

    var open: @Sendable (URL) async throws -> Void = { url in
        try await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
    }

    func summary(of inputs: [String: String]) -> String { "Open \(inputs["url"] ?? "a page")" }

    func perform(_ invocation: CapabilityInvocation) async throws -> PlanValue? {
        guard let url = invocation.inputs["url"]?.url, Self.isWebAddress(url) else {
            throw OpenURLError.notWebAddress
        }
        try await open(url)
        return nil
    }

    /// Other schemes open an app and can make it do something, such as run a shortcut or start
    /// a call, which would be more than opening a page. `ValueType.url` allows them.
    static func isWebAddress(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host() else { return false }
        return ["http", "https"].contains(scheme) && !host.isEmpty
    }
}

enum OpenURLError: LocalizedError, Equatable {
    case notWebAddress

    var errorDescription: String? {
        "Solon opens only web addresses that start with https:// or http://."
    }
}
