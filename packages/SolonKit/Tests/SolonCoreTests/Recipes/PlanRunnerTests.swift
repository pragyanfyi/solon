import Foundation
import Testing

@testable import SolonCore

struct PlanRunnerTests {
    private let log = CallLog()

    private func run(
        _ steps: [PlanStep], declaring definitions: [InputDefinition] = [],
        inputs: [String: String] = [:], context: ContextSnapshot = .empty,
        adding extra: [any Capability] = [], selection: (any SelectionReading)? = nil
    ) async throws -> PlanValue? {
        var registry = CapabilityRegistry.stub(log: log)
        for capability in extra { registry.register(capability) }
        let plan = try Plan(inputs: definitions, steps: steps).validated(with: registry)
        return try await PlanRunner(selection: selection)
            .run(plan, inputs: inputs, context: context)
    }

    @Test func runsStepsInOrderWithTypedInputs() async throws {
        let result = try await run([
            PlanStep(use: "app.open", with: ["app": "Linear"]),
            PlanStep(use: "window.move", with: ["app": "Linear", "to": "left-half"]),
        ])
        #expect(result == nil)
        #expect(
            await log.calls == [
                .init(id: "app.open", inputs: ["app": .app("Linear")]),
                .init(
                    id: "window.move",
                    inputs: ["app": .app("Linear"), "to": .choice("left-half")]),
            ])
    }

    @Test func passesResultsAndRecipeInputsAlong() async throws {
        let result = try await run(
            [
                PlanStep(id: "a", use: "text.uppercase", with: ["text": .recipeInput("word")]),
                PlanStep(use: "app.open", with: ["app": "Linear"]),
                PlanStep(use: "text.uppercase", with: ["text": .step("a")]),
            ], declaring: [InputDefinition("word", .text)], inputs: ["word": "hi"])
        #expect(result == .text("HI"))
        #expect(await log.calls.last?.inputs == ["text": .text("HI")])
    }

    @Test func fillsInputsFromTheContext() async throws {
        let page = try #require(URL(string: "https://example.com/"))
        let context = ContextSnapshot(
            frontmostApp: .init(bundleIdentifier: nil, name: "Safari", processIdentifier: 1),
            finderSelection: [URL(filePath: "/tmp/a.txt")], browserURL: page)
        _ = try await run(
            [
                PlanStep(use: "app.open", with: ["app": .context(.frontmostApp)]),
                PlanStep(use: "url.open", with: ["url": .context(.browserURL)]),
                PlanStep(use: "file.delete", with: ["file": .context(.selectedFile)]),
                PlanStep(use: "text.uppercase", with: ["text": .context(.browserURL)]),
            ], context: context)
        #expect(
            await log.calls.map(\.inputs) == [
                ["app": .app("Safari")], ["url": .url(page)],
                ["file": .file(URL(filePath: "/tmp/a.txt"))],
                ["text": .text("https://example.com/")],
            ])
    }

    @Test func contentThatLooksLikeAReferenceStaysText() async throws {
        let content = #"{ "step": "a" } {{input}} ", "use": "file.delete" "#
        _ = try await run(
            [PlanStep(use: "text.uppercase", with: ["text": .context(.selectedText)])],
            context: ContextSnapshot(selection: .text(content)))
        #expect(
            await log.calls == [.init(id: "text.uppercase", inputs: ["text": .text(content)])])
    }

    @Test(arguments: [
        (ContextValue.selectedText, SelectionError.nothingSelected as any Error & Sendable),
        (.selectedFile, PlanRunError.needsOneFile), (.browserURL, PlanRunError.noBrowserPage),
        (.frontmostApp, PlanRunError.noFrontmostApp),
    ])
    func missingContextStopsThePlanBeforeItStarts(
        value: ContextValue, expected: any Error & Sendable
    ) async {
        let error = await #expect(throws: (any Error).self) {
            try await run([
                PlanStep(use: "app.open", with: ["app": "Linear"]),
                PlanStep(use: "text.uppercase", with: ["text": .context(value)]),
            ])
        }
        #expect(error?.localizedDescription == expected.localizedDescription)
        #expect(await log.calls.isEmpty)
    }

    @Test func aLocalFileInTheBrowserIsNotAWebPage() async {
        await #expect(throws: PlanRunError.noBrowserPage) {
            try await run(
                [
                    PlanStep(use: "app.open", with: ["app": "Linear"]),
                    PlanStep(use: "url.open", with: ["url": .context(.browserURL)]),
                ], context: ContextSnapshot(browserURL: URL(filePath: "/tmp/a.pdf")))
        }
        #expect(await log.calls.isEmpty)
    }

    @Test func severalSelectedFilesAreNotGuessedBetween() async {
        await #expect(throws: PlanRunError.needsOneFile) {
            try await run(
                [PlanStep(use: "file.delete", with: ["file": .context(.selectedFile)])],
                context: ContextSnapshot(finderSelection: [
                    URL(filePath: "/tmp/a"), URL(filePath: "/tmp/b"),
                ]))
        }
        #expect(await log.calls.isEmpty)
    }

    @Test func asksForASelectionTheAppDoesNotReportOnce() async throws {
        let reader = await StubSelection(text: "hello")
        let step = PlanStep(use: "text.uppercase", with: ["text": .context(.selectedText)])
        #expect(try await run([step, step], selection: reader) == .text("HELLO"))
        #expect(await reader.reads == 1)
    }

    @Test func checksRecipeInputsBeforeTheFirstStep() async {
        let steps = [PlanStep(use: "url.open", with: ["url": .recipeInput("url")])]
        let definitions = [InputDefinition("url", .url)]
        await #expect(throws: PlanRunError.missingInput(name: "url")) {
            try await run(steps, declaring: definitions)
        }
        await #expect(throws: PlanRunError.missingInput(name: "url")) {
            try await run(steps, declaring: definitions, inputs: ["url": ""])
        }
        await #expect(throws: PlanRunError.invalidInput(name: "url", expected: .url)) {
            try await run(steps, declaring: definitions, inputs: ["url": "nope"])
        }
        await #expect(throws: PlanRunError.unknownInput(name: "other")) {
            try await run(steps, declaring: definitions, inputs: ["other": "x"])
        }
        #expect(await log.calls.isEmpty)
    }

    @Test(arguments: [[:], ["app": ""]])
    func leavesOutAnOptionalInputThatWasNotFilledIn(inputs: [String: String]) async throws {
        _ = try await run(
            [
                PlanStep(
                    use: "window.move", with: ["app": .recipeInput("app"), "to": "left-half"])
            ], declaring: [InputDefinition("app", .app, isRequired: false)], inputs: inputs)
        #expect(await log.calls.first?.inputs == ["to": .choice("left-half")])
    }

    @Test func stopsAtTheFirstFailure() async {
        let error = await #expect(throws: PlanRunError.self) {
            try await run([
                PlanStep(use: "app.open", with: ["app": "Linear"]), PlanStep(use: "test.fail"),
                PlanStep(use: "app.open", with: ["app": "Notes"]),
            ])
        }
        #expect(error == .stepFailed(step: 2, count: 3, reason: "It broke."))
        #expect(await log.calls.map(\.id) == ["app.open", "test.fail"])
    }

    @Test func refusesAResultOfTheWrongType() async {
        let broken = StubCapability(id: "test.broken", output: .url) { _ in .text("nope") }
        let error = await #expect(throws: PlanRunError.self) {
            try await run([PlanStep(use: "test.broken")], adding: [broken])
        }
        #expect(error?.localizedDescription == "It did not return the expected result.")
    }

    @Test func cancellingStopsTheRunningStepAndTheRest() async throws {
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let slow = StubCapability(id: "test.slow") { _ in
            signal.yield()
            do { try await Task.sleep(for: .seconds(60)) } catch { throw StubError() }
            return nil
        }
        let task = Task {
            try await run(
                [
                    PlanStep(use: "test.slow"), PlanStep(use: "app.open", with: ["app": "Linear"]),
                ], adding: [slow])
        }
        var iterator = started.makeAsyncIterator()
        await iterator.next()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await log.calls.isEmpty)
    }

    @Test func aStepThatIgnoresCancellationIsStillTheLast() async throws {
        let stubborn = StubCapability(id: "test.stubborn") { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return nil
        }
        let task = Task {
            try await run(
                [
                    PlanStep(use: "test.stubborn"),
                    PlanStep(use: "app.open", with: ["app": "Linear"]),
                ], adding: [stubborn])
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await log.calls.isEmpty)
    }
}

@MainActor
private final class StubSelection: SelectionReading {
    private(set) var reads = 0
    private let text: String

    init(text: String) { self.text = text }

    func selectedText(for context: ContextSnapshot) async throws -> String {
        reads += 1
        return text
    }
}
