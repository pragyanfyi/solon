import Foundation
import SolonCore
import Synchronization
import Testing

@testable import SolonActions

private final class Copied: Sendable {
    let text = Mutex<String?>(nil)
}

struct CalculateActionTests {
    @Test func showsTheResultAndCopiesItWithoutSeparators() async throws {
        let copied = Copied()
        let action = try #require(
            CalculateAction("1,250.5 * 4", locale: Locale(identifier: "en_US")) { text in
                copied.text.withLock { $0 = text }
            })
        #expect(action.title == "= 5,002")
        guard case .dismiss = try await action.perform(.init(query: "", context: .empty)) else {
            Issue.record("Expected the panel to close")
            return
        }
        #expect(copied.text.withLock { $0 } == "5002")
    }

    @Test func otherTextIsNotACalculation() {
        #expect(CalculateAction("open notes") { _ in } == nil)
    }
}
