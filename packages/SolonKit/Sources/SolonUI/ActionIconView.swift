import AppKit
import SolonCore
import SwiftUI
import UniformTypeIdentifiers

/// The picture at the start of a result. Decorative, so VoiceOver skips it.
struct ActionIconView: View {
    let icon: ActionIcon
    @State private var image: NSImage?

    var body: some View {
        Group {
            switch icon {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            case .file(let url):
                Group {
                    if let image = image ?? FileIcons.cached(url) {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Color.clear
                    }
                }
                .task(id: url) { image = await FileIcons.load(url) }
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// Icons as Finder shows them. Reading one can take milliseconds, which is too long to do
/// while the panel appears.
@MainActor
enum FileIcons {
    private static let cache = NSCache<NSURL, NSImage>()

    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    static func load(_ url: URL) async -> NSImage {
        if let image = cached(url) { return image }
        let image = await read(url)
        cache.setObject(image, forKey: url as NSURL)
        return image
    }

    @concurrent
    private static func read(_ url: URL) async -> sending NSImage {
        // Draws one small bitmap now, because an icon otherwise loads when it is first drawn.
        // Only apps have an icon of their own. Asking for that of a document could make macOS
        // ask the user for access to the folder it is in.
        let icon =
            url.pathExtension == "app"
            ? NSWorkspace.shared.icon(forFile: url.path)
            : NSWorkspace.shared.icon(
                for: url.hasDirectoryPath && url.pathExtension.isEmpty
                    ? .folder : UTType(filenameExtension: url.pathExtension) ?? .data)
        var rect = CGRect(x: 0, y: 0, width: 48, height: 48)
        guard let bitmap = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            return NSImage()
        }
        return NSImage(cgImage: bitmap, size: CGSize(width: 24, height: 24))
    }
}
