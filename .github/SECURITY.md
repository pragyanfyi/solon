# Security Policy

## Reporting a vulnerability

**Please do not open a public issue.**

Use GitHub's private reporting: go to the [Security tab](https://github.com/pragyanfyi/solon/security/advisories/new) and choose **Report a vulnerability**. If that is unavailable, email **pragyan.fyi+solon@gmail.com** with the subject `SECURITY: Solon`.

Please include what you found, steps to reproduce, the impact, and any suggested fix.

### What to expect

| Step | Target |
| --- | --- |
| Acknowledgement | within 3 days |
| Initial assessment | within 7 days |
| Fix or mitigation plan | depends on severity, communicated in the advisory |

We will credit you in the advisory unless you prefer to stay anonymous. Please give us reasonable time to fix an issue before disclosing it publicly.

## Supported versions

Solon is in early development. Only the latest release and `main` receive security fixes.

## Scope

In scope: the Solon macOS app, its update mechanism, and code in this repository. Out of scope: vulnerabilities in macOS itself, third-party AI providers or integrations, and issues needing physical access to an unlocked Mac.

## Why this matters for Solon

Solon asks for macOS Accessibility permission so it can read selected text and move windows, and it can run actions on your behalf. That makes it a sensitive app. We treat these as high severity:

- any way for content (a web page, a document, a message) to make Solon run an action without the user confirming it,
- any path that exposes API keys or tokens,
- any way to tamper with updates.

## How data is handled (planned design)

Nothing below is built yet. These are the intended rules; this section will be updated with verified facts as each part lands.

- **API keys and tokens** will be stored only in the macOS Keychain, never in files, preferences or logs.
- **No telemetry.** Solon will not send usage data anywhere. Crash diagnostics stay on your Mac unless you choose to share them.
- **AI requests** go directly from your Mac to the provider you chose. There is no Solon server.
- **Destructive actions** (deleting, moving, sending, running commands) always show a preview and wait for confirmation.
