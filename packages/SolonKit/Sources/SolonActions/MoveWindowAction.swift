import SolonCore

/// Moves the window the user came from, such as "Left Half".
///
/// Does the same as the `window.move` capability, for typing in the panel.
public struct MoveWindowAction: Action {
    public let placement: WindowPlacement
    private let windows: any WindowMoving

    public init(_ placement: WindowPlacement, windows: any WindowMoving) {
        self.placement = placement
        self.windows = windows
    }

    /// One action for every placement.
    public static func all(windows: any WindowMoving) -> [MoveWindowAction] {
        WindowPlacement.allCases.map { MoveWindowAction($0, windows: windows) }
    }

    public var id: ActionID { ActionID("window.\(placement.rawValue)") }
    public var category: ActionCategory { .window }
    public var verb: String { "Move" }
    public var risk: RiskLevel { .reversible }
    public var icon: ActionIcon {
        switch placement {
        case .leftHalf: .symbol("rectangle.lefthalf.filled")
        case .rightHalf: .symbol("rectangle.righthalf.filled")
        case .topHalf: .symbol("rectangle.tophalf.filled")
        case .bottomHalf: .symbol("rectangle.bottomhalf.filled")
        case .maximize: .symbol("rectangle.fill")
        case .center: .symbol("rectangle.center.inset.filled")
        }
    }

    public var title: String {
        switch placement {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .topHalf: "Top Half"
        case .bottomHalf: "Bottom Half"
        case .maximize: "Maximize"
        case .center: "Center"
        }
    }

    public var keywords: [String] {
        switch placement {
        case .leftHalf: ["window left", "move window left", "snap left"]
        case .rightHalf: ["window right", "move window right", "snap right"]
        case .topHalf: ["window top", "move window up", "snap top"]
        case .bottomHalf: ["window bottom", "move window down", "snap bottom"]
        case .maximize: ["window maximize", "maximize window", "fill screen"]
        case .center: ["window center", "center window", "centre"]
        }
    }

    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        try await windows.moveFrontmostWindow(in: invocation.context, to: placement)
        return .dismiss
    }
}
