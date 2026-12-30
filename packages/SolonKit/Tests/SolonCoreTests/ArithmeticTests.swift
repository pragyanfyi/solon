import Foundation
import Testing

@testable import SolonCore

struct ArithmeticTests {
    private let us = Locale(identifier: "en_US")

    @Test(arguments: [
        ("2+2", "4"), ("0.1 + 0.2", "0.3"), ("2 + 3 * 4", "14"), ("(2 + 3) * 4", "20"),
        ("10 - 4 - 3", "3"), ("100 / 8", "12.5"), ("3 x 4", "12"), ("6 ÷ 4 × 2", "3"),
        ("2^10", "1024"), ("2 ** 3 ** 2", "512"), ("-2^2", "-4"), ("2^-1", "0.5"),
        ("9^0.5", "3"), ("--3 + 1", "4"), ("5 * -2", "-10"), ("1,200 * 2", "2400"),
        ("1,00,000 + 1", "100001"), (".5 * 4", "2"), ("12 * 3 =", "36"), ("12*3?", "36"),
        ("2^64", "18446744073709551616"), ("100-20-5", "75"), ("100/5/2", "10"),
        ("10-4-3", "3"), ("555-1234", "-679"),
    ])
    func worksOut(_ text: String, _ expected: String) throws {
        #expect(Arithmetic.evaluate(text, locale: us) == Decimal(string: expected))
    }

    @Test(arguments: [
        ("20% of 150", "30"), ("150 * 20%", "30"), ("80 + 15%", "92"), ("80 - 25%", "60"),
        ("10% + 5%", "0.15"), ("50% of 50% of 80", "20"),
    ])
    func percentagesMeanWhatPeopleMean(_ text: String, _ expected: String) {
        #expect(Arithmetic.evaluate(text, locale: us) == Decimal(string: expected))
    }

    @Test(arguments: [
        "", "42", "-5", "20%", "2 +", "* 2", "(2 + 3", "2 + 3)", "2 (3)", "1 / 0", "5 % 0 1",
        "2026-12-31", "31/12/2026", "12/31/26", "2^200", "10^30 * 10^30", "1.2.3 + 1", "1,2 + 1",
        "xcode", "x", "3 of 4", "2 + two",
        "make 2 + 2", "10^1000", "0^-1", "(-8)^0.5", "()", "9^9^9",
    ])
    func everythingElseIsNotACalculation(_ text: String) {
        #expect(Arithmetic.evaluate(text, locale: us) == nil)
    }

    @Test func survivesVeryLongAndDeepInput() {
        #expect(Arithmetic.evaluate(String(repeating: "(", count: 10_000), locale: us) == nil)
        let nested = { (depth: Int) in
            String(repeating: "(", count: depth) + "1+1" + String(repeating: ")", count: depth)
        }
        #expect(Arithmetic.evaluate(nested(10), locale: us) == 2)
        #expect(Arithmetic.evaluate(nested(90), locale: us) == nil)
        #expect(Arithmetic.evaluate(String(repeating: "-", count: 190) + "1+1", locale: us) == nil)
        #expect(Arithmetic.evaluate("1" + String(repeating: "^1", count: 99), locale: us) == nil)
    }

    @Test func followsTheUsersWayOfWritingNumbers() {
        let german = Locale(identifier: "de_DE")
        #expect(Arithmetic.evaluate("1,5 * 2", locale: german) == 3)
        #expect(Arithmetic.format(1234.5, locale: german) == "1.234,5")
        #expect(Arithmetic.evaluate("1.234,5 * 2", locale: german) == 2469)
        #expect(Arithmetic.evaluate("1.200 * 2", locale: german) == 2400)
        #expect(Arithmetic.evaluate("1.5 * 2", locale: german) == 3)
        let french = Locale(identifier: "fr_FR")
        let shown = Arithmetic.format(1234.5, locale: french)
        #expect(Arithmetic.evaluate("\(shown) * 2", locale: french) == 2469)
        #expect(Arithmetic.format(100000, locale: Locale(identifier: "en_IN")) == "1,00,000")
    }

    @Test func showsWholeNumbersInFullAndOthersShortened() throws {
        let third = try #require(Arithmetic.evaluate("1/3", locale: us))
        #expect(Arithmetic.format(third, locale: us) == "0.333333333333")
        #expect(Arithmetic.format(third * 3, locale: us) == "1")
        let large = try #require(Arithmetic.evaluate("10000000000000 / 3", locale: us))
        #expect(Arithmetic.format(large, locale: us) == "3,333,333,333,333.33")
        let big = try #require(Decimal(string: "18446744073709551616"))
        #expect(Arithmetic.format(big, locale: us) == "18,446,744,073,709,551,616")
        #expect(Arithmetic.format(big, locale: us, grouped: false) == "18446744073709551616")
    }
}
