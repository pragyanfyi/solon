import AppKit
import SolonCore
import Testing

@testable import SolonContext

@MainActor
private final class FakeAccessibility: AccessibilityTextAccess {
    var isTrusted = true
    var trustRequests = 0
    var current: ContextSnapshot.Selection = .unknown
    var replacement: AccessibilityReplacement = .unsupported
    var replacedWith: [String] = []

    func requestTrust() { trustRequests += 1 }
    func selection(in processIdentifier: Int32) -> ContextSnapshot.Selection { current }
    func replaceSelection(
        with text: String, in processIdentifier: Int32
    ) -> AccessibilityReplacement {
        replacedWith.append(text)
        return replacement
    }
}

@MainActor
private final class FakeKeys: CommandKeySending {
    var isSecureInputActive = false
    var pressed: [Character] = []
    var onPress: (Character) -> Void = { _ in }

    func press(_ letter: Character) -> Bool {
        pressed.append(letter)
        onPress(letter)
        return true
    }
}

@MainActor
@Suite struct SelectionEditorTests {
    private let accessibility = FakeAccessibility()
    private let keys = FakeKeys()
    // Never the user's clipboard.
    private let pasteboard = NSPasteboard.withUniqueName()

    private func editor(
        frontmost: @escaping @autoclosure () -> Int32 = 42
    ) -> SelectionEditor {
        SelectionEditor(
            accessibility: accessibility, keys: keys, pasteboard: pasteboard,
            timing: .init(
                focusSettle: .zero, copyTimeout: .milliseconds(50),
                pollInterval: .milliseconds(1), pasteSettle: .milliseconds(1)),
            frontmostProcess: { frontmost() })
    }

    private func context(
        _ selection: ContextSnapshot.Selection, at date: Date = .now
    ) -> ContextSnapshot {
        ContextSnapshot(
            frontmostApp: .init(bundleIdentifier: "test", name: "Test", processIdentifier: 42),
            selection: selection, capturedAt: date)
    }

    private func setClipboard(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private var clipboard: String? { pasteboard.string(forType: .string) }

    @Test func knownSelectionIsReturnedWithoutKeyPresses() async throws {
        #expect(try await editor().selectedText(for: context(.text("hi"))) == "hi")
        #expect(keys.pressed.isEmpty)
    }

    @Test func emptySelectionIsNotCopied() async {
        await #expect(throws: SelectionError.nothingSelected) {
            try await editor().selectedText(for: context(.none))
        }
        #expect(keys.pressed.isEmpty)
    }

    @Test func unknownSelectionIsCopiedAndTheClipboardRestored() async throws {
        setClipboard("mine")
        keys.onPress = { _ in setClipboard("selected") }
        #expect(try await editor().selectedText(for: context(.unknown)) == "selected")
        #expect(keys.pressed == ["c"])
        #expect(clipboard == "mine")
    }

