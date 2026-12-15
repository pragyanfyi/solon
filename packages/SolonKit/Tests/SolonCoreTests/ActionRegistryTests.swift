import Testing

@testable import SolonCore

private struct StubAction: Action {
    let id: ActionID
    let title: String
    var keywords: [String] = []

    func perform(_ invocation: ActionInvocation) async throws -> ActionResult { .dismiss }
}

struct ActionRegistryTests {
    private let registry = ActionRegistry([
        StubAction(id: "app.safari", title: "Safari", keywords: ["browser", "web"]),
        StubAction(id: "app.settings", title: "System Settings", keywords: ["preferences"]),
        StubAction(id: "app.xcode", title: "Xcode"),
    ])

    @Test func emptyQueryReturnsActionsInRegistrationOrder() {
        #expect(registry.search("").map(\.id) == ["app.safari", "app.settings", "app.xcode"])
    }

    @Test func searchRanksBestMatchFirst() {
        #expect(registry.search("xc").first?.id == "app.xcode")
        #expect(registry.search("set").first?.id == "app.settings")
    }

    @Test func searchFindsActionsByKeyword() {
        #expect(registry.search("browser").map(\.id) == ["app.safari"])
        #expect(registry.search("prefs").map(\.id) == ["app.settings"])
    }

    @Test func searchReturnsNothingWhenNoActionMatches() {
        #expect(registry.search("zzz").isEmpty)
    }

    @Test func searchRespectsLimit() {
        #expect(registry.search("", limit: 2).count == 2)
    }

    @Test func registeringTheSameIDReplacesTheAction() {
        var registry = registry
        registry.register(StubAction(id: "app.xcode", title: "Xcode Beta"))
        #expect(registry.count == 3)
        #expect(registry.action(for: "app.xcode")?.title == "Xcode Beta")
    }

    @Test func unregisterRemovesTheAction() {
        var registry = registry
        registry.unregister("app.safari")
        #expect(registry.action(for: "app.safari") == nil)
        #expect(registry.search("").map(\.id) == ["app.settings", "app.xcode"])
    }

    @Test func onlyDestructiveActionsRequireConfirmation() {
        #expect(RiskLevel.allCases.filter(\.requiresConfirmation) == [.destructive])
    }
}
