# 4. Model provider tiers, and Solon never pays for AI

- Status: Accepted
- Date: 2026-12-15

## Context

Solon is a free, non-commercial, MIT-licensed project with no server. It cannot pay for users' AI usage, and AI must not be required for basic features.

## Decision

Models are reached through one protocol, `ModelProvider` in `SolonProviders`. A provider reports its `availability` and streams a response; each streamed element is the full text so far, so views just show the latest value.

Providers are tried in tiers, and the user can always pick one explicitly:

1. **Apple Intelligence** (Foundation Models, on-device): free, private, offline. Intent routing and short tasks.
2. **Agent CLIs already installed** (Claude Code, Codex): use the user's existing sign-in and subscription, for heavier work.
3. **The user's own API keys** (Claude, OpenAI): stored only in the Keychain; requests go directly from the Mac to the provider.

## Consequences

- No accounts, billing or backend, now or later.
- Every AI feature must handle "no provider available" with a clear message, and non-AI features must not depend on one.
- The on-device model's small context window means long inputs must route to tier 2 or 3.
