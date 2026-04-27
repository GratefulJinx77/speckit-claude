---
name: "speckit-claim"
description: "Claim a feature spec for development: pulls origin/master, creates a feature branch, writes and commits CLAIMED.md so the build-order page immediately reflects the claim."
argument-hint: "Feature number, e.g. 42 or F42 (optionally followed by a short branch name, e.g. 42 user-auth)"
user-invocable: true
disable-model-invocation: true
---

## User Input

```text
$ARGUMENTS
```

## Purpose

Claim a spec before starting planning work. This is the **first command in every feature build** — it replaces the ad-hoc CLAIMED.md writes that were buried inside `/speckit-plan` and `/speckit-implement`.

Running this skill:
1. Ensures you're branching from fresh `origin/master` (not a stale local checkout)
2. Creates your feature branch in one step
3. Commits and pushes `CLAIMED.md` so the build-order HTML page immediately shows the spec as Claimed and removes it from other devs' Up Next recommendations

## Step 0 — Lead handoff (mandatory)

The lifecycle lead for spec-kit operations is the `speckit-workflow` agent. The session running this skill **MUST** spawn `speckit-workflow` via the Agent tool as its very first action, then wait for that sub-agent to return. The wrapper session does **not** execute the Workflow below itself.

Spawn parameters:

- `subagent_type`: `"speckit-workflow"`
- `description`: `"speckit-claim — lead"`
- `prompt`: must include
  1. The full `$ARGUMENTS` value (so `speckit-workflow` sees the same user input).
  2. The directive: "You are the spec-lifecycle lead. Run the full Workflow of `/speckit-claim` (`.claude/skills/speckit-claim/SKILL.md`) end-to-end — argument parsing, claim validation, branch creation, CLAIMED.md commit, claim-PR auto-merge, pin-block backfill, and the final hand-off to `/speckit-clarify`."
  3. The hand-off rule: "After the claim succeeds, surface `/speckit-clarify` for the user to type — do not invoke it yourself. Pipeline order: /speckit-claim → /speckit-clarify → /speckit-plan → /speckit-checklist (optional) → /speckit-tasks → /speckit-analyze → /speckit-implement."

After `speckit-workflow` returns, the wrapper session summarizes the result for the user and exits. The wrapper does **not** repeat any of the Workflow steps.

The Workflow below is the protocol the **lead session** (`speckit-workflow`) follows — not the wrapper.

## Workflow

### Step 1: Parse arguments

If `$ARGUMENTS` is blank or contains no feature number, first scan `specs/` and build an availability table, then present it via `AskUserQuestion`:

```bash
python3 - << 'PYSCRIPT'
import os, re

rows = []
for spec_dir in sorted(os.listdir("specs")):
    spec_path = f"specs/{spec_dir}/spec.md"
    claimed_path = f"specs/{spec_dir}/CLAIMED.md"
    if not os.path.isfile(spec_path):
        continue
    with open(spec_path) as f:
        head = "".join(f.readline() for _ in range(40))
    status_m = re.search(r'\*\*Status\*\*:\s*(.+)', head)
    status = status_m.group(1).strip() if status_m else "Unknown"
    if re.match(r'^(Built|Complete|Superseded)', status, re.I):
        continue
    title_m = re.search(r'^# (.+)', head, re.M)
    title = re.sub(r'^Feature Specification:\s*', '', title_m.group(1)).strip() if title_m else spec_dir
    title = title[:45] + "…" if len(title) > 45 else title
    size_m = re.search(r'\*\*Estimated effort\*\*:\s*(\S+)', head)
    size = size_m.group(1).strip() if size_m else "?"
    num_m = re.match(r'^(\d+)', spec_dir)
    num = int(num_m.group(1)) if num_m else 0
    if os.path.isfile(claimed_path):
        with open(claimed_path) as cf:
            claimer_m = re.search(r'Claimed by:\s*(.+)', cf.read())
        claimer = claimer_m.group(1).strip() if claimer_m else "unknown"
        claim_status = f"Claimed — {claimer.split('@')[0]}"
    else:
        claim_status = "Available"
    rows.append((num, f"F{num}", title, size, claim_status))

print("| F-ID | Title | Size | Status |")
print("|------|-------|------|--------|")
for _, fid, title, size, status in rows:
    print(f"| {fid} | {title} | {size} | {status} |")
PYSCRIPT
```

