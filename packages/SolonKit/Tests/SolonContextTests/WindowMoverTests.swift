import Foundation
import SolonCore
import Synchronization
import Testing

@testable import SolonContext

private final class FakeWindow: MovableWindow, Sendable {
    struct State {
        var frame = CGRect(x: 1500, y: 100, width: 800, height: 600)
        var isFullScreen = false
        var isMovable = true
        var minimumWidth: CGFloat = 0
        /// How many times the frame is read before a new size shows.
        var resizeDelay = 0
        var pendingSize: CGSize?
        /// Keeps the whole window left of this, whatever its size is at that moment.
        var rightEdge = CGFloat.infinity
        /// How many times the frame can be read before the window is gone.
        var readsLeft = Int.max
    }

    let state: Mutex<State>

    init(_ change: (inout State) -> Void = { _ in }) {
        var state = State()
        change(&state)
        self.state = Mutex(state)
    }

    var isFullScreen: Bool { state.withLock(\.isFullScreen) }
    var isMovable: Bool { state.withLock(\.isMovable) }

    var frame: CGRect? {
        state.withLock { state in
            guard state.readsLeft > 0 else { return nil }
            state.readsLeft -= 1
            if let size = state.pendingSize {
                if state.resizeDelay == 0 {
                    state.frame.size = size
                    state.pendingSize = nil
                } else {
                    state.resizeDelay -= 1
                }
            }
            return state.frame
        }
    }

    func setOrigin(_ origin: CGPoint) -> Bool {
        state.withLock {
            $0.frame.origin = origin
            $0.frame.origin.x = min(origin.x, $0.rightEdge - $0.frame.width)
        }
        return true
    }

    func setSize(_ size: CGSize) -> Bool {
        state.withLock {
            $0.pendingSize = CGSize(width: max(size.width, $0.minimumWidth), height: size.height)
        }
        return true
    }
}

private final class FakeWindows: AccessibilityWindowAccess {
    enum Answer { case window(FakeWindow), noWindow, notResponding }

    let isTrusted: Bool
    let trustRequests = Mutex(0)
    let lookups = Mutex(0)
    /// One answer for each lookup. The last one repeats.
    private let answers: [Answer]

    init(_ answers: [Answer], isTrusted: Bool = true) {
        self.answers = answers
        self.isTrusted = isTrusted
    }

    func requestTrust() { trustRequests.withLock { $0 += 1 } }

