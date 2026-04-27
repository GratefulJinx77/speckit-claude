---
name: "speckit-plan"
description: "Execute the implementation planning workflow using the plan template to generate design artifacts."
argument-hint: "Optional guidance for the planning phase"
compatibility: "Requires spec-kit project structure with .specify/ directory"
metadata:
  author: "github-spec-kit"
  source: "templates/commands/plan.md"
user-invocable: true
disable-model-invocation: true
---


## User Input

```text
$ARGUMENTS
```

You **MUST** consider the user input before proceeding (if not empty).

## Pre-Execution Checks

**Status-ladder guard (before planning)**:

- Read the target spec's frontmatter `**Status**:` line (first 30 lines of `spec.md` for the current feature branch).
- If `Status` matches `/^Built/i` or `/^Complete/i`:
  - Use `AskUserQuestion` to surface: `"Spec declares Status: $STATUS — re-planning will overwrite plan.md and may contradict shipped work. Pass --replan to proceed deliberately."`
  - Halt and wait. Only continue if `$ARGUMENTS` contains the literal token `--replan`; pass `--force` to `setup-plan.sh` in step 1 below so the authored plan.md is deliberately regenerated.
- If `Status` matches `/^Superseded/i`: Use `AskUserQuestion` to surface: `"Spec is Superseded. Re-planning a superseded spec is almost never right — update the superseding spec instead."` Then halt with no override path — this is a categorical stop.
- Otherwise: proceed normally.

This guard exists because `/speckit-plan` regenerates plan.md unconditionally, which silently wipes authored plans when a spec has been re-run by accident or by a background hook. The guard does not use lockfiles — skill-level locks don't enforce anything beyond the session that reads the skill — it's a visibility + consent mechanism.

**Check for extension hooks (before planning)**:
- Check if `.specify/extensions.yml` exists in the project root.
- If it exists, read it and look for entries under the `hooks.before_plan` key
- If the YAML cannot be parsed or is invalid, skip hook checking silently and continue normally
- Filter out hooks where `enabled` is explicitly `false`. Treat hooks without an `enabled` field as enabled by default.
- For each remaining hook, do **not** attempt to interpret or evaluate hook `condition` expressions:
  - If the hook has no `condition` field, or it is null/empty, treat the hook as executable
  - If the hook defines a non-empty `condition`, skip the hook and leave condition evaluation to the HookExecutor implementation
- For each executable hook, output the following based on its `optional` flag:
  - **Optional hook** (`optional: true`):
    ```
    ## Extension Hooks

    **Optional Pre-Hook**: {extension}
    Command: `/{command}`
    Description: {description}

    Prompt: {prompt}
    To execute: `/{command}`
    ```
  - **Mandatory hook** (`optional: false`):
    ```
    ## Extension Hooks

    **Automatic Pre-Hook**: {extension}
    Executing: `/{command}`
    EXECUTE_COMMAND: {command}

    Wait for the result of the hook command before proceeding to the Outline.
    ```
- If no hooks are registered or `.specify/extensions.yml` does not exist, skip silently

## Step 0 — Lead handoff (mandatory)

The lifecycle lead for spec-kit operations is the `speckit-workflow` agent. After the Pre-Execution Checks above complete (status-ladder guard + extension hooks), the session running this skill **MUST** spawn `speckit-workflow` via the Agent tool as its very next action, then wait for that sub-agent to return. The wrapper session does **not** execute the Outline below itself.

Spawn parameters:

- `subagent_type`: `"speckit-workflow"`
- `description`: `"speckit-plan — lead"`
- `prompt`: must include
  1. The full `$ARGUMENTS` value (so `speckit-workflow` sees the same user input — including any `--replan` token).
  2. The directive: "You are the spec-lifecycle lead. Run the full Outline of `/speckit-plan` (`.claude/skills/speckit-plan/SKILL.md`) end-to-end — setup-plan.sh, claim verification, plan.md authoring against the template, Constitution Check, Phase 0 (research.md) + Phase 1 (data-model.md, contracts/, quickstart.md), pin-block backfill, and the final hand-off."
  3. The hand-off rule: "After the plan succeeds, surface `/speckit-tasks` for the user to type — do not invoke it yourself. Pipeline order: /speckit-claim → /speckit-clarify → /speckit-plan → /speckit-checklist (optional) → /speckit-tasks → /speckit-analyze → /speckit-implement."

