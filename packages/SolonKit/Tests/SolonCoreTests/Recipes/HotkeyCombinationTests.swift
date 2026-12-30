import Testing

@testable import SolonCore

struct HotkeyCombinationTests {
    @Test(arguments: [
        ("opt+1", "opt+1"), ("Command + Shift + K", "shift+cmd+k"),
        ("alt+control+left", "ctrl+opt+left"), ("f5", "f5"), ("shift+f5", "shift+f5"),
        ("cmd+=", "cmd+="),
    ])
    func readsAndPrints(text: String, printed: String) throws {
        let hotkey = try #require(HotkeyCombination(text))
        #expect(hotkey.description == printed)
        #expect(HotkeyCombination(printed) == hotkey)
    }

    @Test(arguments: [
        "", "+", "opt", "opt+", "1", "shift+a", "opt+opt+1", "opt+option+1", "hyper+1", "opt+1+2",
        "opt+enter key", "f21", "opt++",
    ])
    func refusesWhatCannotBeAShortcut(_ text: String) {
        #expect(HotkeyCombination(text) == nil)
    }
}
