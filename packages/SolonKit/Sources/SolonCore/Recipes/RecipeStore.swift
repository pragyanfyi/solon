import Foundation

/// A recipe and the name of its file, without the extension.
///
/// The id stays the same when the recipe is renamed, so shortcuts and favourites keep working.
public struct StoredRecipe: Sendable, Equatable, Identifiable {
    public let id: String
    public var recipe: Recipe

    public init(id: String, recipe: Recipe) {
        self.id = id
        self.recipe = recipe
    }
}

/// Keeps each recipe in its own JSON file, so that people can read, edit, sync and share them.
///
/// An actor, so that reading files stays off the main thread and changes do not overlap.
public actor RecipeStore {
    /// Everything found in the folder, ordered by file name.
    public struct Contents: Sendable, Equatable {
        public var recipes: [StoredRecipe] = []
        public var problems: [Problem] = []
    }

    /// A file that could not be read. It is left as it is, so the user can repair it.
    public struct Problem: Sendable, Equatable {
        public var file: URL
        /// Why, in words for the user.
        public var reason: String
    }

    private let directory: URL
    private let files = FileManager.default

    /// The folder is created when the first recipe is saved.
    public init(directory: URL) {
        self.directory = directory
    }

    /// Reads every recipe. A file that cannot be read is reported next to the others. Throws
    /// only if the folder itself cannot be read.
    public func load() throws -> Contents {
        guard files.fileExists(atPath: directory.path(percentEncoded: false)) else {
            return Contents()
        }
        let found = try files.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var contents = Contents()
        for file in found {
            do {
                let recipe = try read(file)
                let id = file.deletingPathExtension().lastPathComponent
                contents.recipes.append(StoredRecipe(id: id, recipe: recipe))
            } catch {
                contents.problems.append(
                    Problem(file: file, reason: error.localizedDescription))
            }
        }
        return contents
    }

    /// Saves a new recipe under an id made from its name. Never replaces an existing file, even
    /// a broken one.
    public func add(_ recipe: Recipe) throws -> StoredRecipe {
        let base = Self.slug(for: recipe.name)
        var id = base
        var number = 2
        while files.fileExists(atPath: try file(for: id).path(percentEncoded: false)) {
            id = "\(base)-\(number)"
            number += 1
        }
        let stored = StoredRecipe(id: id, recipe: recipe)
        try save(stored)
        return stored
    }

    /// Writes a recipe, replacing the file it was loaded from.
    public func save(_ stored: StoredRecipe) throws {
        let file = try file(for: stored.id)
        let data = try stored.recipe.json()
        // A recipe built in code can hold what a file may not, such as an empty name. Find out
        // now, not the next time Solon starts.
        _ = try Recipe(json: data)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        // An atomic write replaces a link itself. Follow it, for people who keep their recipes
        // in another folder and link to them.
        try data.write(to: file.resolvingSymlinksInPath(), options: .atomic)
    }

    public func remove(_ id: StoredRecipe.ID) throws {
        try files.removeItem(at: file(for: id))
    }

    private func read(_ file: URL) throws -> Recipe {
        // Checked before opening: reading a pipe would wait forever.
        let values = try file.resolvingSymlinksInPath()
            .resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else {
            throw RecipeFormatError.malformed("It is not a file.")
        }
        guard (values.fileSize ?? 0) <= Recipe.maximumSize else {
            throw RecipeFormatError.tooLarge
        }
        return try Recipe(json: Data(contentsOf: file))
    }

    /// An id must name a file directly inside the folder.
    private func file(for id: String) throws -> URL {
        guard !id.isEmpty, !id.hasPrefix("."), !id.contains("/"), !id.contains("\0") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return directory.appending(path: "\(id).json", directoryHint: .notDirectory)
    }

    /// "Café Setup!" becomes "cafe-setup".
    private static func slug(for name: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let words = latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let slug = words.joined(separator: "-").prefix(60)
        return slug.isEmpty ? "recipe" : String(slug)
    }
}
