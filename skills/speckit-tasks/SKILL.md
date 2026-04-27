---
name: "speckit-tasks"
description: "Generate an actionable, dependency-ordered tasks.md for the feature based on available design artifacts."
argument-hint: "Optional task generation constraints"
compatibility: "Requires spec-kit project structure with .specify/ directory"
metadata:
  author: "github-spec-kit"
  source: "templates/commands/tasks.md"
user-invocable: true
disable-model-invocation: true
---


## User Input

```text
$ARGUMENTS
```

You **MUST** consider the user input before proceeding (if not empty).

## Pre-Execution Checks

**Check for extension hooks (before tasks generation)**:
- Check if `.specify/extensions.yml` exists in the project root.
- If it exists, read it and look for entries under the `hooks.before_tasks` key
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

The lifecycle lead for spec-kit operations is the `speckit-workflow` agent. After the Pre-Execution Checks above complete, the session running this skill **MUST** spawn `speckit-workflow` via the Agent tool as its very next action, then wait for that sub-agent to return. The wrapper session does **not** execute the Outline below itself.

Spawn parameters:

- `subagent_type`: `"speckit-workflow"`
- `description`: `"speckit-tasks — lead"`
- `prompt`: must include
  1. The full `$ARGUMENTS` value (so `speckit-workflow` sees the same user input).
  2. The directive: "You are the spec-lifecycle lead. Run the full Outline of `/speckit-tasks` (`.claude/skills/speckit-tasks/SKILL.md`) end-to-end — check-prerequisites.sh, design-doc loading, task generation organized by user story, tasks.md authoring against the template, scope review for any deferred/shrunk decisions, pin-block backfill, and the final hand-off."
  3. The hand-off rule: "After tasks.md is generated, surface `/speckit-analyze` for the user to type — do not invoke it yourself. Pipeline order: /speckit-claim → /speckit-clarify → /speckit-plan → /speckit-checklist (optional) → /speckit-tasks → /speckit-analyze → /speckit-implement."

After `speckit-workflow` returns, the wrapper session summarizes the result for the user and exits. The wrapper does **not** repeat any of the Outline steps.

The Outline below is the protocol the **lead session** (`speckit-workflow`) follows — not the wrapper.

## Outline

1. **Setup**: Run `.specify/scripts/bash/check-prerequisites.sh --json` from repo root and parse FEATURE_DIR and AVAILABLE_DOCS list. All paths must be absolute. For single quotes in args like "I'm Groot", use escape syntax: e.g 'I'\''m Groot' (or double-quote if possible: "I'm Groot").
   - If the script fails or JSON parsing fails, use `AskUserQuestion` to surface the error and instruct the user to fix the environment manually. Do not invoke any recovery skill automatically.

2. **Load design documents**: Read from FEATURE_DIR:
   - **Required**: plan.md (tech stack, libraries, structure), spec.md (user stories with priorities)
   - **Optional**: data-model.md (entities), contracts/ (interface contracts), research.md (decisions), quickstart.md (test scenarios)
   - Note: Not all projects have all documents. Generate tasks based on what's available.

3. **Execute task generation workflow**:
   - Load plan.md and extract tech stack, libraries, project structure
   - Load spec.md and extract user stories with their priorities (P1, P2, P3, etc.)
   - If data-model.md exists: Extract entities and map to user stories
   - If contracts/ exists: Map interface contracts to user stories
   - If research.md exists: Extract decisions for setup tasks
   - Generate tasks organized by user story (see Task Generation Rules below)
   - Generate dependency graph showing user story completion order
   - Create parallel execution examples per user story
   - Validate task completeness (each user story has all needed tasks, independently testable)

4. **Generate tasks.md**: Use `.specify/templates/tasks-template.md` as structure, fill with:
   - Correct feature name from plan.md
   - Phase 1: Setup tasks (project initialization)
   - Phase 2: Foundational tasks (blocking prerequisites for all user stories)
   - Phase 3+: One phase per user story (in priority order from spec.md)
   - Each phase includes: story goal, independent test criteria, tests (if requested), implementation tasks
   - Final Phase: Polish & cross-cutting concerns
   - All tasks must follow the strict checklist format (see Task Generation Rules below)
   - Clear file paths for each task
   - Dependencies section showing story completion order
   - Parallel execution examples per story
   - Implementation strategy section (MVP first, incremental delivery)

5. **Report**: Output path to generated tasks.md and summary:
   - Total task count
   - Task count per user story
   - Parallel opportunities identified
   - Independent test criteria for each story
   - Suggested MVP scope (typically just User Story 1)
   - Format validation: Confirm ALL tasks follow the checklist format (checkbox, ID, labels, file paths)

   **Scope review (before handoff)**: After the report, review any tasks where the AI made decisions that could reduce the product — deferred user stories, shrunk MVP scope, downgraded phases, or deprioritized work. For each such decision, use `AskUserQuestion` one at a time with a recommendation biased toward the most ambitious, complete, enterprise-grade interpretation. The AI is not authorized to defer user stories, shrink MVP scope, or downgrade phases without explicit human approval.

