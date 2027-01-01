import SwiftUI

/// The bottom line of the panel: what each key does now. Clicking works too.
struct PanelFooter: View {
    let model: PanelModel

    var body: some View {
        HStack(spacing: 6) {
            if let proposal = model.proposal {
                if !proposal.isFinished {
                    ProgressView().controlSize(.small)
                    Text("Writing…").foregroundStyle(.secondary)
                }
                Spacer()
                back(proposal.isFinished ? "Back" : "Stop")
                KeyButton(
                    proposal.purpose == .copy ? "Copy" : "Replace", key: "⏎", role: .primary
                ) { await model.submit() }
                .disabled(!proposal.isFinished || proposal.isAccepted)
            } else if let confirmation = model.confirmation {
                Spacer()
                back("Cancel")
                KeyButton(
                    confirmation.preview.confirmTitle,
                    key: confirmation.isDestructive ? "⌘⏎" : "⏎",
                    role: confirmation.isDestructive ? .destructive : .primary
                ) { await model.confirm() }
            } else {
                if let title = model.questionTitle {
                    KeyButton(title, key: "⇥") { await model.ask() }
                }
                Spacer()
                if let row = model.selectedRow {
                    if let alternative = row.alternativeTitle {
                        KeyButton(alternative, key: "⌘⏎") { await model.submitAlternative() }
                    }
                    KeyButton(row.verb, key: "⏎", role: .primary) { await model.runSelected() }
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    private func back(_ title: String) -> some View {
        KeyButton(title, key: "esc") { _ = model.goBack() || model.close() }
    }
}

/// A button that shows the key that does the same. The panel handles the keys itself, because
/// text views would otherwise take some of them.
struct KeyButton: View {
    enum Role { case normal, primary, destructive }

    let title: String
    let key: String
    let role: Role
    let action: () async -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    init(
        _ title: String, key: String, role: Role = .normal, action: @escaping () async -> Void
    ) {
        self.title = title
        self.key = key
        self.role = role
        self.action = action
    }

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 6) {
                Text(title).lineLimit(1)
                KeyCap(key)
            }
            .fontWeight(role == .normal ? .regular : .medium)
            .foregroundStyle(
                role == .destructive
                    ? AnyShapeStyle(.red)
                    : role == .primary ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
            )
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: 28)
            .background(Color.primary.opacity(isHovered && isEnabled ? 0.1 : 0), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }
}

/// A key, such as ⌘1. VoiceOver skips it, because it reads the name of what the key does.
struct KeyCap: View {
    let key: String

    init(_ key: String) { self.key = key }

    var body: some View {
        Text(key)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 18)
            .background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 5))
            .fixedSize()
            .accessibilityHidden(true)
    }
}
