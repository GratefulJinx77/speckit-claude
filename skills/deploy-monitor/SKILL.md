---
name: "deploy-monitor"
description: "Monitor CI/CD deployment, check Copilot review notes, evaluate findings, and offer to fix. Run after merging a PR."
argument-hint: "PR number to monitor (e.g., 14)"
user-invocable: true
---

## User Input

```text
$ARGUMENTS
```

## Workflow

Run this skill after merging a PR. It monitors the deployment and handles Copilot feedback automatically.

### Step 1: Identify the PR

If `$ARGUMENTS` contains a PR number, use that. Otherwise, find the most recently merged PR:

```bash
gh api repos/{owner}/{repo}/pulls?state=closed&sort=updated&direction=desc --jq '.[0] | .number'
```

### Step 2: Monitor CI/CD

Find the most recent active workflow run for the PR branch:

```bash
gh run list --branch "$(gh pr view {pr} --json headRefName --jq '.headRefName')" \
  --limit 5 --json databaseId,status,conclusion,name \
  --jq '.[] | select(.status != "completed") | .databaseId' | head -1
```

If an active run is found, subscribe to it — this blocks and streams live output until the run completes:

```bash
gh run watch <run-id> --exit-status
```

If no active run is found (already completed), fetch the most recent result on the same branch:

```bash
gh run list --branch "$(gh pr view {pr} --json headRefName --jq '.headRefName')" --limit 1 \
  --json status,conclusion,name --jq '.[0] | .name + ": " + .conclusion'
```

- `--exit-status` exits non-zero if the run fails — no manual status check needed
- If **failure**: report the run URL (`gh run view <run-id> --web`) and stop. Suggest investigation.
- If **success**: proceed to Step 3.

### Step 3: Check Copilot Review

Fetch Copilot review comments on the PR:

```bash
gh api repos/{owner}/{repo}/pulls/{pr}/comments --jq '.[] | .path + ":" + (.line // .original_line | tostring) + " | " + .body'
```

Also check the review summary:

```bash
gh api repos/{owner}/{repo}/pulls/{pr}/reviews --jq '.[] | select(.user.login | contains("copilot")) | .state + " | " + .body'
```

### Step 4: Evaluate Findings

If there are 0 Copilot comments:
- Report: "Deploy successful. No Copilot findings. Clean."
- Done.

If there are Copilot comments:
- Count them
- Categorize each as: CRITICAL (blocks correctness), HIGH (should fix), MEDIUM (code quality), LOW (style/nit)
- For each finding, summarize in one line: file, line, issue, severity
- Present the summary table to the user

### Step 5: Offer to Fix

After presenting findings, ask the user:

"Copilot found {N} issues. Want me to fix all of them?"

Options:
- Fix all — apply all fixes, commit, push, create PR, merge, and re-run this monitor
- Fix critical/high only — skip medium/low
- Skip — leave findings as-is

If fixing:
1. Read each affected file
2. Apply the fix using Edit tool
3. Commit with message: `fix: {N} Copilot findings — {summary}`
4. Push to feature branch
5. Create PR, merge (with admin override if needed)
6. Re-run from Step 2 to monitor the new deploy
7. Re-run from Step 3 to check for new Copilot findings
8. Repeat until clean or user says stop

### Step 6: Report

Final report:
- Deploy status (success/failure)
- Copilot findings: count by severity
- Fixes applied: count
- Remaining findings: count
- Clean: yes/no
