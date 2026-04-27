---
name: "speckit-implement"
description: "Execute the implementation plan by processing and executing all tasks defined in tasks.md"
argument-hint: "Optional implementation guidance or task filter"
compatibility: "Requires spec-kit project structure with .specify/ directory"
metadata:
  author: "github-spec-kit"
  source: "templates/commands/implement.md"
user-invocable: true
disable-model-invocation: true
---


## User Input

```text
$ARGUMENTS
```

You **MUST** consider the user input before proceeding (if not empty).

## Pre-Execution Checks

**Check for extension hooks (before implementation)**:
- Check if `.specify/extensions.yml` exists in the project root.
- If it exists, read it and look for entries under the `hooks.before_implement` key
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

The implementation lead is the `fullstack-dev` agent. After the Pre-Execution Checks above complete, the session running this skill **MUST** spawn `fullstack-dev` via the Agent tool as its very next action, then wait for that sub-agent to return. The wrapper session does **not** execute Steps 1–12 itself.

Spawn parameters:

- `subagent_type`: `"fullstack-dev"`
- `description`: `"Implement spec — lead"`
- `prompt`: must include
  1. The full `$ARGUMENTS` value from the wrapper session (so fullstack-dev sees the same user input).
  2. The directive: "You are the implementation lead. Run Steps 1–12 of `/speckit-implement` (`.claude/skills/speckit-implement/SKILL.md`) end-to-end — freshness check, claim verification, checklists, task execution, code review and fix, deploy handoff, and after_implement extension hooks. After code review is clean, follow Step 11 to hand off to speckit-deploy, then run Step 12 after deploy returns."
  3. The teammate roster: "When you encounter a contiguous run of 3+ `[P]` tasks, spawn an agent team using the named specialists `typescript-api`, `react-frontend`, `sql-postgres`, and `testing`. Route each `[P]` task to the specialist matching its primary file path. Tasks whose paths don't match a specialist (docs, scripts, infra) stay in your queue."

After `fullstack-dev` returns, the wrapper session summarizes the result for the user and exits. The wrapper does **not** repeat any of the Outline steps.

The Outline below is the protocol the **lead session** (`fullstack-dev`) follows — not the wrapper.

## Outline

**Freshness check (before step 1)**:

- Run `git fetch origin master --quiet 2>/dev/null || true` to refresh remote refs. Offline runs proceed silently.
- Run `git merge-base --is-ancestor origin/master HEAD`. If the exit code is non-zero, the current branch is **behind** `origin/master` — a teammate has merged changes that aren't in the working tree yet. Implementing on a stale branch can redo or conflict with their work.
- On stale branch detected, use `AskUserQuestion` to ask:
  > "⚠️ Branch is behind origin/master by <N> commits. Implementing now risks redoing or conflicting with merged work. Reply 'proceed' to continue anyway, or 'abort' to exit so you can run `git pull`."
- Do **not** auto-pull — the user may have local uncommitted changes that would conflict.
- On `"proceed"` → continue to step 1. On `"abort"` or any refusal → exit without running further steps.

This check is consent-based, not enforced. A parallel session that skips reading this skill gets no protection. Its purpose is to raise the visibility of the stale-branch footgun where Dev B reads tasks.md locally, sees unchecked items, and re-implements work Dev A already shipped on master.

1. Run `.specify/scripts/bash/check-prerequisites.sh --json --require-tasks --include-tasks` from repo root and parse FEATURE_DIR and AVAILABLE_DOCS list. All paths must be absolute. For single quotes in args like "I'm Groot", use escape syntax: e.g 'I'\''m Groot' (or double-quote if possible: "I'm Groot").

   **Verify the spec is claimed** (after FEATURE_DIR is resolved from prerequisites output): Confirm that `CLAIMED.md` exists in FEATURE_DIR. If it does not exist, use `AskUserQuestion` to surface:

   > "⚠️ No CLAIMED.md found in {FEATURE_DIR}. Type `/speckit-claim {N}` to claim this spec, create your branch, and register the claim on the build-order page."

   Then halt. Do NOT write CLAIMED.md here — claim management is owned exclusively by `/speckit-claim`.

2. **Check checklists status** (if FEATURE_DIR/checklists/ exists):
   - Scan all checklist files in the checklists/ directory
   - For each checklist, count:
     - Total items: All lines matching `- [ ]` or `- [X]` or `- [x]`
     - Completed items: Lines matching `- [X]` or `- [x]`
     - Incomplete items: Lines matching `- [ ]`
   - Create a status table:

     ```text
     | Checklist | Total | Completed | Incomplete | Status |
     |-----------|-------|-----------|------------|--------|
     | ux.md     | 12    | 12        | 0          | ✓ PASS |
     | test.md   | 8     | 5         | 3          | ✗ FAIL |
     | security.md | 6   | 6         | 0          | ✓ PASS |
     ```

   - Calculate overall status:
     - **PASS**: All checklists have 0 incomplete items
     - **FAIL**: One or more checklists have incomplete items

   - **If any checklist is incomplete**:
     - Display the table with incomplete item counts
     - Use `AskUserQuestion` to ask: "Some checklists are incomplete. Do you want to proceed with implementation anyway? (yes/no)"
     - If user says "no" or "wait" or "stop", halt execution
     - If user says "yes" or "proceed" or "continue", proceed to step 3

   - **If all checklists are complete**:
     - Display the table showing all checklists passed
     - Automatically proceed to step 3

