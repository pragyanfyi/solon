import AppKit
import SolonCore

/// Moves windows of other apps with the Accessibility API.
public struct WindowMover: WindowMoving {
    struct Timing {
        var pollInterval: Duration = .milliseconds(100)
        /// Some apps resize a moment after they accept a new size.
        var resizeInterval: Duration = .milliseconds(40)
        var resizeChecks = 5
    }

    private let access: any AccessibilityWindowAccess
    private let timing: Timing
    private let process: @Sendable (WindowOwner) async -> Int32?
    private let screens: @Sendable () async -> [ScreenGeometry]

    public init() {
        self.init(
            access: AccessibilityWindows(), timing: Timing(),
            process: { await Self.runningProcess(of: $0) },
            screens: { await ScreenGeometry.current() })
    }

    init(
        access: any AccessibilityWindowAccess, timing: Timing,
        process: @escaping @Sendable (WindowOwner) async -> Int32?,
        screens: @escaping @Sendable () async -> [ScreenGeometry]
    ) {
        self.access = access
        self.timing = timing
        self.process = process
        self.screens = screens
    }

    public func moveWindow(
        of owner: WindowOwner, to placement: WindowPlacement, timeout: Duration
    ) async throws {
        guard access.isTrusted else {
            access.requestTrust()
            throw SelectionError.permissionNeeded
        }
        let window = try await waitForWindow(of: owner, timeout: timeout)
        guard !window.isFullScreen else { throw WindowError.fullScreen }
        guard window.isMovable else { throw WindowError.notMovable }

        let screens = await screens()
        guard let current = window.frame,
            let area = ScreenGeometry.screen(showing: current, in: screens)?.visibleFrame
        else { throw WindowError.failed }
        try Task.checkCancellation()

        let target = placement.frame(in: area, windowSize: current.size)
        // Resized before and after the move: a window may refuse a size that would not fit
        // where it is at that moment. A window with a fixed size refuses both, and is only moved.
        _ = window.setSize(target.size)
        guard window.setOrigin(target.origin) else { throw WindowError.failed }
        if !isClose(window.frame?.size, target.size) { _ = window.setSize(target.size) }

        var size = window.frame?.size
        for _ in 0..<timing.resizeChecks where !isClose(size, target.size) {
            try await Task.sleep(for: timing.resizeInterval)
            size = window.frame?.size
        }
        guard let settled = window.frame else { throw WindowError.failed }
        // The window may have chosen its own size, and must not hang over the edge then. It may
        // also have been held back on the way, while it still had its old size.
        let origin = placement.origin(for: settled.size, in: area)
        if abs(settled.minX - origin.x) > 1 || abs(settled.minY - origin.y) > 1 {
            guard window.setOrigin(origin) else { throw WindowError.failed }
        }
    }

    private func waitForWindow(
        of owner: WindowOwner, timeout: Duration
    ) async throws -> any MovableWindow {
        let deadline = ContinuousClock.now + timeout
        while true {
            try Task.checkCancellation()
            let problem: WindowError
            if let process = await process(owner) {
                // Accessibility would call straight into Solon's own windows, off the main thread.
                guard process != getpid() else { throw WindowError.notMovable }
                do {
                    if let window = try access.focusedWindow(in: process) { return window }
                    problem = .noWindow(app: owner.name)
                } catch {
                    problem = .notResponding(app: owner.name)
                }
            } else {
                problem = .notRunning(app: owner.name)
            }
            guard ContinuousClock.now < deadline else { throw problem }
            try await Task.sleep(for: timing.pollInterval)
        }
    }

    private func isClose(_ size: CGSize?, _ other: CGSize) -> Bool {
        guard let size else { return false }
        return abs(size.width - other.width) <= 1 && abs(size.height - other.height) <= 1
    }

    @MainActor
    private static func runningProcess(of owner: WindowOwner) -> Int32? {
        switch owner {
        case .running(let app):
            return NSRunningApplication(processIdentifier: app.processIdentifier)?
                .processIdentifier
        case .installed(let url, _):
            guard let identifier = Bundle(url: url)?.bundleIdentifier else { return nil }
            let running = NSRunningApplication.runningApplications(
                withBundleIdentifier: identifier)
            let match = bestMatch(for: url, in: running.map(\.bundleURL))
            return match.map { running[$0].processIdentifier }
        }
    }

    /// The index of the running copy of the app at `url`, given where apps with the same bundle
    /// identifier run from.
    ///
    /// Safari runs from another folder than the one it is listed in, so the same file name is
    /// enough. Without that, "Xcode-beta" would move a window of Xcode, which shares its identifier.
    static func bestMatch(for url: URL, in running: [URL?]) -> Int? {
        let path = url.resolvingSymlinksInPath().path
        return running.firstIndex { $0?.resolvingSymlinksInPath().path == path }
            ?? running.firstIndex { $0?.lastPathComponent == url.lastPathComponent }
    }
}
