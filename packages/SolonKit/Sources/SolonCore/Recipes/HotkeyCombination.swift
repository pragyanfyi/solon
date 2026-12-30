import Foundation

/// A keyboard shortcut as written in a recipe, such as `opt+1` or `ctrl+shift+left`.
///
/// Holds names, not key codes: the app looks up the code when it registers the shortcut.
public struct HotkeyCombination: Sendable, Hashable, CustomStringConvertible {
    public enum Modifier: String, Sendable, CaseIterable {
        // In the order macOS shows them, which is also the order they are printed in.
        case control = "ctrl"
        case option = "opt"
        case shift
        case command = "cmd"
    }

    public let modifiers: Set<Modifier>
    /// A lowercase letter, a digit, a punctuation mark or a name such as `space` or `f5`.
    public let key: String

    /// Returns `nil` if `text` is not a shortcut Solon can register.
    ///
    /// Without ⌃, ⌥ or ⌘ only function keys are allowed. Anything else would take a key away
    /// from normal typing in every app.
    public init?(_ text: String) {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.popLast(), Self.keys.contains(key) else { return nil }

        var modifiers: Set<Modifier> = []
        for part in parts {
            guard let modifier = Self.modifier(named: part), modifiers.insert(modifier).inserted
            else { return nil }
        }
        guard Self.functionKeys.contains(key) || !modifiers.subtracting([.shift]).isEmpty
        else { return nil }
        self.modifiers = modifiers
        self.key = key
    }

    public var description: String {
        let names = Modifier.allCases.filter(modifiers.contains).map(\.rawValue)
        return (names + [key]).joined(separator: "+")
    }

    private static func modifier(named name: String) -> Modifier? {
        switch name {
        case "control": .control
        case "option", "alt": .option
        case "command": .command
        default: Modifier(rawValue: name)
        }
    }

    private static let functionKeys = Set((1...20).map { "f\($0)" })
    /// "+" separates keys, so the key it is on is written as "=".
    private static let keys = functionKeys.union(
        "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./`".map(String.init)
    ).union([
        "space", "return", "tab", "escape", "delete", "left", "right", "up", "down", "home", "end",
        "pageup", "pagedown",
    ])
}
