import Foundation
import Testing

@testable import SolonCore

struct PlanValueTests {
    @Test(arguments: [
        "https://example.com/a?q=1", "linear://issue/1", "mailto:a@example.com",
        "https://de.wikipedia.org/wiki/Zürich", "tel:112", "http://localhost:3000",
        "com.example.app://open",
    ])
    func readsAddresses(_ text: String) {
        #expect(ValueType.url.value(from: text)?.url != nil)
    }

    @Test(arguments: [
        "", "example.com", "https://", "https://a b.com", "file:///etc/passwd",
        "FILE:///etc/passwd",
        "localhost:3000", "example.com:8080/x",
    ])
    func refusesTextThatIsNotAFullWebAddress(_ text: String) {
        #expect(ValueType.url.value(from: text) == nil)
    }

    @Test func filesNeedAFullPath() {
        #expect(ValueType.file.value(from: "/tmp/a b.txt")?.text == "/tmp/a b.txt")
        #expect(
            ValueType.file.value(from: "~/a.txt")?.text
                == ("~/a.txt" as NSString).expandingTildeInPath)
        #expect(ValueType.file.value(from: "/tmp/x/../b.txt")?.text == "/tmp/b.txt")
        #expect(ValueType.file.value(from: "/tmp/a ")?.text == "/tmp/a ")
        #expect(ValueType.file.value(from: "a.txt") == nil)
        #expect(ValueType.file.value(from: "/tmp/a\0b") == nil)
    }

    @Test func appsAndChoicesAreChecked() {
        #expect(ValueType.app.value(from: " Linear ") == .app("Linear"))
        #expect(ValueType.app.value(from: "  ") == nil)
        #expect(ValueType.app.value(from: "a\nb") == nil)
        #expect(ValueType.choice(["a"]).value(from: "a") == .choice("a"))
        #expect(ValueType.choice(["a"]).value(from: "b") == nil)
    }

    @Test func anythingBecomesTextButTextBecomesNothingElse() {
        let types: [ValueType] = [.url, .file, .app, .choice(["a"])]
        for type in types {
            #expect(ValueType.text.accepts(type))
            #expect(!type.accepts(.text))
            #expect(type.accepts(type))
        }
        #expect(!ValueType.url.accepts(.file))
    }

    @Test func aChoiceAcceptsOnlyChoicesItOffers() {
        #expect(ValueType.choice(["a", "b"]).accepts(.choice(["b"])))
        #expect(!ValueType.choice(["a", "b"]).accepts(.choice(["b", "c"])))
    }
}
