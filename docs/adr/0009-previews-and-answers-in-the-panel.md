# 9. Previews and answers in the panel

- Status: Proposed
- Date: 2026-12-31
- Extends: ADR 0003 (everything is an `Action`) and ADR 0007 (streamed proposals).

## Context

ADR 0003 says that the panel previews and confirms destructive actions, but not what it shows. Saved commands (ADR 0006) make this urgent: one command can hold several steps, and a model may have chosen them. Asking a question also needs something new, because its answer arrives in pieces like a rewrite does but replaces nothing.

## Decision

### Previews

- `Action` gains `preview(for:)`, which returns an `ActionPreview`: a title, one line for each thing that will happen, and the verb for the button. The default uses the action's own title.
- The panel asks for a preview whenever `risk` is `destructive`, and runs the action only after the user confirms. An action cannot skip this.
- ⌘⏎ confirms. ⏎ does nothing, so pressing it twice, or holding it, never confirms by accident. The Human Interface Guidelines also advise against a destructive default button.
- Editing the query or dismissing the panel cancels.

### Answers

- `ActionResult` gains `answer(AsyncThrowingStream<String, any Error>)`. Each element is the full text so far, and the panel owns the stream, as in ADR 0007.
- When the answer is complete, ⏎ copies it and closes the panel.
- If an answer stops early, the panel keeps what arrived and says so. A rewrite that stops early is dropped, because half a rewrite must not replace the user's text.
- `text` shows like a complete answer, and `message` like a status.

### Icons

- `Action` gains `icon`: an SF Symbol, or the icon Finder shows for a file or app. `SolonCore` only names it, and `SolonUI` loads it, so the model stays free of AppKit.

## Alternatives considered

- **Confirm with an alert.** Alerts take focus from the panel and would show steps as one paragraph.
- **Let each action confirm by itself.** One that forgets would delete or send something without asking.
- **Reuse `proposedReplacement` for answers.** The panel would then have to guess whether ⏎ may change the user's text.

## Consequences

- Existing actions need no changes, because `preview(for:)` and `icon` have defaults.
- Code that switches over `ActionResult` must handle the new case.
