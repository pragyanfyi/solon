# Development

## Requirements

- A Mac with Apple Silicon running macOS 26 or later
- Xcode 27.2 (CI uses the same version; see `.github/workflows/ci.yml`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- Apple Intelligence turned on, to try on-device AI features (optional)

## First run

```sh
git clone https://github.com/pragyanfyi/solon.git
cd solon
make run
```

Solon lives in the menu bar (no Dock icon). Press **⌥Space** to open the panel, type to search, ⏎ or ⌘1 to ⌘9 to run a result, ⇥ to ask AI, Esc to go back or close. To rewrite text with Apple Intelligence, select it in any app, open the panel and type an instruction such as "make this more concise".

To open the project in Xcode instead: `make project && open apps/macos/Solon.xcodeproj`.

## Signing local builds

By default, local builds are signed ad hoc ("Sign to Run Locally"). That works, but macOS ties permissions such as Accessibility to the code signature, so an ad hoc build may ask for them again after a rebuild.

To keep permissions across rebuilds, sign with your own Apple Development certificate. Create `apps/macos/Config/Local.xcconfig` (git-ignored):

```
DEVELOPMENT_TEAM = YOURTEAMID
CODE_SIGN_IDENTITY = Apple Development
```

Find your team ID in Xcode under Settings → Accounts, or in your certificate's subject (`OU=`).

## Project layout

| Path | What lives there |
| --- | --- |
| `apps/macos/project.yml` | The app target, as XcodeGen config. Edit this, never the `.xcodeproj`. |
| `apps/macos/Solon` | App entry point, hotkey, panel window. Keep it thin. |
| `packages/SolonKit` | All logic, in testable modules. |

| Module | Responsibility |
| --- | --- |
| `SolonCore` | `Action`, `ActionRegistry`, `FuzzyMatcher`, `ContextSnapshot`. Foundation only. |
| `SolonContext` | Context providers: frontmost app and selected text; next Finder, browser. `SelectionEditor` replaces the selection. |
| `SolonProviders` | `ModelProvider` and its connections: Apple Intelligence, ChatGPT, Claude Code, Codex and API keys. `AIPreferences` holds which one the user chose. |
| `SolonActions` | Built-in actions: opening apps and files, moving windows, changing the selected text, asking. Also the capabilities that saved commands are made of, and the planner that turns a description into steps. |
| `SolonUI` | `PanelModel`, `PanelView`, the Settings window and `CommandLibrary`, which keeps saved commands. |

## Checks

```sh
make lint    # swift format lint --strict
make test    # Swift Testing, SolonKit only
make build   # the app
```

CI runs the same commands, with `make lint` on Linux. `make format` fixes formatting.

## Troubleshooting

- **⌥Space does nothing:** another app may own the shortcut (Solon logs "could not register ⌥Space" to Console). Quit the other app, or use the menu bar icon.
- **"Solon.xcodeproj" is missing:** run `make project`.
