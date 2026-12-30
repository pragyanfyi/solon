import Foundation
import Testing

@testable import SolonCore

final class RecipeStoreTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "SolonRecipeStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var store: RecipeStore { RecipeStore(directory: directory) }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func recipe(_ name: String) -> Recipe {
        Recipe(name: name, plan: Plan(steps: [PlanStep(use: "app.open", with: ["app": "Linear"])]))
    }

    private func write(_ text: String, to name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: directory.appending(path: name))
    }

    @Test func aMissingFolderIsEmpty() async throws {
        #expect(try await store.load() == RecipeStore.Contents())
    }

    @Test func savesLoadsChangesAndRemoves() async throws {
        var stored = try await store.add(recipe("Café Setup!"))
        #expect(stored.id == "cafe-setup")
        #expect(try await store.load().recipes == [stored])

        stored.recipe.name = "Renamed"
        try await store.save(stored)
        #expect(try await store.load().recipes == [stored])

        try await store.remove(stored.id)
        #expect(try await store.load() == RecipeStore.Contents())
    }

    @Test func recipesWithTheSameNameGetTheirOwnFiles() async throws {
        let ids = [
            try await store.add(recipe("Standup")).id, try await store.add(recipe("standup")).id,
            try await store.add(recipe("🎉")).id,
        ]
        #expect(ids == ["standup", "standup-2", "recipe"])
        #expect(try await store.load().recipes.count == 3)
    }

    @Test func aBrokenFileIsReportedAndHidesNothing() async throws {
        let first = try await store.add(recipe("A"))
        let last = try await store.add(recipe("Z"))
        try write("{ oops", to: "broken.json")
        try write(#"{"version":9}"#, to: "newer.json")
        try write("not a recipe", to: "notes.txt")
        try FileManager.default.createDirectory(
            at: directory.appending(path: "folder.json"), withIntermediateDirectories: true)

        let contents = try await store.load()
        #expect(contents.recipes == [first, last])
        #expect(
            contents.problems.map(\.file.lastPathComponent) == [
                "broken.json", "folder.json", "newer.json",
            ])
        #expect(contents.problems.first?.reason == "It is not valid JSON.")
    }

    @Test func addingNeverReplacesABrokenFile() async throws {
        try write("{ oops", to: "standup.json")
        #expect(try await store.add(recipe("Standup")).id == "standup-2")
        let kept = try String(
            contentsOf: directory.appending(path: "standup.json"), encoding: .utf8)
        #expect(kept == "{ oops")
    }

    @Test func savingFollowsALinkToARecipeKeptElsewhere() async throws {
        var stored = try await store.add(recipe("Standup"))
        let link = directory.appending(path: "standup.json")
        let target = directory.appending(path: "original.txt")
        try FileManager.default.moveItem(at: link, to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        stored.recipe.name = "Changed"
        try await store.save(stored)
        #expect(try Recipe(json: Data(contentsOf: target)).name == "Changed")
        #expect(try await store.load().recipes == [stored])
    }

    @Test func refusesToSaveWhatItCouldNotRead() async throws {
        await #expect(throws: RecipeFormatError.self) { try await store.add(recipe(" ")) }
        #expect(try await store.load() == RecipeStore.Contents())
    }

    @Test(arguments: ["", "..", "../escape", "a/b", ".hidden"])
    func idsCannotLeaveTheFolder(_ id: String) async {
        let stored = StoredRecipe(id: id, recipe: recipe("T"))
        await #expect(throws: CocoaError.self) { try await store.save(stored) }
        await #expect(throws: CocoaError.self) { try await store.remove(id) }
    }
}