After `speckit-workflow` returns, the wrapper session summarizes the result for the user and exits. The wrapper does **not** repeat any of the Outline steps.

The Outline below is the protocol the **lead session** (`speckit-workflow`) follows — not the wrapper.

## Outline

1. **Setup**: Run `.specify/scripts/bash/setup-plan.sh --json` from repo root and parse JSON for FEATURE_SPEC, IMPL_PLAN, SPECS_DIR, BRANCH. If the Status-ladder guard above triggered the `--replan` override, invoke as `setup-plan.sh --json --force` so an existing plan.md is deliberately overwritten; otherwise omit `--force` and the script preserves any non-empty plan.md. For single quotes in args like "I'm Groot", use escape syntax: e.g 'I'\''m Groot' (or double-quote if possible: "I'm Groot").

   **Verify the spec is claimed** (after FEATURE_DIR is resolved from setup output): Confirm that `CLAIMED.md` exists in the spec directory. If it does not exist, use `AskUserQuestion` to surface:

   > "⚠️ No CLAIMED.md found in {FEATURE_DIR}. Type `/speckit-claim {N}` to claim this spec, create your branch, and register the claim on the build-order page."

   Then halt. Do NOT write CLAIMED.md here — claim management is owned exclusively by `/speckit-claim`.

2. **Load context**: Read FEATURE_SPEC and `.specify/memory/constitution.md`. Load IMPL_PLAN template (already copied).

3. **Execute plan workflow**: Follow the structure in IMPL_PLAN template to:
   - Fill Technical Context (mark unknowns as "NEEDS CLARIFICATION")
   - Fill Constitution Check section from constitution
   - Evaluate gates (ERROR if violations unjustified)
   - Phase 0: Generate research.md (resolve all NEEDS CLARIFICATION via research where possible)
   - Any NEEDS CLARIFICATION items that cannot be resolved by research must be surfaced to the user via `AskUserQuestion` — one at a time, with a recommendation biased toward the most ambitious, futureproof, enterprise-grade interpretation. The AI is not authorized to silently defer or downgrade any unresolved item.
   - Phase 1: Generate data-model.md, contracts/, quickstart.md
   - Phase 1: Update agent context by running the agent script
   - Re-evaluate Constitution Check post-design

4. **Stop and report**: Command ends after Phase 2 planning. Report branch, IMPL_PLAN path, and generated artifacts.

   **Persist output**: Ensure all generated artifacts (plan.md, research.md, data-model.md, contracts/) are written to disk via the Write tool and committed (`git add` + `git commit` + `git push`). No artifact should exist only in context.

   Then use `AskUserQuestion` to say: "Planning complete. Type `/speckit-tasks` to continue."

   Do not invoke `/speckit-tasks` yourself. The user must type the command.