3. Load and analyze the implementation context:
   - **REQUIRED**: Read tasks.md for the complete task list and execution plan
   - **REQUIRED**: Read plan.md for tech stack, architecture, and file structure
   - **IF EXISTS**: Read data-model.md for entities and relationships
   - **IF EXISTS**: Read contracts/ for API specifications and test requirements
   - **IF EXISTS**: Read research.md for technical decisions and constraints
   - **IF EXISTS**: Read quickstart.md for integration scenarios

4. **Project Setup Verification**:
   - **REQUIRED**: Create/verify ignore files based on actual project setup:

   **Detection & Creation Logic**:
   - Check if the following command succeeds to determine if the repository is a git repo (create/verify .gitignore if so):

     ```sh
     git rev-parse --git-dir 2>/dev/null
     ```

   - Check if Dockerfile* exists or Docker in plan.md → create/verify .dockerignore
   - Check if .eslintrc* exists → create/verify .eslintignore
   - Check if eslint.config.* exists → ensure the config's `ignores` entries cover required patterns
   - Check if .prettierrc* exists → create/verify .prettierignore
   - Check if .npmrc or package.json exists → create/verify .npmignore (if publishing)
   - Check if terraform files (*.tf) exist → create/verify .terraformignore
   - Check if .helmignore needed (helm charts present) → create/verify .helmignore

   **If ignore file already exists**: Verify it contains essential patterns, append missing critical patterns only
   **If ignore file missing**: Create with full pattern set for detected technology

   **Common Patterns by Technology** (from plan.md tech stack):
   - **Node.js/JavaScript/TypeScript**: `node_modules/`, `dist/`, `build/`, `*.log`, `.env*`
   - **Python**: `__pycache__/`, `*.pyc`, `.venv/`, `venv/`, `dist/`, `*.egg-info/`
   - **Java**: `target/`, `*.class`, `*.jar`, `.gradle/`, `build/`
   - **C#/.NET**: `bin/`, `obj/`, `*.user`, `*.suo`, `packages/`
   - **Go**: `*.exe`, `*.test`, `vendor/`, `*.out`
   - **Ruby**: `.bundle/`, `log/`, `tmp/`, `*.gem`, `vendor/bundle/`
   - **PHP**: `vendor/`, `*.log`, `*.cache`, `*.env`
   - **Rust**: `target/`, `debug/`, `release/`, `*.rs.bk`, `*.rlib`, `*.prof*`, `.idea/`, `*.log`, `.env*`
   - **Kotlin**: `build/`, `out/`, `.gradle/`, `.idea/`, `*.class`, `*.jar`, `*.iml`, `*.log`, `.env*`
   - **C++**: `build/`, `bin/`, `obj/`, `out/`, `*.o`, `*.so`, `*.a`, `*.exe`, `*.dll`, `.idea/`, `*.log`, `.env*`
   - **C**: `build/`, `bin/`, `obj/`, `out/`, `*.o`, `*.a`, `*.so`, `*.exe`, `*.dll`, `autom4te.cache/`, `config.status`, `config.log`, `.idea/`, `*.log`, `.env*`
   - **Swift**: `.build/`, `DerivedData/`, `*.swiftpm/`, `Packages/`
   - **R**: `.Rproj.user/`, `.Rhistory`, `.RData`, `.Ruserdata`, `*.Rproj`, `packrat/`, `renv/`
   - **Universal**: `.DS_Store`, `Thumbs.db`, `*.tmp`, `*.swp`, `.vscode/`, `.idea/`

   **Tool-Specific Patterns**:
   - **Docker**: `node_modules/`, `.git/`, `Dockerfile*`, `.dockerignore`, `*.log*`, `.env*`, `coverage/`
   - **ESLint**: `node_modules/`, `dist/`, `build/`, `coverage/`, `*.min.js`
   - **Prettier**: `node_modules/`, `dist/`, `build/`, `coverage/`, `package-lock.json`, `yarn.lock`, `pnpm-lock.yaml`
   - **Terraform**: `.terraform/`, `*.tfstate*`, `*.tfvars`, `.terraform.lock.hcl`
   - **Kubernetes/k8s**: `*.secret.yaml`, `secrets/`, `.kube/`, `kubeconfig*`, `*.key`, `*.crt`

