# 8. Connecting AI accounts

- Status: Proposed
- Date: 2026-12-31
- Extends: ADR 0004 (model provider tiers). All of its rules stay in force.
- Implementation: all connections are built. Codex has only been tested with a stand-in process, not with the real CLI.

## Context

ADR 0004 names three tiers: on-device models, agent CLIs and the user's API keys. It does not say how the user connects each one, where credentials live, or how Solon picks between several that work. Since then OpenAI has published a way for open-source apps to use a person's ChatGPT plan ([overview](https://developers.openai.com/siwc/token-sharing-open-source), read 2026-12-31), which needs neither a CLI nor an API key.

## Decision

### The user chooses

- One connection answers requests. It is Apple Intelligence until the user chooses another in Settings, and Solon remembers the choice.
- Solon never switches because a CLI is installed, a connection fails or a limit is reached. It explains the problem instead. Falling back could send text to a service the user did not expect.
- Connecting an account in Settings is a choice, so it becomes the default. A CLI that is merely found on the Mac does not.

### Connections

| Connection | How it connects | Credentials |
| --- | --- | --- |
| Apple Intelligence | Nothing to do | None |
| ChatGPT | OpenAI's Sign in with ChatGPT for open-source apps, then the Responses API | Tokens in the Keychain |
| Claude Code | Runs the user's own, unmodified `claude` with tools off | Never read or stored |
| OpenAI and Claude API keys | The user pastes a key | Key in the Keychain |
| Codex | Talks to the user's own `codex app-server`, which may not run commands or change files | Never read or stored |

All of them are `ModelProvider`s, without new packages.

### ChatGPT

- Each install registers its own client during the first sign-in, as OpenAI's flow requires. Solon does not use the client ID of Codex or any other app.
- Sign-in uses the system browser, PKCE, `state`, `nonce` and a callback on `127.0.0.1`. Solon verifies the ID token's signature and claims before saving anything.
- OpenAI's guide shows tokens in a file that only the user can read ([sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in), read 2026-12-31). Solon uses the Keychain, as `AGENTS.md` requires.
- One Responses client serves ChatGPT sign-in and OpenAI API keys. It sends only what the preview accepts ([limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations), read 2026-12-31): `store: false`, `stream: true`, the full input each time, and no sampling or token-limit fields.
- Solon keeps one ChatGPT account at a time. Signing out revokes the session but keeps the registration, so signing in again does not register a second client.

### Claude Code

- Solon has no "Sign in with Claude" button, and never reads Claude's credentials. To show whether it is signed in, it runs `claude auth status` and keeps only that answer.
- It appears in Settings only if it is installed, and is used only after the user presses "Use Claude Code".
- The CLI runs without tools, MCP servers, the user's settings or `CLAUDE.md`, in an empty folder. Solon stops if the CLI reports that any tool is available. Prompts go through standard input, because other processes can read a command line.
- **Open question.** Anthropic says developers may not "route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users". It also says this does not prevent "an end user from signing in to the unmodified Claude Code binary with their own Claude subscription" ([legal and compliance](https://code.claude.com/docs/en/legal-and-compliance), read 2026-12-31). It is not clear to us which applies when Solon starts the user's own CLI. **We must ask Anthropic before a public release that includes this connection.**

### Codex

- It works like Claude Code in Settings: shown only if installed, used only after the user presses "Use Codex", and its credentials are never read. Solon asks the [app server](https://learn.chatgpt.com/docs/app-server) (read 2026-12-31) whether an account is signed in and ignores the account's details.
- Each answer starts `codex app-server` in an empty folder and stops it afterwards. The conversation is `ephemeral`, so it does not appear in the user's Codex history.
- Solon turns off the shell, web search, apps, hooks, agents, skills and project instructions, and the user's `notify` program, with [documented settings](https://learn.chatgpt.com/docs/config-file/config-reference) (read 2026-12-31), for that run only. The sandbox is read-only and commands need approval, which Solon never gives.
- MCP servers from the user's own Codex settings are turned off by name. Solon reads only their names. Before it sends the question it asks Codex which MCP tools are left, and does not ask the question if there are any.
- Codex does not list its built-in tools, so for those Solon relies on the settings above. As a last resort it stops Codex as soon as any tool starts or asks for permission.
- Codex may still load the user's global `AGENTS.md`. Solon tells the model to ignore it.
- **Open question.** All of this follows the documentation. It must be checked against the real CLI, with an MCP server configured, before a release says that Codex works.

### API keys

- Solon checks a pasted key by listing the models it can use, and saves it only if the service accepts it. The key goes to that service and nowhere else.
- Claude keys use Anthropic's Messages API with version `2026-10-21` ([versions](https://platform.claude.com/docs/en/api/versioning), read 2026-12-31).
- Solon does not ask Anthropic to fall back to another model when Claude declines, because Solon only uses the model the user chose.
- "Automatic" is one model per service, fixed in the code. The newest model in a service's list can be its most expensive one.

## Alternatives considered

- **Pick the best available connection automatically.** Less to set up, but the user would not know where their text goes.
- **Use the ChatGPT sign-in that Codex stores.** It would mean reading another app's credentials and acting as its client.
- **One provider per OpenAI credential.** The requests are the same, so the code would be duplicated.

## Consequences

- ChatGPT plan usage is a preview. OpenAI can change it, and Solon then has to follow.
- For ChatGPT Plus, usage in Solon counts towards a five-hour limit shared with the user's other apps ([accounts and sessions](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions), read 2026-12-31).
- macOS ties Keychain items to the app's signature, so unsigned local builds may ask for access again after a rebuild.
- When a connection stops working, AI features stop until the user acts.
- The raw values that name connections are saved in preferences and must not change.
