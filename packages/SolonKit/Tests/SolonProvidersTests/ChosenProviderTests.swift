import Foundation
import Testing

@testable import SolonProviders

private struct NamedProvider: ModelProvider {
    var id: String { displayName }
    let displayName: String
    var availability: ModelAvailability = .available
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream {
            $0.yield(displayName)
            $0.finish()
        }
    }
}

struct ChosenProviderTests {
    private let preferences = AIPreferences(
        defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)

    private func answer(_ provider: ChosenProvider) async throws -> String? {
        var answer: String?
        for try await text in provider.stream(ModelRequest(prompt: "")) { answer = text }
        return answer
    }

    @Test func onlyTheUserChangesTheConnection() async throws {
        let provider = ChosenProvider(
            preferences: preferences,
            providers: [
                .appleIntelligence: NamedProvider(
                    displayName: "Apple", availability: .unavailable(reason: "Off")),
                .chatGPT: NamedProvider(displayName: "ChatGPT"),
            ])
        // ChatGPT works and Apple Intelligence does not, but nobody chose ChatGPT.
        #expect(provider.availability == .unavailable(reason: "Off"))
        #expect(try await answer(provider) == "Apple")

        preferences.connection = .chatGPT
        #expect(provider.displayName == "ChatGPT")
        #expect(try await answer(provider) == "ChatGPT")
    }

    @Test func modelsAreRememberedPerConnection() {
        #expect(preferences.model(for: .chatGPT) == nil)
        preferences.setModel("m", for: .chatGPT)
        #expect(preferences.model(for: .chatGPT) == "m")
        #expect(preferences.model(for: .appleIntelligence) == nil)
        preferences.setModel(nil, for: .chatGPT)
        #expect(preferences.model(for: .chatGPT) == nil)
    }
}