5. Parse tasks.md structure and extract:
   - **Task phases**: Setup, Tests, Core, Integration, Polish
   - **Task dependencies**: Sequential vs parallel execution rules
   - **Task details**: ID, description, file paths, parallel markers [P]
   - **Execution flow**: Order and dependency requirements

6. Execute implementation following the task plan:
   - **Phase-by-phase execution**: Complete each phase before moving to the next. Phases transition automatically — do not pause between phases for user confirmation.
   - **Respect dependencies**: Run sequential tasks in order, parallel tasks [P] can run together
   - **Parallel-batch execution — Claude agent teams**: When you enter a phase and find a contiguous run of **3 or more [P]-marked tasks** whose declared dependencies (any `depends on T###` clauses in the task description) are either already `[X]` or outside the batch:

     - If `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` is set → **automatically** launch an agent team for the batch. No user prompt required.
     - If `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` is **not** set → use `AskUserQuestion` to say: "Agent Teams are not enabled (`CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` is unset). This batch of {count} parallel tasks would benefit from agent teams. Reply 'serial' to run them one at a time (degraded), or 'abort' to stop and enable the flag first."
       - On `serial` → fall through to sequential execution for this batch.
       - On `abort` → halt.

     On agent teams enabled, emit the following as your next response — the literal phrase "agent team" / "teammates" IS the invocation primitive per the Agent Teams docs; Claude reading it becomes the team lead and spawns teammates:

       > Create an agent team to implement the following parallel tasks from {FEATURE_DIR}/tasks.md:
       >
       >   - T###: {description} — file `{path}`
       >   - T###: {description} — file `{path}`
       >   - ...
       >
       > Spawn only the named specialists whose domains contain at least one task in this batch — do not spawn a specialist with no work. Route each task to its specialist by primary file path:
       >
       >   - `typescript-api` — `api/src/**`, `packages/types/**`, pg-boss workers
       >   - `react-frontend` — `web/src/**`, `*.tsx`, Vite/Tailwind config
       >   - `sql-postgres` — `migrations/**`, `scripts/lib/migration-backlog-data.ts`
       >   - `testing` — `*.test.ts(x)`, `*.spec.ts(x)`, `web/e2e/**`
       >
       > If a task spans multiple domains, assign it to the specialist owning the primary file and let them coordinate with siblings via the interface-negotiation rule below. If a task's file path matches none of the specialists (docs, scripts, infra), keep it in your own queue as the lead rather than spawning a generic teammate. Use named specialists only — do not spawn anonymous teammates. Cap the team at 5 (the four specialists plus you, the lead, comfortably fits the Agent Teams limit).
       >
       > Each teammate owns one or more of these tasks partitioned by file (no two teammates edit the same file).
       >
       > **Collaborate — don't work in isolation.** The team primitive exists to make teammates share findings and challenge each other, not to run parallel subagents:
       >
       > 1. **Interface negotiation (before code)** — if a teammate's task produces a type, function signature, or API surface another teammate will consume, the producer messages the consumer(s) with the proposed contract BEFORE writing code. Consumer acknowledges or pushes back. No teammate writes code whose contract another teammate hasn't seen.
       > 2. **Peer plan review (when relevant)** — broadcast your plan summary ONLY IF your task touches a cross-cutting concern: shared error envelope, shared types, shared module, a file whose pattern other teammates will imitate, or anything constitutional like the AI/pricing boundary. For independent tasks (e.g., separate test files or separate prompt files with no shared concern), skip peer review and go directly to lead approval. When you do broadcast, peers flag duplicated logic, convention violations, missing Zod validation, missing Pino child scope as they spot them.
       > 3. **Convention enforcement in flight** — if a teammate spots another drifting from constitutional rules, they message directly. Don't wait for the lead.
       > 4. **Scientific-debate mode for ambiguity** — if two teammates take different approaches to the same problem (e.g., where to place a shared helper, which error code to use), they debate in a broadcast thread. The team converges before implementation proceeds. The lead arbitrates only if debate stalls.
       >
       > Require lead plan approval from every teammate. If the teammate went through peer review (step 2), they must show they've addressed peer feedback. Every teammate must cite spec.md and plan.md line references and cover the acceptance criteria the task targets. When a teammate completes or reports idle on a task, they report that status to the lead via message — they do NOT edit tasks.md themselves. Only the lead updates `{FEATURE_DIR}/tasks.md` to mark that T### as `[X]`, serializing writes to prevent races. When all teammates are idle, clean up the team and report back so I can proceed to the next batch.

     On `serial`, fall through to sequential execution for the batch.

     Constraints (per Agent Teams docs):
     - **One team per session**: clean up the current team before starting a new batch. The spawn prompt above instructs the lead to clean up automatically; honor that.
     - **No nested teams**: do not spawn teams from within teams.
     - **File partitioning is the safety primitive**: if two `[P]` tasks share a file, merge them into one teammate's task set rather than giving them to separate teammates.

   - **Follow TDD approach**: Execute test tasks before their corresponding implementation tasks
   - **File-based coordination**: Tasks affecting the same files must run sequentially
   - **Validation checkpoints**: Verify each phase completion before proceeding