Present the table output, then use `AskUserQuestion` to ask:

> "Which feature do you want to claim? Enter the feature number and optional short-name (e.g. `42` or `42 user-auth`)."

Use the response as the full argument string, then parse it.

Extract the feature number and optional short name from `$ARGUMENTS`:
- `42` → number=42, short-name=(derive from spec title)
- `F42` → number=42, short-name=(derive from spec title)
- `42 user-auth` → number=42, short-name=user-auth
- `F42 user-auth` → number=42, short-name=user-auth

If no short-name is provided, derive one from the spec title (first 2–3 words, lowercased, hyphenated). If `spec.md` is missing or has no parseable title, use `feature` as the fallback (e.g., `f42-feature`).

### Step 2: Locate the spec directory

```bash
SPEC_DIR=$(ls specs/ | grep "^0*${NUM}-" | head -1)
[ -z "$SPEC_DIR" ] && echo "ERROR: No spec directory found for F${NUM}" && exit 1
SPEC_PATH="specs/$SPEC_DIR/spec.md"
```

### Step 3: Validate the spec is claimable

Read the first 30 lines of `$SPEC_PATH` and check `**Status**:`:

```bash
current_status=$(head -30 "$SPEC_PATH" | grep -m1 '\*\*Status\*\*:' | sed -E 's/.*\*\*Status\*\*:\s*//')
```

- If status matches `/^Built/i` or `/^Complete/i` → **ABORT**: "F{N} is already Built — nothing to claim."
- If status matches `/^Superseded/i` → **ABORT**: "F{N} is Superseded — claim the superseding spec instead."

### Step 4: Check for existing claim

If `specs/$SPEC_DIR/CLAIMED.md` exists, read the existing claimer and use `AskUserQuestion` to ask:

> "WARNING: This spec is already claimed by `{existing_claimer}`. Are you sure you want to re-claim it? (yes/no)"

Only proceed if the user answers `yes`. Any other answer aborts with: "Re-claim cancelled."

### Step 5: Refresh from origin/master

```bash
git fetch origin master --quiet
```

Fail loud if fetch fails — do not claim against stale data.

### Step 6: Compute branch name

Branch name format: `{NNN}-{short-name}` (e.g., `042-user-auth`), using the zero-padded directory number from `$SPEC_DIR`. This matches what `check_feature_branch` and `find_feature_dir_by_prefix` in `common.sh` expect, and what the build-order scanner uses for branch detection. Sanitize before constructing the branch name:

```bash
SANITIZED_SHORT_NAME="$(printf '%s' "$SHORT_NAME" \
  | tr '[:upper:]' '[:lower:]' \
  | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"

if [ -z "$SANITIZED_SHORT_NAME" ]; then
  echo "ERROR: short-name must contain at least one alphanumeric character after normalization"
  exit 1
fi

PADDED_NUM="$(echo "$SPEC_DIR" | grep -oE '^[0-9]+')"
BRANCH="${PADDED_NUM}-${SANITIZED_SHORT_NAME}"

# Check origin before attempting — avoids partial state if checkout fails
if git show-ref --verify --quiet "refs/remotes/origin/$BRANCH"; then
  echo "ERROR: Branch $BRANCH already exists on origin — is this spec already claimed?"
  exit 1
fi
```

### Step 7: Land CLAIMED.md on master, then create feature branch

CLAIMED.md must be on master so the build-order Pages site reflects the claim immediately. The branch protection ruleset requires a PR with passing status checks (e2e + Workflow audit) — no approval required (0 approvals, CI is the only gate). Both checks complete in ~2 minutes for CLAIMED.md-only PRs.

