import AppKit
import ApplicationServices
import SwiftUI

/// Settings → Permissions: what macOS lets Solon do, and why Solon needs it.
struct PermissionsSettingsView: View {
    @State private var isTrusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section {
                row(
                    "Accessibility", symbol: "accessibility",
                    detail: "To read and replace the text you select, and to move windows.",
                    page: "Privacy_Accessibility"
                ) {
                    Label(
                        isTrusted ? "Allowed" : "Not allowed",
                        systemImage: isTrusted
                            ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(isTrusted ? .green : .orange)
                }
                row(
                    "Files and Folders", symbol: "folder",
                    detail: "To find files on your Desktop and in Documents and Downloads.",
                    page: "Privacy_FilesAndFolders"
                ) { EmptyView() }
            } footer: {
                Text("Everything else in Solon works without these.")
            }
        }
        .formStyle(.grouped)
        .task {
            // macOS does not say when this changes, and the user may be changing it now.
            while !Task.isCancelled {
                isTrusted = AXIsProcessTrusted()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func row(
        _ title: String, symbol: String, detail: String, page: String,
        @ViewBuilder status: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                status().font(.callout)
            }
            Spacer(minLength: 12)
            Button("Open…") {
                let base = "x-apple.systempreferences:com.apple.preference.security"
                if let url = URL(string: "\(base)?\(page)") { NSWorkspace.shared.open(url) }
            }
            .accessibilityLabel("Open \(title) settings")
        }
        .padding(.vertical, 4)
    }
}
