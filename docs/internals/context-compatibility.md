# Selected text: how it works and where

`SelectionEditor` in `SolonContext` reads and replaces the text selected in the app the user came from. It needs Accessibility permission, which Solon asks for the first time an action needs the selection.

## Method

| | First choice | Fallback |
| --- | --- | --- |
| Read | `AXSelectedText` of the focused element, when the panel opens | ⌘C, only when an action asks for the text |
| Replace | Set `AXSelectedText`, in native text fields only | ⌘V |

- Opening the panel never presses a key or touches the clipboard.
- The fallbacks hide the panel, save every item on the clipboard and put it back afterwards. If something else is copied during a paste, the newer content is kept.
- Web content (anything inside an `AXWebArea`) is always replaced with ⌘V, because it can report a successful write without changing anything.
- If a write times out, Solon does not try ⌘V as well, because the text could be inserted twice.
- Text read with ⌘C is copied again just before it is replaced, to check that it is still the same.
- Nothing is replaced if another app is in front, the selection changed, or a password field is active.

## Known limits

- During ⌘C, clipboard managers may record the selected text. Pasted text is marked transient, which managers can honour.
- Some editors copy the whole line on ⌘C when nothing is selected. Solon cannot tell that apart from a real selection.
- If another program writes to the clipboard while Solon waits for ⌘C, Solon can mistake that for the selection. The rewrite is still shown before anything is replaced.
- Solon compares the selected text, not its position. If the selection moves to identical text elsewhere, that is what gets replaced.
- An app that takes longer than 400 ms to read the clipboard after ⌘V would paste the old clipboard.

## Compatibility

To test an app: put something on the clipboard, select a word, press ⌥Space and run "Make Selected Text Uppercase". Check that only that word changed, that ⌘Z undoes it and that the clipboard is unchanged. Record the app version.

| App | Kind | Read | Replace | ⌘Z | Clipboard kept |
| --- | --- | --- | --- | --- | --- |
| TextEdit 1.21 (macOS 27.2.1) | Native | Yes | Yes | Yes | Yes |
| Notes | Native | Not tested | Not tested | Not tested | Not tested |
| Mail | Native, web editor | Not tested | Not tested | Not tested | Not tested |
| Safari 27.2 (macOS 27.2.1) | Browser | Yes | Yes | Yes | Yes |
| Chrome | Browser | Not tested | Not tested | Not tested | Not tested |
| Slack | Electron | Not tested | Not tested | Not tested | Not tested |
| VS Code | Electron | Not tested | Not tested | Not tested | Not tested |
| Discord | Electron | Not tested | Not tested | Not tested | Not tested |
