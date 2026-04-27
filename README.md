# speckit-claude

A Claude Code plugin that adds the spec-kit workflow agent, stage-tracking hooks, and pipeline intelligence to any project using [spec-kit](https://github.com/github/spec-kit).

## What's included

| Component | Description |
|---|---|
| `agents/speckit-workflow.md` | Lifecycle operator agent for the full speckit pipeline |
| `hooks/speckit-stage-tracker.sh` | Tracks active pipeline stage on `PostToolUse/Skill` |
| `hooks/speckit-prompt-tracker.sh` | Tracks stage on `UserPromptSubmit` (more reliable than PostToolUse) |

## Installation

```bash
/plugin install GratefulJinx77/speckit-claude
```

Requires spec-kit to be initialized in your project first:

```bash
specify integration install claude
```

## What it does

- The **speckit-workflow agent** is the lifecycle lead for `/speckit-claim`, `/speckit-plan`, `/speckit-tasks`, and `/speckit-deploy`. It knows the full 8-step pipeline, the status ladder, branch naming rules, pin blocks, dependency resolution, and migration registry conventions.
- The **stage-tracking hooks** write `~/.claude/MEMORY/STATE/speckit-stage.json` whenever a pipeline skill fires, giving your statusline or other tooling a live view of where you are in the pipeline.

## Pipeline

```
/speckit-claim → /speckit-clarify → /speckit-checklist → /speckit-plan
    → /speckit-tasks → /speckit-analyze → /speckit-implement → /speckit-deploy
```

## License

MIT
