import Foundation
import SolonCore
import Testing

@testable import SolonUI

@MainActor
struct GeneralSettingsModelTests {
    private let defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)") ?? .init()

    @Test func aNewShortcutIsRegisteredAndRemembered() {
        let model = GeneralSettingsModel(defaults: defaults)
        var registered: [String] = []
        model.register = {
            registered.append($0.description)
            return true
        }
        model.start()
        model.setHotkey(HotkeyCombination("ctrl+space"))
        model.setHotkey(nil)
        #expect(registered == ["opt+space", "ctrl+space"])
        #expect(GeneralSettingsModel(defaults: defaults).hotkey?.symbols == "⌃Space")
    }

    @Test func clearGlassIsOffUntilTheUserTurnsItOn() {
        let model = GeneralSettingsModel(defaults: defaults)
        #expect(!model.usesClearGlass)
        model.usesClearGlass = true
        #expect(GeneralSettingsModel(defaults: defaults).usesClearGlass)
        model.usesClearGlass = false
        #expect(!GeneralSettingsModel(defaults: defaults).usesClearGlass)
    }

    @Test func aRefusedShortcutKeepsTheLastOne() {
        let model = GeneralSettingsModel(defaults: defaults)
        model.register = { $0.key != "f5" }
        model.start()
        #expect(model.problem == nil)
        model.setHotkey(HotkeyCombination("f5"))
        #expect(model.problem?.contains("F5") == true)
        #expect(model.hotkey?.description == "opt+space")
        #expect(GeneralSettingsModel(defaults: defaults).hotkey?.description == "opt+space")
    }
}
