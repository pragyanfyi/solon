import SolonCore
import SwiftUI

/// The command panel: a search field and a list of results.
public struct PanelView: View {
    @Bindable var model: PanelModel
    @FocusState private var searchFocused: Bool

    public init(model: PanelModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            searchField
            if let proposal = model.proposal {
                Divider()
                ProposalView(
                    proposal: proposal,
                    accept: { Task { await model.submit() } },
                    cancel: { model.cancelProposal() })
            } else if let confirmation = model.confirmation {
                Divider()
                ConfirmationView(
                    preview: confirmation.preview,
                    isDestructive: confirmation.isDestructive,
                    confirm: { Task { await model.confirm() } },
                    cancel: { model.cancelConfirmation() })
            } else if !model.rows.isEmpty {
                Divider()
                results
            }
            if let status = model.status {
                Divider()
                HStack(spacing: 12) {
                    Text(status)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let link = model.statusLink {
                        Link(link.title, destination: link.url)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .frame(width: 680)
        // Scroll views can shrink to nothing, and the window would then hide their content.
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onChange(of: model.focusRequest, initial: true) { searchFocused = true }
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
            TextField("Search or ask anything…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.title2)
                .focused($searchFocused)
                .onKeyPress(.downArrow) {
                    model.moveSelection(by: 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    model.moveSelection(by: -1)
                    return .handled
                }
                .onSubmit {
                    Task { await model.submit() }
                }
            if model.isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("Working")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                        ResultRowView(row: row, isSelected: index == model.selectedIndex)
                            .id(row.id)
                            .onTapGesture {
                                model.select(row.id)
                                Task { await model.runSelected() }
                            }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 360)
            .onChange(of: model.selectedIndex) { _, index in
                guard model.rows.indices.contains(index) else { return }
                proxy.scrollTo(model.rows[index].id)
            }
        }
    }
}

/// Text a model is writing, with what ⏎ does with it.
private struct ProposalView: View {
    /// Models write bold text and code as Markdown, even when asked for plain text. Lines stay
    /// as they are, and so does text that is not valid Markdown.
    private static func formatted(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    let proposal: PanelModel.Proposal
    let accept: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !proposal.text.isEmpty {
                ScrollView {
                    Text(
                        proposal.purpose == .copy
                            ? Self.formatted(proposal.text) : AttributedString(proposal.text)
                    )
                    .font(.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
                .frame(maxHeight: 360)
                Divider()
            }
            HStack(spacing: 8) {
                if !proposal.isFinished {
                    ProgressView().controlSize(.small)
                    Text("Writing…")
                }
                Spacer()
                Button(
                    proposal.purpose == .copy && proposal.isFinished ? "Back" : "Cancel",
                    action: cancel)
                Button(proposal.purpose == .copy ? "Copy" : "Replace", action: accept)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!proposal.isFinished || proposal.isAccepted)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 48)
        }
    }
}

/// What an action will do, before it does it.
private struct ConfirmationView: View {
    let preview: ActionPreview
    let isDestructive: Bool
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(preview.title).font(.headline)
                    ForEach(Array(preview.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            if preview.steps.count > 1 {
                                Text("\(index + 1)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Text(step).textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .frame(maxHeight: 360)
            Divider()
            HStack(spacing: 8) {
                if isDestructive {
                    Text("Press ⌘⏎ to confirm").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                if isDestructive {
                    Button(preview.confirmTitle, role: .destructive, action: confirm)
                        .keyboardShortcut(.return, modifiers: .command)
                } else {
                    Button(preview.confirmTitle, action: confirm)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .frame(height: 48)
        }
    }
}

private struct ResultRowView: View {
    let row: PanelModel.Row
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ActionIconView(icon: row.icon)
            Text(row.title)
                .font(.body)
                .lineLimit(1)
            Spacer()
            if let subtitle = row.subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if isSelected, let alternative = row.alternativeTitle {
                Text("⌘⏎ \(alternative)")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(
            isSelected ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }
}
