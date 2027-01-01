import SwiftUI

/// Draws Markdown a model is writing or has written.
struct MarkdownView: View {
    let text: String
    let copy: (String) -> Void
    @State private var blocks: [MarkdownBlock] = []

    var body: some View {
        MarkdownBlocksView(blocks: blocks, copy: copy)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: text) {
                let parsed = await Self.parse(text)
                // Newer text is on its way.
                guard !Task.isCancelled else { return }
                blocks = parsed
            }
    }

    @concurrent
    private static func parse(_ text: String) async -> [MarkdownBlock] {
        MarkdownBlock.parse(text)
    }
}

private struct MarkdownBlocksView: View {
    let blocks: [MarkdownBlock]
    var spacing: CGFloat = 10
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            // Text is only added at the end while a model writes, so places are stable.
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(for: block, isFirst: index == 0)
            }
        }
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock, isFirst: Bool) -> some View {
        switch block {
        case .paragraph(let text): Text(text).font(.body).lineSpacing(3)
        case .heading(let level, let text):
            Text(text)
                .font(level == 1 ? .title2 : level == 2 ? .title3 : .headline)
                .fontWeight(.semibold)
                .padding(.top, isFirst ? 0 : 6)
                .accessibilityAddTraits(.isHeader)
        case .code(let language, let code):
            CodeBlockView(language: language, code: code, copy: copy)
        case .quote(let blocks):
            MarkdownBlocksView(blocks: blocks, copy: copy)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule().fill(.tertiary).frame(width: 3)
                }
        case .list(let start, let items): list(items, from: start)
        case .table(let header, let rows, let alignments):
            MarkdownTableView(header: header, rows: rows, alignments: alignments)
        case .rule: Divider()
        }
    }

    private func list(_ items: [MarkdownBlock.Item], from start: Int?) -> some View {
        // A grid, so that the text lines up after 9 as it does after 10.
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                GridRow {
                    marker(for: item, number: start.map { $0 + index })
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    MarkdownBlocksView(blocks: item.blocks, spacing: 5, copy: copy)
                }
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func marker(for item: MarkdownBlock.Item, number: Int?) -> some View {
        if let isChecked = item.isChecked {
            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                .accessibilityLabel(isChecked ? "Done" : "Not done")
        } else if let number {
            Text("\(number).").monospacedDigit()
        } else {
            Text("•")
        }
    }
}

private struct CodeBlockView: View {
    let language: String?
    let code: String
    let copy: (String) -> Void
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "code")
                Spacer()
                Button(
                    isCopied ? "Copied" : "Copy",
                    systemImage: isCopied ? "checkmark" : "square.on.square"
                ) {
                    copy(code)
                    isCopied = true
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCopied ? "Copied" : "Copy code")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            ScrollView(.horizontal) {
                Text(code)
                    .font(.system(.callout, design: .monospaced))
                    .lineSpacing(2)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            .scrollIndicators(.automatic)
        }
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 10))
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }
}

private struct MarkdownTableView: View {
    let header: [AttributedString]
    let rows: [[AttributedString]]
    let alignments: [MarkdownBlock.Alignment]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 7) {
            GridRow { cells(header).fontWeight(.semibold) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Divider()
                GridRow { cells(row) }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 10))
    }

    private func cells(_ texts: [AttributedString]) -> some View {
        ForEach(Array(texts.enumerated()), id: \.offset) { column, text in
            Text(text).gridColumnAlignment(alignment(of: column))
        }
    }

    private func alignment(of column: Int) -> HorizontalAlignment {
        guard alignments.indices.contains(column) else { return .leading }
        return switch alignments[column] {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}
