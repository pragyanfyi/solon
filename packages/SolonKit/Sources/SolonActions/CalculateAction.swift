import Foundation
import SolonCore

/// Shows the result of a calculation the user typed, and copies it.
public struct CalculateAction: Action {
    public let id: ActionID = "calculate"
    public var title: String { "= " + Arithmetic.format(value, locale: locale) }
    public var category: ActionCategory { .calculation }
    public var verb: String { "Copy" }
    public let icon: ActionIcon = .symbol("equal.square")

    private let value: Decimal
    private let locale: Locale
    private let copy: @Sendable (String) async -> Void

    /// Nil if the text is not a calculation.
    public init?(
        _ text: String, locale: Locale = .current, copy: @escaping @Sendable (String) async -> Void
    ) {
        guard let value = Arithmetic.evaluate(text, locale: locale) else { return nil }
        self.value = value
        self.locale = locale
        self.copy = copy
    }

    public func perform(_ invocation: ActionInvocation) async throws -> ActionResult {
        // Without separators between thousands, which other apps may not understand.
        await copy(Arithmetic.format(value, locale: locale, grouped: false))
        return .dismiss
    }
}
