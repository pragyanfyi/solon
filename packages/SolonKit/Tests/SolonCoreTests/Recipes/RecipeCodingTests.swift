import Foundation
import Testing

@testable import SolonCore

struct RecipeCodingTests {
    private func recipe(_ json: String) throws -> Recipe { try Recipe(json: Data(json.utf8)) }

    /// Wraps the fields that differ between tests in an otherwise valid recipe.
    private func recipe(with: String) throws -> Recipe {
        try recipe(
            #"{"version":1,"name":"T","steps":[{"use":"app.open","with":{"app":\#(with)}}]}"#)
    }

    private func reason(_ json: String) -> String? {
        #expect(throws: RecipeFormatError.self) { try recipe(json) }?.localizedDescription
    }

    @Test func readsTheExampleFromTheADR() throws {
        let recipe = try recipe(
            """
            {
              "version": 1,
              "name": "Standup",
              "triggers": [{ "hotkey": "opt+1" }],
              "requires": [],
              "steps": [
                { "use": "app.open", "with": { "app": "Linear" } },
                { "use": "window.move", "with": { "app": "Linear", "to": "left-half" } }
              ]
            }
            """)
        #expect(recipe.name == "Standup")
        #expect(recipe.triggers == [.hotkey(try #require(HotkeyCombination("opt+1")))])
        #expect(
            recipe.plan.steps == [
                PlanStep(use: "app.open", with: ["app": "Linear"]),
                PlanStep(use: "window.move", with: ["app": "Linear", "to": "left-half"]),
            ])
    }

    @Test func writesAndReadsEveryField() throws {
        let original = Recipe(
            name: "All", triggers: [.hotkey(try #require(HotkeyCombination("cmd+shift+k")))],
            requires: ["ffmpeg"],
            plan: Plan(
                inputs: [
                    InputDefinition("q", .text, isRequired: false, description: "What to find"),
                    InputDefinition("side", .choice(["a", "b"])), InputDefinition("u", .url),
                    InputDefinition("f", .file), InputDefinition("p", .app),
                ],
                steps: [
                    PlanStep(
                        id: "one", use: "x.y",
                        with: [
                            "a": #"{ "step": "one" }"#, "b": .context(.selectedText),
                            "c": .recipeInput("q"),
                        ]), PlanStep(use: "x.z", with: ["d": .step("one")]),
                ]))
        #expect(try Recipe(json: original.json()) == original)
        let plan = try JSONEncoder().encode(original.plan)
        #expect(try Plan(json: plan) == original.plan)
    }

    @Test func refusesOtherVersionsWhateverElseTheyContain() {
        #expect(throws: RecipeFormatError.unsupportedVersion(2)) {
            try recipe(#"{"version":2,"title":"New","flow":{}}"#)
        }
        #expect(throws: RecipeFormatError.unsupportedVersion(0)) { try recipe(#"{"version":0}"#) }
        #expect(reason(#"{"name":"T","steps":[]}"#) == "The file is missing “version”.")
        #expect(reason(#"{"version":"1"}"#) == "version has the wrong kind of value.")
    }

    @Test(arguments: ["", "{", "[]", "null", "\"x\"", "{\"version\":1", "\u{0}\u{1}"])
    func refusesDamagedJSON(_ json: String) {
        #expect(throws: RecipeFormatError.self) { try recipe(json) }
    }

    @Test func refusesHugeAndDeeplyNestedJSON() {
        #expect(throws: RecipeFormatError.tooLarge) {
            try Recipe(json: Data(repeating: 32, count: Recipe.maximumSize + 1))
        }
        let nested = String(repeating: "[", count: 100_000)
        #expect(throws: RecipeFormatError.self) { try recipe(nested) }
    }

    @Test(arguments: [
        "1", "true", "null", "[]", "{}", #"["Linear"]"#, #"{"env":"HOME"}"#, #"{"step":1}"#,
        #"{"step":"a","input":"b"}"#, #"{"context":"clipboard"}"#, #"{"step":{"step":"a"}}"#,
    ])
    func refusesAmbiguousOrUnknownReferences(_ value: String) {
        #expect(throws: RecipeFormatError.self) { try recipe(with: value) }
    }

    @Test func refusesUnknownFields() {
        #expect(
            reason(#"{"version":1,"name":"T","steps":[],"script":"rm"}"#)
                == "The file has a field Solon does not know: “script”.")
        #expect(
            reason(#"{"version":1,"name":"T","steps":[{"use":"a","risk":"safe"}]}"#)
                == "steps › 1 has a field Solon does not know: “risk”.")
        #expect(
            throws: RecipeFormatError.self,
            performing: {
                try recipe(#"{"version":1,"name":"T","steps":[],"triggers":[{"url":"x"}]}"#)
            }
        )
    }

    @Test func refusesBadNamesHotkeysAndInputTypes() {
        for name in ["", "  ", #"a\nb"#] {
            #expect(throws: RecipeFormatError.self) {
                try recipe(#"{"version":1,"name":"\#(name)","steps":[]}"#)
            }
        }
        #expect(
            reason(#"{"version":1,"name":"T","steps":[],"triggers":[{"hotkey":"a"}]}"#)?
                .hasPrefix("“a” is not a keyboard shortcut") == true)
        for type in [#""type":"code""#, #""type":"choice""#, #""type":"text","options":["a"]"#] {
            #expect(throws: RecipeFormatError.self) {
                try recipe(
                    #"{"version":1,"name":"T","steps":[],"inputs":[{"name":"q",\#(type)}]}"#)
            }
        }
    }
}
