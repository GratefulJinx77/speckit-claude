---
name: "speckit-deploy"
description: "Final pipeline step — runs after merge to monitor deployment, surface Copilot review findings, and offer to fix them. Uses gh run watch (event-driven) instead of polling."
argument-hint: "PR number (e.g. 42) when invoked standalone after a manual merge. Omit when called from speckit-implement — branch context is passed automatically."
user-invocable: true
disable-model-invocation: true
---

## User Input

```text
$ARGUMENTS
```

## Purpose

This is the final stage of the spec-kit feature build pipeline. Invoked by `speckit-implement` after code review is complete, or run standalone after a manual merge. It:

1. Commits, pushes, and opens the PR (when invoked from implement)
2. Queues auto-merge and watches CI checks event-driven
3. Waits for the merge to complete
4. Subscribes to the post-merge CI run via `gh run watch` (no polling)
5. Reports the outcome
6. Fetches Copilot review findings
7. Offers to fix findings in a follow-up PR

## Step 0 — Lead handoff (mandatory)

Spawn `speckit-workflow` via the Agent tool as the lifecycle lead, passing:

1. The full `$ARGUMENTS` value (contains branch, spec, feature_dir context when called from implement; contains PR number when called standalone).
2. The directive: "You are the speckit-deploy lead. Run the Outline in `.claude/skills/speckit-deploy/SKILL.md` end-to-end."

After `speckit-workflow` returns, summarize the result for the user and exit. Do NOT execute the Outline yourself.

## Outline

**Mode detection:**

- If `$ARGUMENTS` contains `branch=` — called from `speckit-implement`. Parse context using pipe-delimited format: `branch=BRANCH|num=NUM|feature_dir=FEATURE_DIR|spec_dir=SPEC_DIR`. Execute Steps 1–4 then continue to Step 5.
- If `$ARGUMENTS` is a bare integer (PR number) — standalone invocation after a manual merge. Set `PR_NUMBER=$ARGUMENTS`. Validate PR state: `gh pr view "$PR_NUMBER" --json state --jq '.state'` must return `"MERGED"`. If not MERGED, use `AskUserQuestion` to surface the state and halt. Execute Step 4a (spec stamp), then continue to Step 5.
- If `$ARGUMENTS` is empty — use `AskUserQuestion` to ask: "Provide either branch context (`branch=...`) or a merged PR number." Halt until provided.

Store the owner/repo for all `gh api` calls:

```bash
gh repo view --json nameWithOwner --jq '.nameWithOwner'
```

### Step 1 — Commit and push

All code-review fixes are already applied by `speckit-implement`. Parse `BRANCH`, `NUM`, `FEATURE_DIR`, and `SPEC_DIR` from the pipe-delimited `$ARGUMENTS`. Derive `SPEC_TITLE` from the spec:

```bash
SPEC_TITLE=$(head -1 "${FEATURE_DIR}/spec.md" | sed 's/^#* *//')
```

Stamp the spec as Built and remove the claim file — both go into the feature commit:

```bash
# Stamp Status unconditionally; insert Build Status line if the field is absent
sed -i "s/^\*\*Status\*\*:.*/**Status**: Built/" "${FEATURE_DIR}/spec.md"
if grep -q '^\*\*Build Status\*\*:' "${FEATURE_DIR}/spec.md"; then
  sed -i "s/^\*\*Build Status\*\*:.*/**Build Status**: Built/" "${FEATURE_DIR}/spec.md"
else
  sed -i "/^\*\*Status\*\*:/a **Build Status**: Built" "${FEATURE_DIR}/spec.md"
fi
rm -f "${FEATURE_DIR}/CLAIMED.md"
```

Stage and commit idempotently — skip commit if nothing to stage:

```bash
git add -A
if git diff --cached --quiet; then
  echo "Nothing to commit — working tree already clean."
else
  git commit -m "feat(F${NUM}): ${SPEC_TITLE}"
fi
git push -u origin "$BRANCH"
```

### Step 2 — Open PR

```bash
gh pr create \
  --head "$BRANCH" \
  --base master \
  --title "feat(F${NUM}): ${SPEC_TITLE}" \
  --body "Implements spec F${NUM}. See specs/${SPEC_DIR}/spec.md for requirements and tasks.md for completed task list."
```

