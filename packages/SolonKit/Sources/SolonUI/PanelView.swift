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
                ProposalView(proposal: proposal)
            } else if !model.rows.isEmpty {
                Divider()
                results
            }
            if let status = model.status {
                Divider()
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
            TextField("Search apps, or ask anything…", text: $model.query)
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

/// Text a model is writing, with what ⏎ and Esc do.
private struct ProposalView: View {
    let proposal: PanelModel.Proposal

    var body: some View {
        VStack(spacing: 0) {
            if !proposal.text.isEmpty {
                ScrollView {
                    Text(proposal.text)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                .frame(maxHeight: 360)
                Divider()
            }
            HStack(spacing: 8) {
                if proposal.isFinished {
                    Text("⏎ Replace selection")
                } else {
                    ProgressView().controlSize(.small)
                    Text("Writing…")
                }
                Spacer()
                Text("esc Cancel")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 36)
        }
    }
}

private struct ResultRowView: View {
    let row: PanelModel.Row
    let isSelected: Bool

    var body: some View {
        HStack {
            Text(row.title)
                .font(.body)
            Spacer()
            if let subtitle = row.subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(
            isSelected ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }
}