5. **Stamp pin block onto plan.md**: After plan.md is fully written, record the spec.md content hash that this plan was generated against. This lets `/build-order` flag plan.md as STALE when spec.md changes after planning (without it, the scanner can't tell whether a plan reflects the current spec). Run from repo root:

   ```bash
   FEATURE_DIR="$(dirname "$IMPL_PLAN")"
   bash scripts/build-order/backfill-pins.sh --spec "$FEATURE_DIR"
   ```

   The backfill helper computes `git hash-object` for spec.md (and any newer-tier upstreams it discovers — none here), then injects/updates a `<!-- speckit-pin: ... -->` block at the top of plan.md. Idempotent: running twice with no upstream changes produces zero edits. Do not skip this step — `/build-order` relies on these pins to surface stale-plan warnings.

6. **Check for extension hooks**: After reporting, check if `.specify/extensions.yml` exists in the project root.
   - If it exists, read it and look for entries under the `hooks.after_plan` key
   - If the YAML cannot be parsed or is invalid, skip hook checking silently and continue normally
   - Filter out hooks where `enabled` is explicitly `false`. Treat hooks without an `enabled` field as enabled by default.
   - For each remaining hook, do **not** attempt to interpret or evaluate hook `condition` expressions:
     - If the hook has no `condition` field, or it is null/empty, treat the hook as executable
     - If the hook defines a non-empty `condition`, skip the hook and leave condition evaluation to the HookExecutor implementation
   - For each executable hook, output the following based on its `optional` flag:
     - **Optional hook** (`optional: true`):
       ```
       ## Extension Hooks

       **Optional Hook**: {extension}
       Command: `/{command}`
       Description: {description}

       Prompt: {prompt}
       To execute: `/{command}`
       ```
     - **Mandatory hook** (`optional: false`):
       ```
       ## Extension Hooks

       **Automatic Hook**: {extension}
       Executing: `/{command}`
       EXECUTE_COMMAND: {command}
       ```
   - If no hooks are registered or `.specify/extensions.yml` does not exist, skip silently

## Phases

### Phase 0: Outline & Research

1. **Extract unknowns from Technical Context** above:
   - For each NEEDS CLARIFICATION → research task
   - For each dependency → best practices task
   - For each integration → patterns task

2. **Generate and dispatch research agents**:

   ```text
   For each unknown in Technical Context:
     Task: "Research {unknown} for {feature context}"
   For each technology choice:
     Task: "Find best practices for {tech} in {domain}"
   ```

3. **Consolidate findings** in `research.md` using format:
   - Decision: [what was chosen]
   - Rationale: [why chosen]
   - Alternatives considered: [what else evaluated]

**Output**: research.md with all NEEDS CLARIFICATION resolved

### Phase 1: Design & Contracts

**Prerequisites:** `research.md` complete

1. **Extract entities from feature spec** → `data-model.md`:
   - Entity name, fields, relationships
   - Validation rules from requirements
   - State transitions if applicable

2. **Define interface contracts** (if project has external interfaces) → `/contracts/`:
   - Identify what interfaces the project exposes to users or other systems
   - Document the contract format appropriate for the project type
   - Examples: public APIs for libraries, command schemas for CLI tools, endpoints for web services, grammars for parsers, UI contracts for applications
   - Skip if project is purely internal (build scripts, one-off tools, etc.)

3. **Agent context update**:
   - Run `.specify/scripts/bash/update-agent-context.sh claude`
   - These scripts detect which AI agent is in use
   - Update the appropriate agent-specific context file
   - Add only new technology from current plan
   - Preserve manual additions between markers

**Output**: data-model.md, /contracts/*, quickstart.md, agent-specific file

## Key rules

- Use absolute paths
- ERROR on gate failures or unresolved clarifications

## Anti-criteria

- MUST NOT surface status-guard aborts as plain text — use `AskUserQuestion` for all abort/halt messages (Pre-Execution Checks)
- MUST NOT write CLAIMED.md — claim management is owned exclusively by `/speckit-claim` (Step 1)
- MUST NOT invoke `/speckit-claim` automatically — surface the missing-claim error via `AskUserQuestion` and halt (Step 1)
- MUST NOT silently defer or downgrade any NEEDS CLARIFICATION item — unresolvable items must go through `AskUserQuestion` with an ambitious/enterprise recommendation (Step 3)
- MUST NOT invoke `/speckit-tasks` via the Skill tool or any other mechanism — the user must type the command themselves (Step 4)
- MUST NOT proceed past a Superseded status guard under any circumstances — no override path exists
- MUST spawn `speckit-workflow` as the spec-lifecycle lead via the Agent tool before running any Outline step (Step 0). The wrapper session does NOT execute the Outline itself.
