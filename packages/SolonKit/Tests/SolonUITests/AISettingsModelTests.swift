import Foundation
import Testing

@testable import SolonProviders
@testable import SolonUI

private struct EmptyStore: SecretStore {
    func read(_ name: String) -> Data? { nil }
    func write(_ data: Data, for name: String) {}
    func delete(_ name: String) {}
}

private struct StubProvider: ModelProvider, ModelListing {
    let id = "stub"
    let displayName = "Stub"
    var availability: ModelAvailability = .available
    var error: ModelError?

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream {
            if error == nil { $0.yield("OK") }
            $0.finish(throwing: error)
        }
    }

    func models() -> [ModelOption] { [ModelOption(id: "m", name: "M")] }
}

private struct StubTool: InstalledToolProvider {
    let id = "tool"
    let displayName = "Tool"
    let availability: ModelAvailability = .available
    func status() -> InstalledToolStatus { .ready(authMethod: nil) }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private struct StubKeyProvider: APIKeyProvider {
    let id = "key"
    let displayName = "Key"
    let key = APIKey(name: "key", service: "Key", store: EmptyStore())

    func check(_ key: String) throws {
        if key == "bad" { throw ModelError.signInNeeded(service: "Key") }
    }
    func models() -> [ModelOption] { [] }
    /// Answers only once cancelled.
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { _ in }
    }
}

@MainActor
struct AISettingsModelTests {
    private let preferences = AIPreferences(
        defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)") ?? .init())

    private func model(chatGPT: StubProvider) -> AISettingsModel {
        AISettingsModel(
            preferences: preferences, account: ChatGPTAccount(store: EmptyStore()),
            providers: [.appleIntelligence: StubProvider(), .chatGPT: chatGPT])
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<2000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(condition())
    }

    @Test func choosingAConnectionIsSavedWithItsOwnModel() async {
        let model = model(chatGPT: StubProvider())
        model.refresh()
        #expect(model.choices == [.appleIntelligence, .chatGPT])
        model.connection = .chatGPT
        model.chosenModel = "m"
        #expect(preferences.connection == .chatGPT)
        await wait { model.models[.chatGPT]?.map(\.id) == ["m"] }

        model.connection = .appleIntelligence
        #expect(model.chosenModel == nil)
        #expect(preferences.model(for: .chatGPT) == "m")
        model.connection = .chatGPT
        #expect(model.chosenModel == "m")
    }

    @Test func onlyUsableConnectionsAreOfferedBesidesTheCurrentOne() {
        let off = StubProvider(availability: .unavailable(reason: "Sign in"))
        let model = model(chatGPT: off)
        model.refresh()
        #expect(model.choices == [.appleIntelligence])
        #expect(model.problem(with: .chatGPT) == "Sign in")
        // The picker must not hide what Solon really uses.
        model.connection = .chatGPT
        #expect(model.choices == [.appleIntelligence, .chatGPT])
    }

    @Test func anInstalledToolIsUsedOnlyAfterTheUserChoosesIt() async {
        let model = AISettingsModel(
            preferences: preferences, account: ChatGPTAccount(store: EmptyStore()),
            providers: [.appleIntelligence: StubProvider(), .claudeCode: StubTool()])
        model.refresh()
        await wait { model.tools[.claudeCode] == .ready(authMethod: nil) }
        #expect(model.isInstalled(.claudeCode))
        #expect(model.choices == [.appleIntelligence])
        #expect(preferences.connection == .appleIntelligence)

        model.use(.claudeCode)
        #expect(preferences.connection == .claudeCode)
        #expect(preferences.isEnabled(.claudeCode))
        #expect(model.choices == [.appleIntelligence, .claudeCode])

        model.stopUsing(.claudeCode)
        #expect(preferences.connection == .appleIntelligence)
        #expect(model.choices == [.appleIntelligence])
    }

    @Test func aKeyIsUsedOnceItIsAcceptedUntilItIsRemoved() async {
        let model = AISettingsModel(
            preferences: preferences, account: ChatGPTAccount(store: EmptyStore()),
            providers: [.appleIntelligence: StubProvider(), .claudeKey: StubKeyProvider()])
        model.refresh()
        #expect(model.keyStatus(of: .claudeKey) == .notLoaded)
        await wait { model.keyStatus(of: .claudeKey) == .missing }

        #expect(await model.addKey("bad", for: .claudeKey) == "Key did not accept this key.")
        #expect(preferences.connection == .appleIntelligence)

        #expect(await model.addKey("good", for: .claudeKey) == nil)
        #expect(model.keyStatus(of: .claudeKey) == .saved)
        #expect(preferences.connection == .claudeKey)

        // A test of the old key says nothing about the new one.
        model.test(.claudeKey)
        #expect(model.tests[.claudeKey] == .running)
        #expect(await model.addKey("better", for: .claudeKey) == nil)
        #expect(model.tests[.claudeKey] == nil)

        model.removeKey(for: .claudeKey)
        await wait { model.keyStatus(of: .claudeKey) == .missing }
        #expect(model.problem(with: .claudeKey) != nil)
    }

    @Test func testShowsWhatHappened() async {
        let model = model(chatGPT: StubProvider(error: .busy))
        model.test(.appleIntelligence)
        model.test(.chatGPT)
        await wait { model.tests.count == 2 && !model.tests.values.contains(.running) }
        guard case .passed = model.tests[.appleIntelligence] else {
            Issue.record("Expected the test to pass")
            return
        }
        #expect(
            model.tests[.chatGPT] == .failed(ModelError.busy.localizedDescription))
        // Testing is not choosing.
        #expect(preferences.connection == .appleIntelligence)
    }
}
