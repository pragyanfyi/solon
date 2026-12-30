import Foundation

/// Moves windows of other apps.
///
/// Implemented in `SolonContext`, so that actions and capabilities can be tested without
/// touching a real window.
public protocol WindowMoving: Sendable {
    /// Moves the focused window of `owner`, on the screen it is already on.
    ///
    /// - Parameter timeout: How long to wait for a window, because an app that was just opened
    ///   may not have one yet. With `.zero` there is a single attempt.
    func moveWindow(
        of owner: WindowOwner, to placement: WindowPlacement, timeout: Duration
    ) async throws
}

/// The app whose window should move.
public enum WindowOwner: Sendable, Equatable {
    case running(ContextSnapshot.App)
    /// An app on disk. It may still be starting, so it has no process to refer to yet.
    case installed(URL, name: String)

    public var name: String {
        switch self {
        case .running(let app): app.name ?? "The app"
        case .installed(_, let name): name
        }
    }
}

public enum WindowError: LocalizedError, Equatable {
    case noApp
    case notRunning(app: String)
    case noWindow(app: String)
    case notResponding(app: String)
    case fullScreen
    case notMovable
    case failed

    public var errorDescription: String? {
        switch self {
        case .noApp: "Solon could not tell which app you were using."
        case .notRunning(let app): "\(app) is not open."
        case .noWindow(let app): "\(app) has no open window to move."
        case .notResponding(let app): "\(app) is not responding. Try again in a moment."
        case .fullScreen: "The window is in full screen. Leave full screen first."
        case .notMovable: "This window cannot be moved."
        case .failed: "The app did not let Solon move the window."
        }
    }
}
