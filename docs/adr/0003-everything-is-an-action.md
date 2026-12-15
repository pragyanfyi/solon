# 3. Everything is an Action

- Status: Accepted
- Date: 2026-12-15

## Context

Solon will grow many kinds of capability: built-in commands (open an app, snap a window), commands users create by describing them (recipes), model calls, agent hand-offs, integration tools (GitHub, Linear, MCP servers) and App Intents. If each kind has its own search, UI and safety rules, the panel fragments and every new kind costs a rewrite.

## Decision

Every capability conforms to one protocol, `Action` in `SolonCore`:

- an `id`, `title`, optional `subtitle` and `keywords` for search,
- a `risk` level (`safe`, `reversible`, `destructive`),
- `perform(_:)`, which receives the query and a `ContextSnapshot` and returns an `ActionResult` (dismiss, message, text, or replace the selection).

All actions live in one `ActionRegistry` and are found by one matcher. The panel decides what to do with the result. **Destructive actions are always previewed and confirmed;** this is enforced by the panel, not left to each action.

`SolonCore` depends only on Foundation, so the model, registry and matching are fast to unit test.

## Consequences

- Recipes, integrations and model tools are new `Action` sources, not new subsystems.
- The `Action` protocol is a compatibility surface. Changing it touches every source, so changes need an ADR.
- Actions that need richer output (lists, forms) will need new `ActionResult` cases and views; that is expected and planned for Connect mode.
