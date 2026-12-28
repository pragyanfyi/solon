# 7. Actions can propose streamed text

- Status: Accepted
- Date: 2026-12-28
- Extends: ADR 0003 (everything is an `Action`), which requires an ADR for changes to this interface.

## Context

An AI rewrite takes seconds, arrives piece by piece and may be wrong. The user must see it as it is written and accept it before their text changes. `ActionResult.replaceSelection` replaces the text immediately, so it cannot express this.

## Decision

Add `ActionResult.proposedReplacement(AsyncThrowingStream<String, any Error>)`.

- Each element is the full text so far, as in `ModelProvider` (ADR 0004).
- The panel owns the stream. It shows the text, and stops the stream if the user edits the query, dismisses the panel or opens it again.
- Nothing is replaced until the stream has finished and the user presses ⏎. The panel then reports an ordinary `replaceSelection`.
- An action that needs no review, such as changing case, still returns `replaceSelection`.

`ActionResult` is no longer `Equatable`, because a stream has no meaningful equality. Code that compared results matches on the case instead.

## Alternatives considered

- **Return the finished text.** Simpler, but the panel would show nothing for seconds.
- **Give actions a callback into the panel.** Every action would then need to handle cancelling and reopening correctly.

## Consequences

- Code that switches over `ActionResult` must handle the new case.
- A stream can be read only once, so a result cannot be shown twice or stored.
- Other streamed output, such as answers to questions, can follow the same pattern.
