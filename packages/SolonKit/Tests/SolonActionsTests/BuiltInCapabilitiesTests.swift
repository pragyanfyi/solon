import Foundation
import SolonCore
import Synchronization
import Testing

@testable import SolonActions

private final class FakeWindows: WindowMoving {
    struct Move: Equatable {
        var owner: WindowOwner
        var placement: WindowPlacement
        var timeout: Duration
    }

    let moves = Mutex<[Move]>([])

    func moveWindow(
        of owner: WindowOwner, to placement: WindowPlacement, timeout: Duration
    ) async throws {
        moves.withLock { $0.append(Move(owner: owner, placement: placement, timeout: timeout)) }
    }
}

struct BuiltInCapabilitiesTests {
    private let windows = FakeWindows()
    private let code = ContextSnapshot.App(
        bundleIdentifier: "com.microsoft.VSCode", name: "Code", processIdentifier: 7)

    private func withCatalog<T>(
        _ body: (ApplicationCatalog) async throws -> T
    ) async throws -> T {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "solon-capabilities-\(UUID().uuidString)")
        for app in ["Mail.app", "Notes.app"] {
            try FileManager.default.createDirectory(
                at: directory.appending(path: app), withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        return try await body(ApplicationCatalog(searchDirectories: [directory]))
    }

    @Test func theRegistryHasTheIdsAndInputsThatPlansUse() {
        let registry = CapabilityRegistry.builtIn(windows: windows)
        #expect(registry.all.map(\.id) == ["app.open", "url.open", "window.move"])
        #expect(registry.all.map(\.risk) == [.safe, .safe, .reversible])
        #expect(registry.all.map { $0.inputs.map(\.name) } == [["app"], ["url"], ["to", "app"]])
        #expect(registry.all.allSatisfy { $0.output == nil })
    }

    @Test func eachStepIsExplainedInWords() throws {
        let plan = Plan(steps: [
            PlanStep(use: "app.open", with: ["app": "Notes"]),
            PlanStep(use: "url.open", with: ["url": "https://example.com/a?b=c"]),
            PlanStep(use: "window.move", with: ["to": "left-half", "app": "Notes"]),
            PlanStep(use: "window.move", with: ["to": "maximize"]),
            PlanStep(use: "app.open", with: ["app": .context(.frontmostApp)]),
        ])
        #expect(
            try plan.validated(with: .builtIn(windows: windows)).summary == [
                "Open Notes", "Open https://example.com/a?b=c",
                "Move the window of Notes to the left half",
                "Maximize the window of the current app", "Open the current app",
            ])
    }

    @Test func opensTheAppWithThatName() async throws {
        let opened = Mutex<[String]>([])
        try await withCatalog { catalog in
            let capability = OpenApplicationCapability(
                catalog: catalog, open: { app in opened.withLock { $0.append(app.title) } })
            _ = try await capability.perform(.init(inputs: ["app": .app("notes")], context: .empty))
            await #expect(throws: ApplicationLookupError.notFound(name: "Linear")) {
                try await capability.perform(
                    .init(inputs: ["app": .app("Linear")], context: .empty))
            }
        }
        #expect(opened.withLock { $0 } == ["Notes"])
    }

    @Test func reopensTheAppTheUserCameFromByTheNameItShows() async throws {
        let opened = Mutex<[URL]>([])
        let url = URL(filePath: "/nonexistent/Visual Studio Code.app")
        try await withCatalog { catalog in
            let capability = OpenApplicationCapability(
                catalog: catalog, location: { _ in url },
                open: { app in opened.withLock { $0.append(app.url) } })
            _ = try await capability.perform(
                .init(
                    inputs: ["app": .app("Code")], context: ContextSnapshot(frontmostApp: code)))
        }
        #expect(opened.withLock { $0 } == [url])
    }

    @Test(arguments: ["https://example.com/a?b=c", "http://localhost:3000", "HTTPS://example.com"])
    func opensWebAddresses(_ address: String) async throws {
        let opened = Mutex<[URL]>([])
        let url = try #require(URL(string: address))
        let capability = OpenURLCapability { url in opened.withLock { $0.append(url) } }
        _ = try await capability.perform(.init(inputs: ["url": .url(url)], context: .empty))
        #expect(opened.withLock { $0 } == [url])
    }

    @Test(arguments: [
        "file:///etc/hosts", "linear://issue/1", "javascript:alert(1)", "shortcuts://run",
        "tel:123", "https:", "https:///path", "example.com",
    ])
    func refusesEverythingElse(_ address: String) async throws {
        let url = try #require(URL(string: address))
        let capability = OpenURLCapability { _ in Issue.record("Opened \(address)") }
        await #expect(throws: OpenURLError.notWebAddress) {
            try await capability.perform(.init(inputs: ["url": .url(url)], context: .empty))
        }
    }

    @Test func movesTheWindowOfANamedAppOnceItAppears() async throws {
        try await withCatalog { catalog in
            let plan = Plan(steps: [
                PlanStep(use: "window.move", with: ["to": "left-half", "app": "mail"])
            ])
            let checked = try plan.validated(with: .builtIn(windows: windows, catalog: catalog))
            try await PlanRunner().run(checked, context: ContextSnapshot(frontmostApp: code))
        }
        let move = try #require(windows.moves.withLock { $0.first })
        #expect(move.owner.name == "Mail")
        #expect(move.placement == .leftHalf)
        #expect(move.timeout > .zero)
    }

    @Test func movesTheAppTheUserCameFrom() async throws {
        let context = ContextSnapshot(frontmostApp: code)
        // The name comes from the context and is not a file name in the catalog.
        let plan = Plan(steps: [
            PlanStep(use: "window.move", with: ["to": "maximize"]),
            PlanStep(use: "window.move", with: ["to": "center", "app": .context(.frontmostApp)]),
        ])
        try await withCatalog { catalog in
            let checked = try plan.validated(with: .builtIn(windows: windows, catalog: catalog))
            try await PlanRunner().run(checked, context: context)
        }
        let moves = windows.moves.withLock { $0 }
        #expect(moves.map(\.owner) == [.running(code), .running(code)])
        #expect(moves.map(\.placement) == [.maximize, .center])
        #expect(moves.first?.timeout == .zero)
    }

    @Test func actionsMoveTheWindowBehindThePanel() async throws {
        let registry = ActionRegistry(MoveWindowAction.all(windows: windows))
        #expect(registry.count == 6)
        for (query, title) in [
            ("window left", "Left Half"), ("window right", "Right Half"), ("top half", "Top Half"),
            ("window bottom", "Bottom Half"), ("maximize", "Maximize"), ("center", "Center"),
        ] {
            #expect(registry.search(query).first?.title == title)
        }

        let action = MoveWindowAction(.topHalf, windows: windows)
        #expect(action.risk == .reversible)
        _ = try await action.perform(
            .init(query: "", context: ContextSnapshot(frontmostApp: code)))
        #expect(
            windows.moves.withLock { $0 }
                == [.init(owner: .running(code), placement: .topHalf, timeout: .zero)])
        await #expect(throws: WindowError.noApp) {
            try await action.perform(.init(query: "", context: .empty))
        }
    }
}
