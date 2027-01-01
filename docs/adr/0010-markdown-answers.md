# 10. Markdown answers

- Status: Proposed
- Date: 2026-12-31
- Extends: ADR 0009 (previews and answers in the panel).

## Decision

- Answers are parsed with [swift-markdown](https://github.com/swiftlang/swift-markdown) and drawn with SwiftUI views. Foundation only styles text inside a line, and ADR 0002 rules out web views.
- Models choose what is in an answer, so links open only web pages and email, images become links instead of loading, and HTML is shown as text.
- Text that replaces a selection is shown exactly as it will be put in place.

## Consequences

- Solon has its first third-party package. It comes from the Swift project, and brings swift-cmark.
- Text can be selected within one paragraph at a time, because SwiftUI cannot select across views. ⏎ copies the whole answer.
