import SolonCore

/// Moves the focused window of an app to a part of its screen.
struct MoveWindowCapability: Capability {
    let id: CapabilityID = "window.move"
    let description = "Moves and resizes the window of an app on its screen."
    let inputs = [
        InputDefinition(
            "to", .choice(WindowPlacement.allCases.map(\.rawValue)),
            description: "Where the window goes."),
        InputDefinition(
            "app", .app, isRequired: false,
            description: "The app whose window moves. Without it, the app the user came from."),
    ]
    let output: ValueType? = nil
    /// `RiskLevel.destructive` lists "moves", but that is about files, where something can end
    /// up lost or overwritten. A window loses nothing and can simply be moved back.
    let risk = RiskLevel.reversible

    /// An app that an earlier step opened may need this long to show its window.
    static let windowTimeout: Duration = .seconds(5)

    let windows: any WindowMoving
    let catalog: ApplicationCatalog

    func summary(of inputs: [String: String]) -> String {
        let app = inputs["app"] ?? "the current app"
        let window = "the window of \(app)"
        return switch inputs["to"].flatMap(WindowPlacement.init) {
        case .leftHalf: "Move \(window) to the left half"
        case .rightHalf: "Move \(window) to the right half"
        case .topHalf: "Move \(window) to the top half"
        case .bottomHalf: "Move \(window) to the bottom half"
        case .maximize: "Maximize \(window)"
        case .center: "Center \(window)"
        case nil: "Move \(window)"
        }
    }

    func perform(_ invocation: CapabilityInvocation) async throws -> PlanValue? {
        guard let to = invocation.inputs["to"]?.text, let placement = WindowPlacement(rawValue: to)
        else { throw WindowError.failed }

        if let name = invocation.inputs["app"]?.text {
            try await windows.moveWindow(
                of: owner(named: name, in: invocation.context), to: placement,
                timeout: Self.windowTimeout)
        } else {
            try await windows.moveFrontmostWindow(in: invocation.context, to: placement)
        }
        return nil
    }

    private func owner(named name: String, in context: ContextSnapshot) throws -> WindowOwner {
        if let app = context.frontmostApp(named: name) { return .running(app) }
        let app = try catalog.application(named: name)
        return .installed(app.url, name: app.title)
    }
}

extension WindowMoving {
    /// Moves the window of the app the user came from. That app is already running, so there
    /// is no window to wait for.
    func moveFrontmostWindow(
        in context: ContextSnapshot, to placement: WindowPlacement
    ) async throws {
        guard let app = context.frontmostApp else { throw WindowError.noApp }
        try await moveWindow(of: .running(app), to: placement, timeout: .zero)
    }
}