6. **Stamp pin block onto tasks.md**: After tasks.md is fully written, record the spec.md and plan.md content hashes that this task list was generated against. This lets `/build-order` flag tasks.md as STALE when either spec.md or plan.md changes after task generation. Run from repo root:

   ```bash
   FEATURE_DIR="$(dirname "$TASKS_PATH")"   # FEATURE_DIR = parent of tasks.md
   bash scripts/build-order/backfill-pins.sh --spec "$FEATURE_DIR"
   ```

   The backfill helper computes blob hashes for spec.md (and plan.md if present), then injects/updates a `<!-- speckit-pin: ... -->` block at the top of tasks.md with both pins. Idempotent. Do not skip — `/build-order` relies on these pins to surface stale-tasks warnings.

7. **Check for extension hooks**: After tasks.md is generated, check if `.specify/extensions.yml` exists in the project root.
   - If it exists, read it and look for entries under the `hooks.after_tasks` key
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

**Persist output**: Ensure tasks.md is written to disk via the Write tool and committed (`git add` + `git commit` + `git push`). No content should exist only in context.

**Handoff**: Once the scope review is complete, use `AskUserQuestion` to say: "Tasks complete. Type `/speckit-analyze` to continue."

Do not invoke `/speckit-analyze` yourself. The user must type the command.

Context for task generation: $ARGUMENTS

The tasks.md should be immediately executable - each task must be specific enough that an LLM can complete it without additional context.

## Task Generation Rules

**CRITICAL**: Tasks MUST be organized by user story to enable independent implementation and testing.

**Tests are OPTIONAL**: Only generate test tasks if explicitly requested in the feature specification or if user requests TDD approach.

### Checklist Format (REQUIRED)

Every task MUST strictly follow this format:

```text
- [ ] [TaskID] [P?] [Story?] Description with file path
```

**Format Components**:

1. **Checkbox**: ALWAYS start with `- [ ]` (markdown checkbox)
2. **Task ID**: Sequential number (T001, T002, T003...) in execution order
3. **[P] marker**: Include ONLY if task is parallelizable (different files, no dependencies on incomplete tasks)
4. **[Story] label**: REQUIRED for user story phase tasks only
   - Format: [US1], [US2], [US3], etc. (maps to user stories from spec.md)
   - Setup phase: NO story label
   - Foundational phase: NO story label  
   - User Story phases: MUST have story label
   - Polish phase: NO story label
5. **Description**: Clear action with exact file path

**Examples**:

- ✅ CORRECT: `- [ ] T001 Create project structure per implementation plan`
- ✅ CORRECT: `- [ ] T005 [P] Implement authentication middleware in src/middleware/auth.py`
- ✅ CORRECT: `- [ ] T012 [P] [US1] Create User model in src/models/user.py`
- ✅ CORRECT: `- [ ] T014 [US1] Implement UserService in src/services/user_service.py`
- ❌ WRONG: `- [ ] Create User model` (missing ID and Story label)
- ❌ WRONG: `T001 [US1] Create model` (missing checkbox)
- ❌ WRONG: `- [ ] [US1] Create User model` (missing Task ID)
- ❌ WRONG: `- [ ] T001 [US1] Create model` (missing file path)

### Task Organization

1. **From User Stories (spec.md)** - PRIMARY ORGANIZATION:
   - Each user story (P1, P2, P3...) gets its own phase
   - Map all related components to their story:
     - Models needed for that story
     - Services needed for that story
     - Interfaces/UI needed for that story
     - If tests requested: Tests specific to that story
   - Mark story dependencies (most stories should be independent)

2. **From Contracts**:
   - Map each interface contract → to the user story it serves
   - If tests requested: Each interface contract → contract test task [P] before implementation in that story's phase

3. **From Data Model**:
   - Map each entity to the user story(ies) that need it
   - If entity serves multiple stories: Put in earliest story or Setup phase
   - Relationships → service layer tasks in appropriate story phase

4. **From Setup/Infrastructure**:
   - Shared infrastructure → Setup phase (Phase 1)
   - Foundational/blocking tasks → Foundational phase (Phase 2)
   - Story-specific setup → within that story's phase

### Phase Structure

- **Phase 1**: Setup (project initialization)
- **Phase 2**: Foundational (blocking prerequisites - MUST complete before user stories)
- **Phase 3+**: User Stories in priority order (P1, P2, P3...)
  - Within each story: Tests (if requested) → Models → Services → Endpoints → Integration
  - Each phase should be a complete, independently testable increment
- **Final Phase**: Polish & Cross-Cutting Concerns

## Anti-criteria

- MUST NOT invoke any recovery skill automatically when prerequisites fail (Step 1)
- MUST NOT defer user stories, shrink MVP scope, or downgrade phases without explicit human approval via `AskUserQuestion` (Step 5)
- MUST NOT invoke `/speckit-analyze` via the Skill tool or any other mechanism — the user must type the command themselves (Handoff)
- MUST NOT batch scope-review items — present each decision to the user one at a time via `AskUserQuestion`
- MUST spawn `speckit-workflow` as the spec-lifecycle lead via the Agent tool before running any Outline step (Step 0). The wrapper session does NOT execute the Outline itself.
