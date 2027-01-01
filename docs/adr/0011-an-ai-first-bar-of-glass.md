# 11. An AI-first bar of glass

- Status: Proposed
- Date: 2026-12-31
- Extends: ADR 0009 (previews and answers in the panel).

## Decision

### One bar

- The panel opens as a single bar of Liquid Glass and grows only when there is something to show. An empty query lists nothing.
- There is one glass surface. Rows, chips and buttons on it use plain fills, because glass on glass is hard to read.
- The glass is regular. Settings offers clear glass, which shows more of what is behind it but makes text harder to read, even with the layer Solon adds under the text. Solon ignores that choice while Reduce Transparency or Increase Contrast is on.
- If text is selected, a chip under the field says how much and in which app. It never shows the text itself.
- The window takes its new size at once when the glass grows, and after the animation when it shrinks. The view draws its own shadow, because the window's does not follow the animation. Opening and closing are not animated.

### AI first

- ⇥ asks the model whatever was typed, about the selected text if there is any.
- Three words or more are a request for the model, unless something has that name.
- Asking comes before loose matches, which move to "More Results". Close matches and files still come first, so finding an app stays as fast as it was.

### Keyboard first

- The footer shows what each key does now. ⌘1 to ⌘9 run the first nine rows.
- Esc goes back one step: from an answer or a preview to the results, and then it closes the panel.
- An answer the user left without copying it comes back if they reopen the panel within two minutes and have not selected other text.

## Consequences

- `Action` gains `category` and `verb`, with defaults.
