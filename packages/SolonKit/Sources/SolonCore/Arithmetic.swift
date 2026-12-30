import Foundation

/// Works out what the user typed, such as `12.5 * 4`, `(3 + 4)^2`, `20% of 150` or `80 + 15%`.
///
/// Uses `Decimal`, so `0.1 + 0.2` is exactly `0.3`.
public enum Arithmetic {
    /// Nil unless the whole text is a calculation with at least one operator. A lone number, a
    /// date such as `2026-12-31` and ordinary words are not.
    ///
    /// - Parameter locale: decides whether a comma in a number is a decimal point.
    public static func evaluate(_ text: String, locale: Locale = .current) -> Decimal? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, "=? ".contains(last) { text.removeLast() }
        guard text.count <= 200, !looksLikeDate(text),
            let tokens = tokens(in: text, commaIsDecimal: locale.decimalSeparator == ",")
        else { return nil }
        var parser = Parser(tokens: tokens)
        guard let value = parser.sum(), parser.isAtEnd, parser.hasOperator,
            !value.number.isNaN, abs(value.number) < largest
        else { return nil }
        return value.number
    }

    /// `Decimal` keeps 38 digits, so a larger whole number would end in made-up zeros.
    private static let largest = Decimal(sign: .plus, exponent: 38, significand: 1)

    /// Whole numbers in full, others with up to 12 digits but at least two after the point.
    public static func format(
        _ value: Decimal, locale: Locale = .current, grouped: Bool = true
    ) -> String {
        var (value, whole) = (value, Decimal())
        NSDecimalRound(&whole, &value, 0, .plain)
        let style = Decimal.FormatStyle(locale: locale)
            .grouping(grouped ? .automatic : .never)
        if whole == value { return value.formatted(style.precision(.fractionLength(0))) }
        guard abs(value) >= 1 else {
            return value.formatted(style.precision(.significantDigits(1...12)))
        }
        let wholeDigits = "\(abs(whole))".count
        return value.formatted(style.precision(.fractionLength(0...max(2, 12 - wholeDigits))))
    }

    private static func looksLikeDate(_ text: String) -> Bool {
        guard let match = text.wholeMatch(of: /(\d{1,4})([-\/])(\d{1,2})\2(\d{2}|\d{4})/),
            let first = Int(match.1), let second = Int(match.3), let last = Int(match.4)
        else { return false }
        let isDay = { (day: Int) in day >= 1 && day <= 31 }
        guard match.1.count != 4 else { return (1...12).contains(second) && isDay(last) }
        return isDay(first) && isDay(second) && min(first, second) <= 12
    }

    // MARK: Reading

    private enum Token: Equatable {
        case number(Decimal)
        case plus, minus, times, divide, power, percent, of, open, close
    }

    private static func tokens(in text: String, commaIsDecimal: Bool) -> [Token]? {
        var tokens: [Token] = []
        var rest = text[...]
        while let next = rest.first {
            if next.isWhitespace {
                rest.removeFirst()
            } else if next.isNumber || next == "." || (next == "," && commaIsDecimal) {
                guard let (number, end) = number(at: rest, commaIsDecimal: commaIsDecimal) else {
                    return nil
                }
                tokens.append(.number(number))
                rest = rest[end...]
            } else if rest.hasPrefix("**") {
                tokens.append(.power)
                rest = rest.dropFirst(2)
            } else if rest.prefix(2).lowercased() == "of" {
                tokens.append(.of)
                rest = rest.dropFirst(2)
            } else {
                switch next {
                case "+": tokens.append(.plus)
                case "-", "−", "–": tokens.append(.minus)
                case "*", "×", "x", "X", "·": tokens.append(.times)
                case "/", "÷": tokens.append(.divide)
                case "^": tokens.append(.power)
                case "%": tokens.append(.percent)
                case "(": tokens.append(.open)
                case ")": tokens.append(.close)
                default: return nil
                }
                rest.removeFirst()
            }
        }
        return tokens
    }

    private static func number(
        at text: Substring, commaIsDecimal: Bool
    ) -> (Decimal, Substring.Index)? {
        let digits: String
        let end: Substring.Index
        if commaIsDecimal {
            // 1.234,5 or 1 234,5. A point before three digits separates thousands.
            let grouped = /[0-9]{1,3}(?:[.\u{A0}\u{202F} ][0-9]{3})+(?![0-9])(?:,[0-9]+)?/
            if let match = text.prefixMatch(of: grouped) {
                let kept = match.0.filter { $0.isNumber || $0 == "," }
                (digits, end) = (kept.replacing(",", with: "."), match.range.upperBound)
            } else if let match = text.prefixMatch(of: /[0-9]+(?:[.,][0-9]+)?|[.,][0-9]+/) {
                (digits, end) = (String(match.0).replacing(",", with: "."), match.range.upperBound)
            } else {
                return nil
            }
        } else {
            // Groups of two digits are used in India: 1,00,000.
            let pattern =
                /(?:[0-9]{1,3}(?:,[0-9]{2,3})*,[0-9]{3}(?![0-9])|[0-9]+)(?:\.[0-9]+)?|\.[0-9]+/
            guard let match = text.prefixMatch(of: pattern) else { return nil }
            (digits, end) = (String(match.0).replacing(",", with: ""), match.range.upperBound)
        }
        // "1.2.3" and "1,2" are not numbers.
        if end < text.endIndex, ".,".contains(text[end]) { return nil }
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")).map { ($0, end) }
    }

    // MARK: Working out

    private struct Value {
        var number: Decimal
        /// Written as a percentage, so that adding it means adding a part: `80 + 15%`.
        var isPercentage = false
    }

    private struct Parser {
        let tokens: [Token]
        var position = 0
        var hasOperator = false
        /// Every bracket, sign and power goes one level deeper. Without a limit, a long row of
        /// them would use up the stack and crash.
        private var depth = 0

        init(tokens: [Token]) { self.tokens = tokens }

        var isAtEnd: Bool { position == tokens.count }

        private mutating func take(_ wanted: Token...) -> Token? {
            guard position < tokens.count, wanted.contains(tokens[position]) else { return nil }
            position += 1
            return tokens[position - 1]
        }

        mutating func sum() -> Value? {
            guard var left = product() else { return nil }
            while let sign = take(.plus, .minus) {
                guard let right = product() else { return nil }
                hasOperator = true
                let part =
                    right.isPercentage && !left.isPercentage
                    ? left.number * right.number : right.number
                left.number = sign == .plus ? left.number + part : left.number - part
                left.isPercentage = false
            }
            return left
        }

        private mutating func product() -> Value? {
            guard var left = signed() else { return nil }
            while true {
                let step = left.isPercentage ? take(.times, .divide, .of) : take(.times, .divide)
                guard let step else { return left }
                guard let right = signed() else { return nil }
                hasOperator = true
                if step == .divide {
                    guard right.number != 0 else { return nil }
                    left = Value(number: left.number / right.number)
                } else {
                    // "50% of 50%" is itself a percentage, of whatever comes next.
                    left = Value(
                        number: left.number * right.number,
                        isPercentage: step == .of && right.isPercentage)
                }
            }
        }

        private mutating func signed() -> Value? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= 20 else { return nil }
            guard let sign = take(.plus, .minus) else { return power() }
            guard var value = signed() else { return nil }
            if sign == .minus { value.number.negate() }
            return value
        }

        /// Binds more tightly than a minus sign before it: `-2^2` is -4.
        private mutating func power() -> Value? {
            guard let base = percentage() else { return nil }
            guard take(.power) != nil else { return base }
            guard let exponent = signed() else { return nil }
            hasOperator = true
            return Arithmetic.power(base.number, exponent.number).map { Value(number: $0) }
        }

        private mutating func percentage() -> Value? {
            guard var value = atom() else { return nil }
            if take(.percent) != nil {
                value = Value(number: value.number / 100, isPercentage: true)
            }
            return value
        }

        private mutating func atom() -> Value? {
            if take(.open) != nil {
                guard let value = sum(), take(.close) != nil else { return nil }
                return Value(number: value.number)
            }
            guard position < tokens.count, case .number(let number) = tokens[position] else {
                return nil
            }
            position += 1
            return Value(number: number)
        }
    }

    private static func power(_ base: Decimal, _ exponent: Decimal) -> Decimal? {
        let double = pow(
            NSDecimalNumber(decimal: base).doubleValue,
            NSDecimalNumber(decimal: exponent).doubleValue)
        guard double.isFinite, abs(double) < 1e38 else { return nil }
        if let whole = Int(exactly: NSDecimalNumber(decimal: exponent).doubleValue),
            (0...400).contains(whole)
        {
            return pow(base, whole)
        }
        return Decimal(string: "\(double)", locale: Locale(identifier: "en_US_POSIX"))
    }
}
