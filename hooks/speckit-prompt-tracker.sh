#!/usr/bin/env bash
# Fires on UserPromptSubmit — detects /speckit-* commands and writes the
# stage state file immediately, before the skill runs.
set -e

input=$(cat)

prompt=$(echo "$input" | node -e "
const d = JSON.parse(require('fs').readFileSync('/dev/stdin','utf8'));
process.stdout.write(d.prompt || '');
" 2>/dev/null || true)

STATE_FILE="$HOME/.claude/MEMORY/STATE/speckit-stage.json"

skill=$(echo "$prompt" | sed -n 's|^/speckit-\([a-z-]*\).*|\1|p' 2>/dev/null || true)

if [ -z "$skill" ]; then
    echo '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":""}}'
    exit 0
fi

case "$skill" in
    claim)     step=1 ;;
    clarify)   step=2 ;;
    checklist) step=3 ;;
    plan)      step=4 ;;
    tasks)     step=5 ;;
    analyze)   step=6 ;;
    implement) step=7 ;;
    deploy)    step=8 ;;
    *)
        echo '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":""}}'
        exit 0
        ;;
esac

mkdir -p "$HOME/.claude/MEMORY/STATE"
updated=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
node -e "
const fs = require('fs');
fs.writeFileSync('$STATE_FILE', JSON.stringify({
    skill: '/speckit-$skill',
    step: $step,
    updated: '$updated'
}, null, 2));
" 2>/dev/null || true

echo '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":""}}'
exit 0