```bash
REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
TMP_BRANCH="_speckit-claim-tmp-${PADDED_NUM}-$(date -u +%s)"

# Clean up any leftover temp branch from a previous failed run
if git show-ref --verify --quiet "refs/remotes/origin/$TMP_BRANCH"; then
  git push origin --delete "$TMP_BRANCH" 2>/dev/null || true
fi

git checkout -B "$TMP_BRANCH" origin/master

cat > "specs/$SPEC_DIR/CLAIMED.md" <<CLAIM
Claimed by: ${USER_EMAIL:-unknown}
Started: $(date -u +%Y-%m-%dT%H:%M:%SZ)
Branch: $BRANCH
Session: ${CLAUDE_SESSION_ID:-manual}
CLAIM

git add "specs/$SPEC_DIR/CLAIMED.md"
git commit -m "claim(F${NUM}): claim spec for development"
git push origin "$TMP_BRANCH"

PR_URL="$(gh pr create \
  --repo "$REPO" \
  --base master \
  --head "$TMP_BRANCH" \
  --title "claim(F${NUM}): claim spec for development" \
  --body "Automated claim commit from /speckit-claim. CLAIMED.md must land on master for the build-order Pages site to reflect this claim.")"
PR_NUM="$(basename "$PR_URL")"

# Wait for required status checks (e2e + Workflow audit) — ~2 min for CLAIMED.md-only PRs
echo "Waiting for status checks on claim PR $PR_NUM..."
for i in $(seq 1 30); do
  HEAD_SHA="$(gh api "repos/$REPO/pulls/$PR_NUM" --jq .head.sha 2>/dev/null)"
  all_done=$(gh api "repos/$REPO/commits/$HEAD_SHA/check-runs?per_page=50" 2>/dev/null | \
    python3 -c "import sys,json; runs=[r for r in json.load(sys.stdin).get('check_runs',[]) if r['name'] in ('e2e','Workflow audit')]; print('yes' if runs and all(r['status']=='completed' for r in runs) else 'no')")
  [ "$all_done" = "yes" ] && break
  sleep 15
done

if ! gh pr merge "$PR_NUM" --merge --delete-branch; then
  echo "ERROR: Failed to merge claim PR: $PR_URL" >&2
  echo "Checks may still be running. Merge $PR_URL manually once checks pass." >&2
  exit 1
fi

# Create the feature branch from the now-updated master
git fetch origin master
git checkout -b "$BRANCH" origin/master
git push -u origin "$BRANCH"
```

### Step 8: Refresh spec-dir pins

Run from repo root to ensure all downstream artifacts in the spec directory carry fresh pin blocks. This is a no-op on a first claim (nothing downstream exists yet) but is essential on re-claims where plan.md/tasks.md/checklists may exist and spec.md may have drifted since they were last generated:

```bash
bash scripts/build-order/backfill-pins.sh --spec "specs/$SPEC_DIR"
```

Idempotent — safe to run even when nothing needs updating.

### Step 9: Report

Output:
```
✅ Claimed F{N}: {spec title}
   Branch: {branch-name}
   Claimer: {USER_EMAIL}
   Build-order page will update on next CI run (CLAIMED.md is now on master)
```

Then use `AskUserQuestion` to say:

> "Claim complete. To continue, type `/speckit-clarify` to generate clarifying questions for this spec."

Do not invoke `/speckit-clarify` yourself. The user must type the command.

## Anti-criteria

- MUST NOT overwrite an existing CLAIMED.md without explicit user confirmation (Step 4)
- MUST NOT proceed if `**Status**:` is Built / Complete / Superseded (Step 3)
- MUST NOT branch from local master — always branch from `origin/master` (Steps 6–7)
- MUST NOT leave CLAIMED.md uncommitted — claim is invisible until on master (Step 7)
- MUST NOT use ruleset delete/restore — bypass actor privilege makes that unnecessary
- MUST NOT invoke `/speckit-clarify` via the Skill tool or any other mechanism — the user must type the command themselves (Step 9)
- MUST spawn `speckit-workflow` as the spec-lifecycle lead via the Agent tool before running any Workflow step (Step 0). The wrapper session does NOT execute the Workflow itself.