Capture the PR number:

```bash
PR_NUMBER=$(gh pr view --head "$BRANCH" --json number --jq '.number')
```

### Step 3 — Queue auto-merge and watch CI

Immediately queue auto-merge so GitHub merges as soon as required checks pass:

```bash
gh pr merge "$PR_NUMBER" --auto --squash --delete-branch
```

Watch CI checks event-driven (blocks until all required checks complete or any fails):

```bash
gh pr checks "$PR_NUMBER" --watch
```

If `gh pr checks --watch` exits non-zero: halt and report "❌ CI checks failed — auto-merge cancelled. Fix the failures and push a new commit to `$BRANCH`." Do NOT proceed.

### Step 4 — Wait for MERGED state

After CI checks pass, GitHub fires the auto-merge. Wait for the merge to complete:

```bash
for i in 1 2 3 4 5 6 7 8 9 10; do
  STATE=$(gh pr view "$PR_NUMBER" --json state --jq '.state')
  [[ "$STATE" == "MERGED" ]] && break
  sleep 6
done
```

If not MERGED after 60 seconds, surface: "⚠️ PR did not merge within the expected window — check GitHub for status." Then halt.

### Step 4a — Stamp spec as Built (standalone mode only)

Skip this step when called from `speckit-implement` (Step 1 already stamped the spec inside the feature PR).

When called standalone (bare PR number), derive the spec dir from the PR branch and stamp it via a tiny follow-up PR:

```bash
BRANCH_NAME=$(gh pr view "$PR_NUMBER" --json headRefName --jq '.headRefName')
PADDED_NUM=$(echo "$BRANCH_NAME" | grep -oE '^[0-9]+')
SPEC_DIR=$(ls specs/ | grep "^${PADDED_NUM}-" | head -1)
FEATURE_DIR="specs/${SPEC_DIR}"

if [ -z "$SPEC_DIR" ]; then
  echo "❌ Cannot derive spec directory for PR #${PR_NUMBER} (branch: ${BRANCH_NAME}, num: ${PADDED_NUM}). Expected specs/${PADDED_NUM}-* — stamp did not occur."
  exit 1
fi

MERGED_DATE=$(gh pr view "$PR_NUMBER" --json mergedAt --jq '.mergedAt[:10]')
if true; then
  STAMP_BRANCH="_speckit-stamp-${PADDED_NUM}-$(date -u +%s)"
  git fetch origin master --quiet
  git checkout -B "$STAMP_BRANCH" origin/master
  SPEC_FILE="${FEATURE_DIR}/spec.md"
  TMP_FILE=$(mktemp)
  sed \
    -e "s/^\*\*Status\*\*:.*/**Status**: Built/" \
    -e "s/^\*\*Build Status\*\*:.*/**Build Status**: Built (PR #${PR_NUMBER}, merged ${MERGED_DATE})/" \
    "$SPEC_FILE" > "$TMP_FILE" && mv "$TMP_FILE" "$SPEC_FILE"
  if ! grep -q '^\*\*Build Status\*\*:' "$SPEC_FILE"; then
    sed -i "/^\*\*Status\*\*:/a **Build Status**: Built (PR #${PR_NUMBER}, merged ${MERGED_DATE})" "$SPEC_FILE"
  fi
  rm -f "${FEATURE_DIR}/CLAIMED.md"
  git add "${FEATURE_DIR}/spec.md" "${FEATURE_DIR}/CLAIMED.md" 2>/dev/null || true
  if ! git diff --cached --quiet; then
    git commit -m "chore(F${PADDED_NUM#0}): stamp spec as Built"
    git push origin "$STAMP_BRANCH"
    STAMP_PR=$(gh pr create --head "$STAMP_BRANCH" --base master       --title "chore(F${PADDED_NUM#0}): stamp spec as Built"       --body "Stamps spec.md Status→Built and removes CLAIMED.md after confirmed merge of PR #${PR_NUMBER}.")
    gh pr merge "$STAMP_PR" --auto --squash --delete-branch
  fi
fi  # end standalone stamp
```

