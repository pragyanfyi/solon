import Foundation
import Markdown
import SwiftUI

/// A piece of a Markdown document that `MarkdownView` can draw.
///
/// Built from the parser's tree away from the main actor, so views only get plain values.
indirect enum MarkdownBlock: Sendable, Equatable {
    struct Item: Sendable, Equatable {
        var blocks: [MarkdownBlock]
        /// For task lists.
        var isChecked: Bool?
    }

    enum Alignment: Sendable { case leading, center, trailing }

    case paragraph(AttributedString)
    case heading(level: Int, AttributedString)
    case code(language: String?, String)
    case quote([MarkdownBlock])
    /// `start` is nil when the items are not numbered.
    case list(start: Int?, [Item])
    case table(header: [AttributedString], rows: [[AttributedString]], alignments: [Alignment])
    case rule

    static func parse(_ text: String) -> [MarkdownBlock] {
        // Answers may contain code and quotations, whose quotation marks must stay as they are.
        let document = Document(parsing: text, options: [.disableSmartOpts])
        return blocks(in: document, depth: 0)
    }

    /// Deeper nesting is shown as text, so that odd input cannot exhaust the stack.
    private static let maximumDepth = 12

    private static func blocks(in parent: any Markup, depth: Int) -> [MarkdownBlock] {
        guard depth < maximumDepth else {
            return [.paragraph(AttributedString(parent.format()))]
        }
        return parent.children.compactMap { block(from: $0, depth: depth) }
    }

    private static func block(from markup: any Markup, depth: Int) -> MarkdownBlock? {
        switch markup {
        case let paragraph as Paragraph: .paragraph(MarkdownInlines.text(of: paragraph))
        case let heading as Heading:
            .heading(level: heading.level, MarkdownInlines.text(of: heading))
        case let code as CodeBlock:
            .code(
                language: code.language.flatMap { $0.isEmpty ? nil : $0 },
                code.code.hasSuffix("\n") ? String(code.code.dropLast()) : code.code)
        case let quote as BlockQuote: .quote(blocks(in: quote, depth: depth + 1))
        case let list as OrderedList:
            .list(start: Int(list.startIndex), items(of: list, depth: depth))
        case let list as UnorderedList: .list(start: nil, items(of: list, depth: depth))
        case let table as Markdown.Table: self.table(from: table)
        case is ThematicBreak: .rule
        // Shown as it was written, never interpreted.
        case let html as HTMLBlock:
            .paragraph(AttributedString(html.rawHTML.trimmingCharacters(in: .newlines)))
        default: .paragraph(AttributedString(markup.format()))
        }
    }

    private static func items(of list: any ListItemContainer, depth: Int) -> [Item] {
        list.listItems.map {
            Item(
                blocks: blocks(in: $0, depth: depth + 1),
                isChecked: $0.checkbox.map { $0 == .checked })
        }
    }

    private static func table(from table: Markdown.Table) -> MarkdownBlock {
        .table(
            header: table.head.cells.map { MarkdownInlines.text(of: $0) },
            rows: table.body.rows.map { $0.cells.map { MarkdownInlines.text(of: $0) } },
            alignments: table.columnAlignments.map {
                switch $0 {
                case .center: .center
                case .right: .trailing
                default: .leading
                }
            })
    }
}

/// Turns the text inside a block, with its bold words, code and links, into one string.
private enum MarkdownInlines {
    static func text(of parent: any Markup) -> AttributedString {
        children(of: parent, AttributeContainer())
    }

    private static func children(
        of parent: any Markup, _ attributes: AttributeContainer
    ) -> AttributedString {
        parent.children.reduce(into: AttributedString()) { $0 += text(from: $1, attributes) }
    }

    private static func text(
        from markup: any Markup, _ attributes: AttributeContainer
    ) -> AttributedString {
        func with(_ intent: InlinePresentationIntent) -> AttributeContainer {
            var result = attributes
            result.inlinePresentationIntent = (attributes.inlinePresentationIntent ?? []).union(
                intent)
            return result
        }
        switch markup {
        case let text as Markdown.Text: return AttributedString(text.string, attributes: attributes)
        case let code as InlineCode:
            return AttributedString(code.code, attributes: with(.code))
        case is Strong: return children(of: markup, with(.stronglyEmphasized))
        case is Emphasis: return children(of: markup, with(.emphasized))
        case is Strikethrough: return children(of: markup, with(.strikethrough))
        // Models break lines where they want a new line.
        case is SoftBreak, is LineBreak: return AttributedString("\n", attributes: attributes)
        case let link as Markdown.Link:
            return linked(children(of: link, attributes), to: link.destination)
        case let image as Markdown.Image:
            // Loading it would tell a server that the answer was read.
            return linked(children(of: image, attributes), to: image.source)
        case let html as InlineHTML:
            return AttributedString(html.rawHTML, attributes: attributes)
        default:
            return markup.childCount > 0
                ? children(of: markup, attributes)
                : AttributedString(markup.format(), attributes: attributes)
        }
    }

    /// Links only to web pages and email, because a model can write any address, including one
    /// that opens a file or controls an app.
    private static func linked(
        _ text: AttributedString, to destination: String?
    ) -> AttributedString {
        guard let url = destination.flatMap({ URL(string: $0) }),
            ["https", "http", "mailto"].contains(url.scheme?.lowercased())
        else { return text }
        var result = text.characters.isEmpty ? AttributedString(url.absoluteString) : text
        result.link = url
        // Glass can take on a color close to that of the link.
        result.swiftUI.underlineStyle = .single
        return result
    }
}
