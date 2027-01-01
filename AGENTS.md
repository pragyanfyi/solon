# AGENTS.md

Guidance for AI coding agents (and humans) working in this repo. Keep it short; link to `docs/` for detail.

## What this is

Solon: a native macOS command panel. Press ⌥Space anywhere, then Find (apps, files, windows), Ask (AI), Do (act on the current selection or files), Make (create commands by describing them) and Connect (integrations). Free, MIT, no server. See `README.md`.

## Stack and status

- **Decided:** Swift 6, SwiftUI hosted in an AppKit `NSPanel`, XcodeGen, Swift Testing, `swift format`. macOS 26+, Apple Silicon only, not sandboxed (ADR 0002). Everything is an `Action` (ADR 0003). Model tiers: Apple Foundation Models, then agent CLIs, then API keys (ADR 0004).
- **Built:** menu-bar app, ⌥Space panel (Carbon hotkey), search for apps and files, calculations, rewriting the selected text in place, answers from the chosen model with Markdown (ADR 0010), window control, saved commands made by describing them (ADR 0006), confirmation of destructive actions (ADR 0009), the AI-first Liquid Glass bar (ADR 0011), Settings (⌘,) with ChatGPT, Claude Code, Codex (untested with the real CLI) and API keys (ADR 0008).
- **Releases:** a maintainer pushes a `vX.Y.Z` tag; CI will build, sign, notarize and publish (ADR 0005, `docs/operations/releasing.md`, issue #5).
- **Next:** Milestone 0 issues #2 to #4 (`gh issue list --milestone "Milestone 0: demo loop"`).

## Layout

- `apps/macos`: the app target. `project.yml` is the source of truth; `Solon.xcodeproj` is generated and git-ignored.
- `packages/SolonKit`: all logic, as one Swift package with modules `SolonCore` (actions, registry, matching; no AppKit), `SolonContext`, `SolonProviders`, `SolonActions`, `SolonUI`.
- `docs/adr`: decisions. `docs/operations`: runbooks. `docs/internals`: coding rules by area.

## Commands (from repo root)

```sh
make project   # generate the Xcode project (needs `brew install xcodegen`)
make build     # Debug build
make run       # build and launch
make test      # SolonKit tests
make lint      # swift format lint --strict (CI)
make format    # fix formatting
```

Run `make lint`, `make test` and `make build` before declaring work done.

## Rules

- **Commits / PR titles:** Conventional Commits, enforced in CI. Scopes: `app panel core context providers actions ui hotkeys recipes integrations deps release`. Sign off commits (`git commit -s`).
- **Never** commit directly to `main`. Branch, PR, squash-merge. Never create or move `v*` tags unless the maintainer asks.
- **One problem per PR.** Add tests for new behaviour. Logic goes in SolonKit, where it can be tested; keep the app target thin.
- **Never** edit `Solon.xcodeproj`; change `project.yml` and run `make project`.
- **Secrets:** API keys only in the Keychain. Never log keys, selected text or clipboard contents.
- **Safety:** actions that delete, move, send or run something must declare `RiskLevel.destructive` so they are previewed and confirmed.
- **Performance:** nothing slow on the main actor; the panel must appear in under 100 ms.
- Do not add dependencies without a reason in the PR.

## Working agreements

- Ask the maintainer before anything outward-facing or hard to undo: pushing, opening or merging PRs, creating GitHub resources, changing repo settings.
- Report honestly: say what was verified and what was not (UI behaviour needs a manual check).

## Docs hygiene

Keep this file under ~60 lines. Put decisions in ADRs and procedures in `docs/operations`.
