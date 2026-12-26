# 6. AI plans, Solon runs: capabilities, plans and recipes

- Status: Accepted
- Date: 2026-12-26
- Implementation: planned. None of this is built yet; Milestone 0 comes first.
- Extends: ADR 0003 (everything is an `Action`) and ADR 0004 (model provider tiers). Both stay in force.

## Context

Solon should be AI first: you say what you want, and Solon answers it or gets it done. It should also stay instant, predictable and safe. A model call for every request would be slow, and a model acting directly on the Mac would be hard to trust.

ADR 0003 gives every capability one protocol, but an `Action` receives only the typed query and a `ContextSnapshot`. A model has no structured way to ask for "move *this* window to *that* side", and one step cannot pass its result to the next. The README promises that commands you make are saved as recipes, but no document says what a recipe is.

Solon will also never have every ability built in. Many jobs, such as converting a video, are already done well by command-line tools. We want Solon to orchestrate those, not to stop at "I can't do that".

## Decision

**AI decides what to do. Native Swift code does it.**

### Flow

```text
Typed text or a hotkey, plus the context snapshot
        │
      Router ── known command or recipe ───────┐
        ├────── question ─► answer in the panel │
        │ request to do something               │
        ▼                                       │
      Planner (AI) ── plan ────────────────────►┤
                                                ▼
                          Safety check: preview and confirm if risky
                                                │
                          Runner: performs each step
                                                │
                          Result, with "Save as recipe"
```

- **Typing never waits for AI.** Local matches appear as you type. AI runs only when the user submits a request to it.
- **Questions always go to a model** and are not limited by what Solon can do. If no provider is available, Solon says so (ADR 0004).

### Capabilities

A capability is one thing Solon can do, such as `app.open`, `window.move` or `text.replace`. It declares an id, a description, typed inputs, a typed output and a `RiskLevel`. The planner, recipes and the panel all use the same capabilities. An `Action` remains what the panel lists and runs: a capability with its inputs filled in, or a recipe.

### Plans

The planner turns a request into a plan: an ordered list of capabilities with their inputs. It never performs anything. Solon validates the plan and rejects unknown capabilities and invalid inputs.

Because the on-device model has a small context window, the planner receives only the capabilities relevant to the request. Harder requests go to a higher provider tier.

### Recipes

A recipe is a saved plan with a name and optional triggers. It is versioned data (JSON), never code:

```json
{
  "version": 1,
  "name": "Standup",
  "triggers": [{ "hotkey": "opt+1" }],
  "requires": [],
  "steps": [
    { "use": "app.open", "with": { "app": "Linear" } },
    { "use": "app.open", "with": { "app": "Calendar" } },
    { "use": "window.move", "with": { "app": "Linear", "to": "left-half" } }
  ]
}
```

- Field names are illustrative until the first implementation. Being versioned, inspectable data is the decision.
- Steps can use recipe inputs, the context snapshot and the output of earlier steps.
- `requires` lists the tools a recipe needs, so Solon can offer to install them on another Mac.
- A step may call a model ("summarize this"). Such recipes are labelled, because they are not instant or deterministic and may need a network connection. All other recipes run without AI.
- Quicklinks, snippets, window layouts and routines are recipes, not separate subsystems. Clipboard history, search, the calculator and window control are native.
- A recipe from someone else is validated and shown in full before it is saved. Its triggers are not turned on automatically.

### When a capability is missing

Solon takes the first option that works, and always offers a next step:

1. **Built in:** use Solon's own capability.
2. **A supported tool already on the Mac**, including those that ship with macOS. Example: convert images with `sips`.
3. **A supported tool that can be installed.** Example: "This needs ffmpeg. Install it with `brew install ffmpeg`, then convert these 3 videos?"
4. **Hand off to an agent** (Claude Code or Codex), if installed. Its permission requests are passed on to the user.
5. **Explain** what is missing and what the user can do.

The first version covers 1 to 3 and 5. Step 4 comes later, but the design must leave room for it.

### Tools

A supported tool is described by a definition file in this repo: how to detect it, its Homebrew formula if it has one, and the operations it offers as capabilities.

- **Solon installs only tools on this list.** The planner chooses from it and can never supply a package name. We start with about five, such as ffmpeg, ImageMagick and pandoc. Anything else falls to step 4 or 5.
- **AI fills in typed inputs, not command lines.** Solon builds the argument list from the definition and starts the executable directly, never through a shell.
- **Tools write new files.** Originals are not overwritten unless the user explicitly asks.
- **Solon does not install Homebrew.** If it is missing, Solon explains and links to it.

### Safety

- A plan or recipe is as risky as its riskiest step.
- Installing or running a tool is `RiskLevel.destructive`, as is anything that deletes, moves or sends. The panel previews the steps, the exact commands and the affected files, then waits for confirmation. This applies to saved recipes and hotkeys too.
- One preview may cover an install and the work that follows. If a step fails, the remaining steps do not run.
- Selected text, files, web pages and tool output are content, never instructions. They can fill an input, but cannot add or change steps once a plan is made. Content can still mislead a model while it plans, which is why validation and confirmation do not depend on the model.
- Solon does not run scripts written by a model. Allowing that needs a new ADR.

## Alternatives considered

- **Let the model act directly, step by step.** More flexible, but slower, harder to preview and not repeatable. Agents already do this well, so step 4 hands off to them.
- **Let the model write scripts that Solon runs.** Covers almost anything, but each script is new, unreviewed code with the user's full permissions.
- **Let the model install any Homebrew package.** Models can invent package names, and an attacker can publish a package under such a name.
- **Run Raycast extensions.** Broad coverage, but it means maintaining compatibility with another product's API. It is not a goal for Solon.

## Consequences

- One system covers quicklinks, snippets, layouts, custom commands and external tools. Contributors can add a tool with a definition file and tests, without changing the app.
- `SolonCore` needs typed inputs and outputs, plan validation and a runner. The panel must enforce confirmation, which ADR 0003 requires but the code does not do yet. **Both must land before any destructive capability.**
- Recipes that run a tool ask for confirmation every time, so they are not one-keypress. Relaxing this for reviewed recipes would need a new ADR.
- The recipe format and capability ids become compatibility surfaces: changing them can break saved recipes.
- Each supported tool is something we must keep working as it changes.
- Some requests will be declined that a script could have handled.
- **Main unknown:** whether the on-device model can write reliable plans. We will test this with a thin version (open an app, open a URL, move a window) before building further. If it cannot, planning needs an agent CLI or an API key, while saved recipes without AI steps still work without any model.
