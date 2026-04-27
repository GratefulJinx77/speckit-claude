#!/usr/bin/env bash
# scan.sh — thin wrapper around scripts/migration-backlog.ts so the skill
# can be invoked from anywhere in the repo.
#
# Usage: .claude/skills/migration-backlog/scan.sh [subcommand] [args]
#
# Subcommands:
#   (empty)                      summary (default)
#   summary                      counts + next actionable + deferred tables
#   list [status]                full list, optionally filtered by status
#                                (built, built (schema), built (reduced),
#                                deferred, retracted, planned)
#                                Note: 'built' matches all three built variants.
#   show <tag>                   details for a single entry
#   next                         planned entries with no unsatisfied blockers
#
# Examples:
#   .claude/skills/migration-backlog/scan.sh
#   .claude/skills/migration-backlog/scan.sh list planned
#   .claude/skills/migration-backlog/scan.sh show NEW-047
#   .claude/skills/migration-backlog/scan.sh next
#
# Forwards all arguments to the underlying tsx script. Exits with the same
# exit code the script returns. Never modifies any file.

set -euo pipefail

# Resolve repo root from the script's own location so the skill works from
# any subdirectory.
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../../.." && pwd)"

cd "${repo_root}"
exec npx tsx scripts/migration-backlog.ts "$@"