### Step 5 — Subscribe to the post-merge CI run

Find the workflow run triggered by the merge commit:

```bash
merge_sha=$(gh pr view "$PR_NUMBER" --json mergeCommit --jq '.mergeCommit.oid // empty')
```

Filter active runs by that commit:

```bash
gh run list --commit "$merge_sha" --limit 5 --json databaseId,status,conclusion,name \
  --jq '.[] | select(.status != "completed") | .databaseId' | head -1
```

If an active run is found, subscribe — this blocks until complete and streams live output:

```bash
gh run watch <run-id> --exit-status
```

If no active run (already completed), fetch the result:

```bash
gh run list --commit "$merge_sha" --limit 1 --json status,conclusion,name \
  --jq '.[0] | .name + ": " + .conclusion'
```

### Step 6 — Report CI outcome

- **Success:** "✅ CI passed. Proceeding to Copilot review check."
- **Failure:** "❌ CI failed. Check the run at: `gh run view <run-id> --web`." Then halt.
- **Cancelled:** "⚠️ Run was cancelled." Surface the run URL and halt.

### Step 7 — Fetch Copilot review findings

Fetch inline comments from the Copilot bot:

```bash
gh api repos/{owner}/{repo}/pulls/{pr}/comments \
  --jq '[.[] | select(.user.login == "copilot-pull-request-reviewer[bot]")] | 
        map({path: .path, line: (.line // .original_line), body: .body})'
```

Also fetch the review summary:

```bash
gh api repos/{owner}/{repo}/pulls/{pr}/reviews \
  --jq '[.[] | select(.user.login == "copilot-pull-request-reviewer[bot]")] | 
        map({state: .state, body: .body})'
```

### Step 8 — Evaluate and present findings

If 0 findings across both queries:

> "✅ Deploy successful. No Copilot findings. Feature complete."

If findings exist, categorize each as **CRITICAL**, **HIGH**, **MEDIUM**, or **LOW** and present a summary table:

```
| File | Line | Severity | Issue |
|------|------|----------|-------|
| ...  | ...  | HIGH     | ...   |
```

### Step 9 — Offer to fix

After presenting findings, use `AskUserQuestion` to ask:

> "Copilot found {N} issues ({C} critical, {H} high, {M} medium, {L} low). What would you like to do?"

Options:
- **Fix all** — apply every finding
- **Fix critical/high only** — skip medium and low
- **Skip** — leave findings as-is, mark step complete

If fixing:

1. Check out a fresh fix branch: `git checkout -b fix/f{N}-copilot-findings`
2. For each finding, read the affected file and apply the fix
3. Commit: `git commit -m "fix(F{N}): {count} Copilot findings"`
4. Push and open a PR against master
5. Re-run from Step 5 to monitor the fix PR's CI run
6. Repeat Steps 7–8 until clean or user says stop

### Step 10 — Final report

```
Deploy status:  ✅ success / ❌ failed
Copilot findings: {N} total ({C} critical, {H} high, {M} medium, {L} low)
Fixes applied:  {N}
Remaining:      {N}
Pipeline stage: COMPLETE ✅
```

When the final report shows "COMPLETE ✅", the speckit stage tracker clears automatically (the tracker hook fires on speckit-deploy invocation).

## Anti-criteria

- MUST NOT poll CI with sleep loops — use `gh run watch` for CI monitoring (Steps 5–6). The merge-state wait loop in Step 4 is exempt: no event-driven primitive exists for PR merge state.
- MUST NOT use `--admin` bypass or any ruleset bypass when opening fix PRs
- MUST NOT mark findings as resolved without actually fixing the underlying code
- MUST NOT proceed past a failed CI run — surface the failure and halt
- MUST use `copilot-pull-request-reviewer[bot]` as the exact login filter (not `contains("copilot")`)
- MUST commit and push before opening the PR — all code-review fixes are already applied by speckit-implement (Steps 1–2)
- MUST queue `--auto` merge immediately after opening the PR — never wait for manual merge approval (Step 3)
- MUST stamp `**Status**: Built` in spec.md before the feature commit (implement-path Step 1) or via stamp PR (standalone Step 4a) — never leave spec.md as Draft after a confirmed merge