    @Test func copyThatChangesNothingMeansNothingSelected() async {
        setClipboard("mine")
        await #expect(throws: SelectionError.nothingSelected) {
            try await editor().selectedText(for: context(.unknown))
        }
        #expect(clipboard == "mine")
    }

    @Test func accessibilityReplacementDoesNotPaste() async throws {
        accessibility.current = .text("old")
        accessibility.replacement = .replaced
        try await editor().replaceSelection(with: "new", in: context(.text("old")))
        #expect(accessibility.replacedWith == ["new"])
        #expect(keys.pressed.isEmpty)
    }

    @Test func unsupportedReplacementPastesAndRestoresTheClipboard() async throws {
        setClipboard("mine")
        var pasted: String?
        keys.onPress = { _ in pasted = clipboard }
        try await editor().replaceSelection(with: "new", in: context(.unknown))
        #expect(keys.pressed == ["v"])
        #expect(pasted == "new")
        #expect(clipboard == "mine")
    }

    @Test func somethingCopiedDuringThePasteIsKept() async throws {
        setClipboard("mine")
        keys.onPress = { _ in setClipboard("newer") }
        try await editor().replaceSelection(with: "new", in: context(.unknown))
        #expect(clipboard == "newer")
    }

    @Test func copiedSelectionIsCheckedAgainBeforeItIsReplaced() async throws {
        setClipboard("mine")
        let editor = editor()
        let context = context(.unknown)
        var selected = "old"
        var pasted: [String?] = []
        keys.onPress = { key in
            if key == "c" { setClipboard(selected) } else { pasted.append(clipboard) }
        }
        _ = try await editor.selectedText(for: context)
        try await editor.replaceSelection(with: "new", in: context)
        #expect(pasted == ["new"])

        _ = try await editor.selectedText(for: context)
        selected = "other"
        await #expect(throws: SelectionError.selectionChanged) {
            try await editor.replaceSelection(with: "new", in: context)
        }
        #expect(pasted == ["new"])
        #expect(accessibility.replacedWith == ["new"])
        #expect(clipboard == "mine")
    }

    @Test func switchingAppsDuringTheSecondCopyReplacesNothing() async throws {
        setClipboard("mine")
        var frontmost: Int32 = 42
        let editor = editor(frontmost: frontmost)
        keys.onPress = { _ in setClipboard("old") }
        _ = try await editor.selectedText(for: context(.unknown, at: .distantPast))
        keys.onPress = { _ in
            setClipboard("old")
            frontmost = 7
        }
        await #expect(throws: SelectionError.targetChanged) {
            try await editor.replaceSelection(
                with: "new", in: context(.unknown, at: .distantPast))
        }
        #expect(keys.pressed == ["c", "c"])
        #expect(accessibility.replacedWith.isEmpty)
        #expect(clipboard == "mine")
    }

    @Test func aClearedSelectionCountsAsChangedEveryTime() async throws {
        let editor = editor()
        let context = context(.unknown)
        keys.onPress = { _ in setClipboard("old") }
        _ = try await editor.selectedText(for: context)
        keys.onPress = { _ in }
        for _ in 0..<2 {
            await #expect(throws: SelectionError.selectionChanged) {
                try await editor.replaceSelection(with: "new", in: context)
            }
        }
        #expect(!keys.pressed.contains("v"))
    }

    /// The app may still apply the change, so pasting as well could insert it twice.
    @Test func uncertainReplacementIsNotRetried() async {
        accessibility.replacement = .uncertain
        await #expect(throws: SelectionError.failed) {
            try await editor().replaceSelection(with: "new", in: context(.unknown))
        }
        #expect(keys.pressed.isEmpty)
    }

    @Test(arguments: [ContextSnapshot.Selection.text("other"), .none])
    func changedSelectionIsLeftAlone(_ current: ContextSnapshot.Selection) async {
        accessibility.current = current
        await #expect(throws: SelectionError.selectionChanged) {
            try await editor().replaceSelection(with: "new", in: context(.text("old")))
        }
        #expect(accessibility.replacedWith.isEmpty)
        #expect(keys.pressed.isEmpty)
    }

    /// Accessibility reported the selection when the panel opened, but not any more.
    @Test func aSelectionThatCannotBeReadAgainIsCopied() async throws {
        accessibility.current = .unknown
        setClipboard("mine")
        var selected = "other"
        keys.onPress = { key in if key == "c" { setClipboard(selected) } }
        await #expect(throws: SelectionError.selectionChanged) {
            try await editor().replaceSelection(with: "new", in: context(.text("old")))
        }
        #expect(keys.pressed == ["c"])
        selected = "old"
        try await editor().replaceSelection(with: "new", in: context(.text("old")))
        #expect(keys.pressed == ["c", "c", "v"])
        #expect(clipboard == "mine")
    }

    @Test func anotherAppInFrontIsLeftAlone() async {
        await #expect(throws: SelectionError.targetChanged) {
            try await editor(frontmost: 7).replaceSelection(with: "new", in: context(.unknown))
        }
        #expect(keys.pressed.isEmpty)
    }

    @Test func secureInputIsLeftAlone() async {
        keys.isSecureInputActive = true
        await #expect(throws: SelectionError.secureInput) {
            try await editor().selectedText(for: context(.unknown))
        }
        #expect(keys.pressed.isEmpty)
    }

    @Test func missingPermissionIsRequested() async {
        accessibility.isTrusted = false
        await #expect(throws: SelectionError.permissionNeeded) {
            try await editor().selectedText(for: context(.unknown))
        }
        #expect(accessibility.trustRequests == 1)
    }

    @Test func snapshotKeepsEveryItemAndType() {
        let first = NSPasteboardItem()
        first.setString("one", forType: .string)
        first.setData(Data([1, 2, 3]), forType: .png)
        let second = NSPasteboardItem()
        second.setString("two", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])

        let saved = PasteboardSnapshot(pasteboard)
        setClipboard("other")
        saved.restore(to: pasteboard)

        let items = pasteboard.pasteboardItems ?? []
        #expect(items.map { $0.string(forType: .string) } == ["one", "two"])
        #expect(items.first?.data(forType: .png) == Data([1, 2, 3]))
    }

    @Test func findsKeysInTheCurrentLayout() {
        let copy = CommandKeySender.keyCode(for: "c")
        let paste = CommandKeySender.keyCode(for: "v")
        #expect(copy != nil && paste != nil && copy != paste)
    }
}
