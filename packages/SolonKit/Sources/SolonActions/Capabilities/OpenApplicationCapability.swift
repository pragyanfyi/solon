import AppKit
import SolonCore

/// Opens an app by name, or brings it to the front.
struct OpenApplicationCapability: Capability {
    let id: CapabilityID = "app.open"
    let description = "Opens an app, or brings it to the front if it is already open."
    let inputs = [
        InputDefinition("app", .app, description: "The name of an installed app, such as Notes.")
    ]
    let output: ValueType? = nil
    let risk = RiskLevel.safe

    let catalog: ApplicationCatalog
    /// Where a running app is on disk, or `nil` if it has quit.
    var location: @Sendable (ContextSnapshot.App) -> URL? = { app in
        guard let running = NSRunningApplication(processIdentifier: app.processIdentifier),
            running.bundleIdentifier == app.bundleIdentifier
        else { return nil }
        return running.bundleURL
    }
    var open: @Sendable (OpenApplicationAction) async throws -> Void = { try await $0.open() }

    func summary(of inputs: [String: String]) -> String { "Open \(inputs["app"] ?? "an app")" }

    func perform(_ invocation: CapabilityInvocation) async throws -> PlanValue? {
        let name = invocation.inputs["app"]?.text ?? ""
        let app =
            if let url = invocation.context.frontmostApp(named: name).flatMap(location) {
                OpenApplicationAction(url: url, name: name)
            } else {
                try catalog.application(named: name)
            }
        try Task.checkCancellation()
        try await open(app)
        return nil
    }
}