7. Implementation execution rules:
   - **Setup first**: Initialize project structure, dependencies, configuration
   - **Tests before code**: If you need to write tests for contracts, entities, and integration scenarios
   - **Core development**: Implement models, services, CLI commands, endpoints
   - **Integration work**: Database connections, middleware, logging, external services
   - **Polish and validation**: Unit tests, performance optimization, documentation

8. Progress tracking and error handling:
   - Report progress after each completed task
   - Halt execution if any non-parallel task fails
   - For parallel tasks [P], continue with successful tasks, report failed ones
   - Provide clear error messages with context for debugging
   - Suggest next steps if implementation cannot proceed
   - **IMPORTANT** For completed tasks, the session running `/speckit-implement` (the lead in agent-team mode or the solo session in serial mode) marks the task off as `[X]` in the tasks file. Agent-team teammates do NOT edit `tasks.md` themselves — they report completion to the lead, which serializes the write.

9. Completion validation:
   - Verify all required tasks are completed
   - Check that implemented features match the original specification
   - Validate that tests pass and coverage meets requirements
   - Confirm the implementation follows the technical plan
   - **Refresh spec-dir pins** (mandatory before opening a PR): run from repo root to ensure all spec artifacts carry current upstream hashes — stale pins cause CI lint failure:
     ```bash
     bash scripts/build-order/backfill-pins.sh --spec "$FEATURE_DIR"
     ```
   - Report final status with summary of completed work

Note: This command assumes a complete task breakdown exists in tasks.md. If tasks are incomplete or missing, suggest running `/speckit.tasks` first to regenerate the task list.

10. **Code review and fix**:

   Before committing, invoke the `code-review:code-review` skill to review all changed files. Work through every finding automatically:
   - Fix all CRITICAL and HIGH findings before proceeding. Do not skip or defer any.
   - Fix MEDIUM findings unless there is a documented reason not to.
   - LOW findings may be deferred but must be noted in the PR body.

   After all fixes are applied, write all modified files to disk via the Write tool. If fixes introduced significant new changes, repeat the code review once.

11. **Hand off to speckit-deploy**:

   Code review is complete and all fixes are written to disk. Spawn `speckit-workflow` via the Agent tool to run the full `speckit-deploy` outline — commit, push, open PR, watch CI, auto-merge, and post-merge monitoring.

   Spawn parameters:

   - `subagent_type`: `"speckit-workflow"`
   - `description`: `"speckit-deploy — commit through deploy"`
   - `prompt`: "You are the speckit-deploy lead. Run the Outline in `.claude/skills/speckit-deploy/SKILL.md` end-to-end. The $ARGUMENTS value for that skill is: branch=${BRANCH}|num=${NUM}|feature_dir=${FEATURE_DIR}|spec_dir=${SPEC_DIR}"

   After `speckit-workflow` returns, relay its final report to the user, then proceed to Step 12 (after_implement extension hooks).

12. **Check for extension hooks**: After completion validation, check if `.specify/extensions.yml` exists in the project root.
    - If it exists, read it and look for entries under the `hooks.after_implement` key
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

## Anti-criteria

- MUST NOT write CLAIMED.md — claim management is owned exclusively by `/speckit-claim` (Step 1)
- MUST NOT invoke `/speckit-claim` automatically — surface the missing-claim error via `AskUserQuestion` and halt (Step 1)
- MUST NOT auto-pull on a stale branch — user must explicitly choose to proceed or abort (Freshness check)
- MUST NOT auto-proceed past incomplete checklists — user must explicitly confirm via `AskUserQuestion` (Step 2)
- MUST NOT pause between phases for user confirmation — phase transitions are automatic (Step 6)
- MUST NOT prompt the user about agent teams when `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` is set — auto-launch (Step 6)
- MUST NOT commit, push, or open a PR from within implement — those belong to speckit-deploy (Step 11)
- MUST hand off to speckit-deploy after code review completes — do NOT surface `/speckit-deploy` as a manual prompt (Step 11)
- MUST spawn `fullstack-dev` as the implementation lead via the Agent tool before running any Outline step (Step 0). The wrapper session does NOT execute Steps 1–12 itself.
- MUST spawn agent-team teammates by named specialist only — `typescript-api`, `react-frontend`, `sql-postgres`, `testing` — never anonymous teammates (Step 6)
