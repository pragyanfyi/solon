import SolonCore
import SwiftUI

/// The command panel: one bar of glass that grows when there is something to show.
public struct PanelView: View {
    public static let width: CGFloat = 680
    /// Room around the glass for its shadow.
    public static let margin: CGFloat = 40
    /// How long the glass takes to reach a new height.
    public static let resizeDuration = 0.22
    private static let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    @Bindable var model: PanelModel
    private let settings: GeneralSettingsModel
    /// Gets the height the panel needs, and returns whether to animate to it.
    private let resize: (CGFloat) -> Bool
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    /// The height of the glass. Nil until the content has been measured.
    @State private var height: CGFloat?

    public init(
        model: PanelModel, settings: GeneralSettingsModel = GeneralSettingsModel(),
        resize: @escaping (CGFloat) -> Bool = { _ in false }
    ) {
        self.model = model
        self.settings = settings
        self.resize = resize
    }

    public var body: some View {
        content
            .frame(width: Self.width)
            // Scroll views can shrink to nothing, and the window would then hide their content.
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: { new in
                let isAnimated = resize(new) && !reduceMotion
                withAnimation(isAnimated ? .smooth(duration: Self.resizeDuration) : nil) {
                    height = new
                }
            }
            .frame(height: height, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor).opacity(isClear ? dimming : 0))
            .clipShape(Self.shape)
            // One surface only: glass on top of glass is hard to read.
            .glassEffect(isClear ? .clear : .regular, in: Self.shape)
            .background { GlassShadow(shape: Self.shape) }
            .padding(Self.margin)
            // The margin belongs to the window, but looks like the app behind it.
            .background {
                Color.clear.contentShape(.rect).onTapGesture { model.onClose() }
                    .accessibilityHidden(true)
            }
            .onChange(of: model.focusRequest, initial: true) { searchFocused = true }
            .onChange(of: model.status) { _, status in
                if let status { announce(status) }
            }
            .onChange(of: model.proposal?.isFinished) { _, isFinished in
                if isFinished == true { announce("Finished writing") }
            }
    }

    /// What the user asked macOS for matters more than how the panel looks.
    private var isClear: Bool {
        settings.usesClearGlass && !reduceTransparency && contrast == .standard
    }

    /// Clear glass does not blur what is behind it enough to read text on top, so it needs a
    /// layer in between. The bar alone has less to read than results or an answer.
    private var dimming: Double { isExpanded ? 0.78 : 0.45 }

    private var isExpanded: Bool {
        model.proposal != nil || model.confirmation != nil || !model.rows.isEmpty
    }

    private var content: some View {
        VStack(spacing: 0) {
            searchField
            if let summary = model.contextSummary {
                ContextChip(text: summary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 48)
                    .padding(.bottom, 12)
            }
            if let proposal = model.proposal {
                PanelDivider()
                ProposalView(proposal: proposal, copy: model.onCopy)
            } else if let confirmation = model.confirmation {
                PanelDivider()
                ConfirmationView(preview: confirmation.preview)
            } else if !model.rows.isEmpty {
                PanelDivider()
                results
            }
            if let status = model.status {
                PanelDivider()
                StatusView(
                    text: status, isFailure: model.statusIsFailure, link: model.statusLink,
                    retry: model.canRetry ? { Task { await model.retry() } } : nil)
            }
            if isExpanded {
                PanelDivider()
                PanelFooter(model: model)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Ask anything, or search…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.title2)
                .focused($searchFocused)
                .onKeyPress(.downArrow) { move(by: 1) }
                .onKeyPress(.upArrow) { move(by: -1) }
                .onKeyPress(keys: [.tab]) { press in
                    // ⇧⇥ still moves the keyboard to the buttons.
                    guard press.modifiers.isEmpty, model.questionTitle != nil else {
                        return .ignored
                    }
                    if press.phase == .down { Task { await model.ask() } }
                    return .handled
                }
                .onSubmit {
                    Task { await model.submit() }
                }
            if model.isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("Working")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
    }

    private func move(by offset: Int) -> KeyPress.Result {
        model.moveSelection(by: offset)
        // The keyboard stays in the search field, so VoiceOver would not notice.
        if let row = model.selectedRow, model.proposal == nil, model.confirmation == nil {
            announce("\(row.title), \(row.section)")
        }
        return .handled
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                        if index == 0 || model.rows[index - 1].section != row.section {
                            Text(row.section)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, index == 0 ? 4 : 10)
                                .padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ResultRowView(
                            row: row, number: index < 9 ? index + 1 : nil,
                            isSelected: index == model.selectedIndex
                        ) {
                            Task { await model.runRow(at: index) }
                        }
                        .id(row.id)
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 380)
            .onChange(of: model.selectedIndex) { _, index in
                guard model.rows.indices.contains(index) else { return }
                proxy.scrollTo(model.rows[index].id)
            }
        }
    }
}

/// A shadow around the glass and not under it, where it would show through.
///
/// The window's own shadow does not follow the glass while it changes size.
private struct GlassShadow: View {
    let shape: RoundedRectangle

    var body: some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
            .overlay { shape.fill(.black).blendMode(.destinationOut) }
            .compositingGroup()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct PanelDivider: View {
    var body: some View {
        Divider().padding(.horizontal, 18)
    }
}

/// Says what Solon will act on.
private struct ContextChip: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "text.cursor")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Color.primary.opacity(0.08), in: .capsule)
    }
}

private struct StatusView: View {
    let text: String
    let isFailure: Bool
    let link: (title: String, url: URL)?
    let retry: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle")
                .foregroundStyle(isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .accessibilityLabel(isFailure ? "Error" : "Message")
            Text(text)
                .foregroundStyle(isFailure ? .primary : .secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let link { Link(link.title, destination: link.url) }
            if let retry {
                Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                    .keyboardShortcut("r")
                    .help("Try again (⌘R)")
            }
        }
        .font(.callout)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(isFailure ? AnyShapeStyle(.red.opacity(0.1)) : AnyShapeStyle(.clear))
    }
}

/// Text a model is writing.
private struct ProposalView: View {
    let proposal: PanelModel.Proposal
    let copy: (String) -> Void

    var body: some View {
        if !proposal.text.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let original = proposal.original {
                        Text(original.trimmingCharacters(in: .whitespacesAndNewlines))
                            .foregroundStyle(.secondary)
                            .strikethrough()
                            .lineLimit(4)
                            .accessibilityLabel("Before: \(original)")
                    }
                    if proposal.purpose == .copy {
                        MarkdownView(text: proposal.text, copy: copy)
                    } else {
                        // Exactly what will be put in place.
                        Text(proposal.text).lineSpacing(3).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .frame(maxHeight: 420)
        }
    }
}

/// What an action will do, before it does it.
private struct ConfirmationView: View {
    let preview: ActionPreview

    var body: some View {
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
            .padding(18)
        }
        .frame(maxHeight: 360)
    }
}
