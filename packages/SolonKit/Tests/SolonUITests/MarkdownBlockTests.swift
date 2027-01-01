import Foundation
import Testing

@testable import SolonUI

struct MarkdownBlockTests {
    private func text(_ blocks: [MarkdownBlock]) -> AttributedString? {
        guard case .paragraph(let text)? = blocks.first, blocks.count == 1 else { return nil }
        return text
    }

    @Test func readsTheBlocksModelsWrite() {
        let blocks = MarkdownBlock.parse(
            """
            ## Steps

            3. One
            4. Two
               - Nested

            - [x] Done
            - [ ] Open

            > Quoted

            ```swift
            let a = "b"

            print(a)
            ```

            ---
            """)
        #expect(
            blocks == [
                .heading(level: 2, "Steps"),
                .list(
                    start: 3,
                    [
                        .init(blocks: [.paragraph("One")]),
                        .init(blocks: [
                            .paragraph("Two"),
                            .list(start: nil, [.init(blocks: [.paragraph("Nested")])]),
                        ]),
                    ]),
                .list(
                    start: nil,
                    [
                        .init(blocks: [.paragraph("Done")], isChecked: true),
                        .init(blocks: [.paragraph("Open")], isChecked: false),
                    ]),
                .quote([.paragraph("Quoted")]),
                .code(language: "swift", "let a = \"b\"\n\nprint(a)"),
                .rule,
            ])
    }

    @Test func readsTables() {
        #expect(
            MarkdownBlock.parse("| A | B |\n|:--|--:|\n| 1 | 2 |") == [
                .table(
                    header: ["A", "B"], rows: [["1", "2"]], alignments: [.leading, .trailing])
            ])
    }

    @Test func codeThatIsStillBeingWrittenIsAlreadyCode() {
        #expect(
            MarkdownBlock.parse("```sh\nls -l") == [.code(language: "sh", "ls -l")])
    }

    @Test func combinesInlineStyles() throws {
        let text = try #require(text(MarkdownBlock.parse("a **b *c*** `d`")))
        let intents = text.runs.map(\.inlinePresentationIntent)
        #expect(String(text.characters) == "a b c d")
        #expect(
            intents == [
                nil, .stronglyEmphasized, [.stronglyEmphasized, .emphasized], nil, .code,
            ])
    }

    @Test func keepsLineBreaksQuotationMarksAndHTML() throws {
        let source = "It's \"fine\" -- really\n<b>next</b>"
        #expect(text(MarkdownBlock.parse(source)).map { String($0.characters) } == source)
    }

    @Test(arguments: [
        ("[a](https://example.com)", "https://example.com"),
        ("[a](mailto:a@example.com)", "mailto:a@example.com"),
        // An image becomes a link, so that nothing is loaded.
        ("![a](https://example.com/a.png)", "https://example.com/a.png"),
        ("[a](file:///Applications/Calculator.app)", nil),
        ("[a](shortcuts://run-shortcut?name=x)", nil),
        ("[a](javascript:alert(1))", nil),
        ("[a](/etc/passwd)", nil),
    ])
    func linksOnlyToTheWebAndEmail(_ source: String, _ link: String?) throws {
        let text = try #require(text(MarkdownBlock.parse(source)))
        #expect(String(text.characters) == "a")
        #expect(text.runs.first?.link?.absoluteString == link)
    }

    @Test func deepNestingIsShownAsText() {
        #expect(!MarkdownBlock.parse(String(repeating: "> ", count: 200) + "deep").isEmpty)
    }
}
