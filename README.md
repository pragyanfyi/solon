# Solon

> A universal command interface for your Mac. Press a hotkey anywhere, say what you want, and Solon finds it, answers it, or does it.

Solon is a free, open-source, native macOS app. It is one panel that already knows what you are looking at (selected text, the frontmost app, your Finder selection, the current browser tab) and lets you act on it without switching apps.

![Select a sentence, press ⌥Space, type “make this polite”, and Solon replaces it.](docs/assets/rewrite.gif)

**Status:** early development. There is nothing to install yet. Watch the repo or follow the [roadmap](https://github.com/pragyanfyi/solon/milestones) if you are interested.

## What it does

| Mode | Examples |
| --- | --- |
| **Find**: apps, files, windows, commands | `xcode` · `the invoice PDF from last week` |
| **Ask**: questions, streamed answers | `what is the difference between actors and tasks?` |
| **Do**: act on what is in front of you, result in place | select a Slack draft → `tighter, less defensive` → replaced in place |
| **Make**: create commands by describing them | `⌥1 opens Xcode` · `make a standup command that opens Linear and my calendar` |
| **Connect**: GitHub, Linear, Slack and more, as native lists | `my open PRs` · `file a bug in Linear: login button misaligned` |

Commands you make are saved as recipes: plain lists of steps you can read and edit. AI writes them once; after that they run without AI, unless a step needs it (such as "summarize this"), and those are labelled.

## Principles

- **Native and light.** Swift, SwiftUI and AppKit. No Electron, no web views, no bundled runtimes.
- **Fast first.** The panel should appear in under 100 ms. AI never blocks typing.
- **Local first.** Find, Do and saved commands work offline. AI is optional.
- **Private by default.** No telemetry. Keys live in the macOS Keychain.
- **Preview before anything destructive.** Risky actions show what they will do and wait for ⌘⏎.

## AI, without a bill

Solon never pays for your AI and never sees it. It uses what you already have:

1. **Apple Intelligence** on-device models, free and private, for short tasks.
2. **ChatGPT**, by signing in, or **Claude Code or Codex**, if installed, with your existing sign-in.
3. **Your own API key** (Claude, OpenAI), stored in the Keychain.

You choose which one answers in Settings → AI, and Solon never switches by itself. Codex support is new and has not been tested with the real Codex yet.

## Requirements

macOS 26 or later on Apple Silicon. Apple Intelligence is optional but recommended.

## Contributing

Contributions are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md) first.

## Security

Please do not open public issues for vulnerabilities. See [SECURITY.md](.github/SECURITY.md).

## License

[MIT](LICENSE)