    func focusedWindow(in processIdentifier: Int32) throws -> (any MovableWindow)? {
        let index = lookups.withLock { count in
            defer { count += 1 }
            return count
        }
        switch answers[min(index, answers.count - 1)] {
        case .window(let window): return window
        case .noWindow: return nil
        case .notResponding: throw AccessibilityNotResponding()
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct WindowMoverTests {
    private let owner = WindowOwner.installed(
        URL(filePath: "/Applications/Notes.app"), name: "Notes")
    private let screens = [
        ScreenGeometry(
            appKitFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            appKitVisibleFrame: CGRect(x: 0, y: 75, width: 1440, height: 800), primaryHeight: 900),
        ScreenGeometry(
            appKitFrame: CGRect(x: 1440, y: -100, width: 1920, height: 1200),
            appKitVisibleFrame: CGRect(x: 1440, y: -100, width: 1920, height: 1175),
            primaryHeight: 900),
    ]

    private func mover(_ access: FakeWindows, process: Int32? = -1) -> WindowMover {
        WindowMover(
            access: access,
            timing: .init(pollInterval: .milliseconds(1), resizeInterval: .milliseconds(1)),
            process: { _ in process }, screens: { [screens] in screens })
    }

    @Test func movesTheWindowOnItsOwnScreen() async throws {
        let window = FakeWindow()
        try await mover(FakeWindows([.window(window)]))
            .moveWindow(of: owner, to: .rightHalf, timeout: .zero)
        #expect(window.frame == CGRect(x: 2400, y: -175, width: 960, height: 1175))
    }

    @Test func waitsForAnAppThatIsStarting() async throws {
        let window = FakeWindow()
        let access = FakeWindows([.notResponding, .noWindow, .window(window)])
        try await mover(access).moveWindow(of: owner, to: .maximize, timeout: .seconds(30))
        #expect(window.frame == screens[1].visibleFrame)
    }

    @Test func aWindowWithAMinimumSizeStaysOnTheScreen() async throws {
        let window = FakeWindow { $0.minimumWidth = 1200 }
        try await mover(FakeWindows([.window(window)]))
            .moveWindow(of: owner, to: .rightHalf, timeout: .zero)
        #expect(window.frame == CGRect(x: 2160, y: -175, width: 1200, height: 1175))
    }

    @Test func aSlowResizeIsNotMistakenForAFixedSize() async throws {
        let window = FakeWindow {
            $0.frame.size.width = 1800
            $0.resizeDelay = 4
        }
        try await mover(FakeWindows([.window(window)]))
            .moveWindow(of: owner, to: .rightHalf, timeout: .zero)
        #expect(window.frame == CGRect(x: 2400, y: -175, width: 960, height: 1175))
    }

    @Test func movesAgainIfTheOldSizeHeldTheWindowBack() async throws {
        let window = FakeWindow {
            $0.frame.size.width = 1800
            $0.resizeDelay = 4
            $0.rightEdge = 3360
        }
        try await mover(FakeWindows([.window(window)]))
            .moveWindow(of: owner, to: .rightHalf, timeout: .zero)
        #expect(window.frame == CGRect(x: 2400, y: -175, width: 960, height: 1175))
    }

    @Test func aWindowThatDisappearsIsAFailure() async {
        let window = FakeWindow { $0.readsLeft = 1 }
        await #expect(throws: WindowError.failed) {
            try await mover(FakeWindows([.window(window)]))
                .moveWindow(of: owner, to: .rightHalf, timeout: .zero)
        }
    }

    @Test func findsTheRunningCopyOfTheNamedApp() {
        let beta = URL(filePath: "/Applications/Xcode-beta.app")
        let stable = URL(filePath: "/Applications/Xcode.app")
        #expect(WindowMover.bestMatch(for: beta, in: [stable, nil, beta]) == 2)
        #expect(WindowMover.bestMatch(for: beta, in: [stable]) == nil)
        // Safari is listed in /Applications but runs from a system volume.
        let safari = URL(filePath: "/System/Volumes/Preboot/Cryptexes/App/Safari.app")
        #expect(
            WindowMover.bestMatch(for: URL(filePath: "/Applications/Safari.app"), in: [safari])
                == 0)
    }

    @Test func saysWhyThereIsNoWindow() async {
        await #expect(throws: WindowError.noWindow(app: "Notes")) {
            try await mover(FakeWindows([.noWindow]))
                .moveWindow(of: owner, to: .center, timeout: .milliseconds(5))
        }
        await #expect(throws: WindowError.notResponding(app: "Notes")) {
            try await mover(FakeWindows([.notResponding]))
                .moveWindow(of: owner, to: .center, timeout: .zero)
        }
        await #expect(throws: WindowError.notRunning(app: "Notes")) {
            try await mover(FakeWindows([.noWindow]), process: nil)
                .moveWindow(of: owner, to: .center, timeout: .zero)
        }
    }

    @Test func triesOnceWithoutATimeout() async {
        let access = FakeWindows([.noWindow])
        try? await mover(access).moveWindow(of: owner, to: .center, timeout: .zero)
        #expect(access.lookups.withLock { $0 } == 1)
    }

    @Test func leavesWindowsAloneThatCannotMove() async {
        let fullScreen = FakeWindow { $0.isFullScreen = true }
        await #expect(throws: WindowError.fullScreen) {
            try await mover(FakeWindows([.window(fullScreen)]))
                .moveWindow(of: owner, to: .center, timeout: .zero)
        }
        let fixed = FakeWindow { $0.isMovable = false }
        await #expect(throws: WindowError.notMovable) {
            try await mover(FakeWindows([.window(fixed)]))
                .moveWindow(of: owner, to: .center, timeout: .zero)
        }
        let own = FakeWindows([.window(FakeWindow())])
        await #expect(throws: WindowError.notMovable) {
            try await mover(own, process: getpid())
                .moveWindow(of: owner, to: .center, timeout: .zero)
        }
        #expect(own.lookups.withLock { $0 } == 0)
    }

    @Test func asksForPermissionFirst() async {
        let access = FakeWindows([.noWindow], isTrusted: false)
        await #expect(throws: SelectionError.permissionNeeded) {
            try await mover(access).moveWindow(of: owner, to: .center, timeout: .seconds(30))
        }
        #expect(access.trustRequests.withLock { $0 } == 1)
        #expect(access.lookups.withLock { $0 } == 0)
    }

    @Test func waitingCanBeCancelled() async {
        let access = FakeWindows([.noWindow])
        let mover = mover(access)
        let task = Task { [owner] in
            try await mover.moveWindow(of: owner, to: .center, timeout: .seconds(3600))
        }
        while access.lookups.withLock({ $0 }) == 0 { await Task.yield() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
