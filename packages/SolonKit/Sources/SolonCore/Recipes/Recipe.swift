import Foundation

/// A saved plan with a name and optional triggers. It is data, never code.
///
/// Reading a recipe checks only its format. Whether its steps can run depends on the
/// capabilities Solon has, which `Plan.validated(with:)` checks.
public struct Recipe: Sendable, Equatable {
    /// The only format this version of Solon reads and writes.
    public static let formatVersion = 1

    public var name: String
    public var triggers: [RecipeTrigger]
    /// Tools the recipe needs, such as `ffmpeg`. Nothing checks for them yet, because Solon
    /// cannot detect tools. Until then a step that uses one is an unknown capability.
    public var requires: [String]
    public var plan: Plan

    public init(
        name: String, triggers: [RecipeTrigger] = [], requires: [String] = [], plan: Plan
    ) {
        self.name = name
        self.triggers = triggers
        self.requires = requires
        self.plan = plan
    }
}

/// Something besides the panel that runs a recipe.
public enum RecipeTrigger: Sendable, Equatable {
    case hotkey(HotkeyCombination)
}
