import SolonCore
import SwiftUI

struct ResultRowView: View {
    let row: PanelModel.Row
    /// ⌘ and this number runs the row. Nil after the ninth.
    let number: Int?
    let isSelected: Bool
    let run: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    private var isCalculation: Bool { row.category == .calculation }

    var body: some View {
        Button(action: run) {
            HStack(spacing: 10) {
                ActionIconView(icon: row.icon)
                Text(title)
                    .font(isCalculation ? .title.weight(.medium) : .body)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 12)
                if let subtitle = row.subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let number { KeyCap("⌘\(number)") }
            }
            .padding(.horizontal, 10)
            .frame(height: isCalculation ? 56 : 40)
            .background(Color.primary.opacity(highlight), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Only shows that the row can be clicked. Moving the selection as well would change what
        // ⏎ does whenever the list appears under a resting mouse.
        .onHover { isHovered = $0 }
        .accessibilityLabel([row.title, row.subtitle].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var highlight: Double {
        if isSelected { return contrast == .increased ? 0.3 : 0.12 }
        return isHovered ? 0.05 : 0
    }

    /// The title with the letters the user typed in bold.
    private var title: AttributedString {
        var title = AttributedString(row.title)
        for offset in row.matches {
            let start = title.characters.index(title.startIndex, offsetBy: offset)
            title[start..<title.characters.index(after: start)].inlinePresentationIntent =
                .stronglyEmphasized
        }
        return title
    }
}
