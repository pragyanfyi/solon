import AppKit
import SwiftUI

/// Settings → About.
struct AboutSettingsView: View {
    private static let repository = "https://github.com/pragyanfyi/solon"

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Solon").font(.title).fontWeight(.semibold)
            Text(version).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Free and open source, under the MIT license.").font(.callout)
            HStack(spacing: 16) {
                link("Source Code", "")
                link("Report a Problem", "/issues")
                link("License", "/blob/main/LICENSE")
            }
            .font(.callout)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "Version \(version) (\(build))"
    }

    @ViewBuilder private func link(_ title: String, _ path: String) -> some View {
        if let url = URL(string: Self.repository + path) { Link(title, destination: url) }
    }
}
