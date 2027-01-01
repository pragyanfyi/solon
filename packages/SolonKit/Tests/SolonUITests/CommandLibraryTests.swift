import AppKit
import Carbon.HIToolbox
import Foundation
import SolonCore
import Testing

@testable import SolonUI

private struct OpenApp: Capability {
    let id: CapabilityID = "app.open"
    let description = "Opens an app"
    let inputs = [InputDefinition("app", .app)]
    let output: ValueType? = nil
    let risk: RiskLevel
    var work: @Sendable () async throws -> Void = {}
    func perform(_ invocation: CapabilityInvocation) async throws -> PlanValue? {
        try await work()
        return nil
    }
}

@MainActor
struct CommandLibraryTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "solon-commands-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func library(_ risk: RiskLevel = .safe) -> CommandLibrary {
        CommandLibrary(folder: folder, capabilities: CapabilityRegistry([OpenApp(risk: risk)]))
    }

    private func recipe(_ name: String, use: CapabilityID = "app.open") -> Recipe {
        Recipe(name: name, plan: Plan(steps: [PlanStep(use: use, with: ["app": "Notes"])]))
    }

    private var key: HotkeyCombination {
        get throws { try #require(HotkeyCombination("opt+1")) }
    }

    @Test func savedCommandsAreThereTheNextTime() async throws {
        let library = library()
        var changes = 0
        library.onChange = { changes += 1 }
        let id = try await library.add(recipe("Standup"))
        try await library.rename(id, to: " Morning ")
        try await library.rename(id, to: "  ")
        try await library.setHotkey(key, for: id)
        #expect(changes == 3)

        let again = self.library()
        try await again.load()
        let command = try #require(again.commands.first)
        #expect(command.name == "Morning")
        #expect(command.hotkey == (try key))
        #expect(command.steps == ["Opens an app (Notes)"])
        #expect(again.action(for: id)?.title == "Morning")

        try await again.remove(id)
        #expect(again.commands.isEmpty && again.actions.isEmpty)
    }

    @Test func aShortcutBelongsToOneCommand() async throws {
        let library = library()
        let first = try await library.add(recipe("One"))
        let second = try await library.add(recipe("Two"))
        try await library.setHotkey(key, for: first)
        try await library.setHotkey(key, for: second)
        #expect(library.commands.map(\.hotkey) == [nil, try key])
    }

    @Test func aShortcutThatWasRefusedIsExplained() async throws {
        let library = library()
        var shared = recipe("One")
        shared.triggers = [.hotkey(try key)]
        let first = try await library.add(shared)
        #expect(library.commands.allSatisfy { library.hotkeyProblem(of: $0) == nil })
        library.withoutHotkey = [first]
        #expect(library.hotkeyProblem(of: library.commands[0])?.contains("another app") == true)

        shared.name = "Two"
        library.withoutHotkey = [try await library.add(shared)]
        #expect(library.commands.map(library.hotkeyProblem) == [nil, "⌥1 already runs “One”."])
    }

    /// Opening an app takes the keyboard from the panel, which must not hide a later failure.
    @Test(arguments: [true, false])
    func aCommandThatFailsAfterOpeningAnAppSaysSo(_ dismissed: Bool) async throws {
        struct Failure: Error {}
        let (started, didStart) = AsyncStream<Void>.makeStream()
        let (finish, letFinish) = AsyncStream<Void>.makeStream()
        let library = CommandLibrary(
            folder: folder,
            capabilities: CapabilityRegistry([
                OpenApp(risk: .safe) {
                    didStart.yield()
                    for await _ in finish { break }
                    throw Failure()
                }
            ]))
        try await library.add(recipe("Standup"))
        let model = PanelModel(registry: ActionRegistry(library.actions))
        model.query = "standup"
        var failures = 0
        model.onFailure = { _ in failures += 1 }
        let task = Task { await model.submit() }
        for await _ in started { break }
        if dismissed { model.dismiss() } else { model.loseFocus() }
        letFinish.finish()
        await task.value
        #expect(failures == (dismissed ? 0 : 1))
        #expect((model.status == nil) == dismissed)
    }

    @Test func aCommandThatCannotRunIsShownButNotOffered() async throws {
        let library = library()
        try await library.add(recipe("Later", use: "future.thing"))
        try Data("{".utf8).write(to: folder.appending(path: "broken.json"))
        try await library.load()
        #expect(library.commands.first?.problem != nil)
        #expect(library.actions.isEmpty)
        #expect(library.unreadable.count == 1)
    }

    @Test func aDestructiveCommandRunFromItsShortcutAsksInThePanel() async throws {
        let library = library(.destructive)
        let id = try await library.add(recipe("Clean Up"))
        let model = PanelModel()
        var asked = 0
        var results = 0
        model.onConfirmationNeeded = { asked += 1 }
        model.onResult = { _ in results += 1 }
        await model.run(try #require(library.action(for: id)), context: .empty)
        #expect(asked == 1 && results == 0)
        #expect(model.confirmation?.preview.steps == ["Opens an app (Notes)"])
        await model.confirm()
        #expect(results == 1)
    }

    @Test func shortcutsMatchWhatMacOSUses() throws {
        #expect(try key.keyCode == UInt32(kVK_ANSI_1))
        #expect(try key.carbonModifiers == UInt32(optionKey))
        #expect(HotkeyCombination("cmd+shift+space")?.symbols == "⇧⌘Space")
        // Every key a recipe can name can be registered.
        for name in HotkeyCombination.keyCodes.keys {
            #expect(HotkeyCombination("cmd+\(name)")?.keyCode != nil)
        }
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.option, .command], timestamp: 0,
                windowNumber: 0, context: nil, characters: "¡", charactersIgnoringModifiers: "1",
                isARepeat: false, keyCode: UInt16(kVK_ANSI_1)))
        #expect(HotkeyCombination(event: event)?.description == "opt+cmd+1")
    }
}
