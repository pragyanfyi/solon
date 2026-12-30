import Foundation
import UniformTypeIdentifiers

/// Decides from its path alone whether a file belongs in search results.
struct FileFilter {
    /// Folders that tools fill with files nobody looks for by name.
    private static let generatedFolders: Set<Substring> = [
        "node_modules", "bower_components", "DerivedData", "Pods", "Carthage", "__pycache__",
        "site-packages",
    ]

    private let folders: [[Substring]]
    private let libraries: [[Substring]]
    /// Asking the system about an extension is slow, and a search sees the same few often.
    private var packageExtensions: [String: Bool] = [:]

    init(folders: [URL], home: URL) {
        // Spotlight reports real paths, so a folder reached through a link needs both.
        self.folders = folders.flatMap { [$0.path, Self.realPath($0.path)] }.map(Self.split)
        self.libraries = [home.path, Self.realPath(home.path)].map { Self.split($0) + ["Library"] }
    }

    mutating func allows(_ path: String) -> Bool {
        let components = Self.split(path)
        // The innermost folder decides, so noise above a folder the user chose is ignored.
        guard
            let folder = folders.filter({ components.starts(with: $0) })
                .max(by: { $0.count < $1.count }),
            components.count > folder.count
        else { return false }
        for library in libraries
        where components.starts(with: library) && !folder.starts(with: library) { return false }

        let inside = components.dropFirst(folder.count)
        if inside.contains(where: { $0.hasPrefix(".") || Self.generatedFolders.contains($0) }) {
            return false
        }
        // Apps have their own search.
        if Self.fileExtension(components[components.count - 1]) == "app" { return false }
        for parent in inside.dropLast() where isPackage(parent) { return false }
        return true
    }

    /// Whether Finder shows a folder with this name as a single file.
    private mutating func isPackage(_ name: Substring) -> Bool {
        let fileExtension = Self.fileExtension(name)
        guard !fileExtension.isEmpty else { return false }
        if let known = packageExtensions[fileExtension] { return known }
        let isPackage = [UTType.package, .bundle].contains {
            UTType(tag: fileExtension, tagClass: .filenameExtension, conformingTo: $0)?
                .isDeclared == true
        }
        packageExtensions[fileExtension] = isPackage
        return isPackage
    }

    private static func fileExtension(_ name: Substring) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return name[name.index(after: dot)...].lowercased()
    }

    private static func split(_ path: String) -> [Substring] {
        path.split(separator: "/")
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
