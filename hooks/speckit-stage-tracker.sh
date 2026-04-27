#!/usr/bin/env bash
set -e

input=$(cat)

tool_name=$(echo "$input" | node -e "const d=JSON.parse(require('fs').readFileSync('/dev/stdin','utf8')); process.stdout.write(d.tool_name||'')" 2>/dev/null || true)
skill=$(echo "$input" | node -e "const d=JSON.parse(require('fs').readFileSync('/dev/stdin','utf8')); process.stdout.write((d.tool_input&&d.tool_input.skill)||'')" 2>/dev/null || true)

if [ "$tool_name" != "Skill" ]; then
    echo "{}"
    exit 0
fi

STATE_FILE="$HOME/.claude/MEMORY/STATE/speckit-stage.json"

case "$skill" in
    speckit-claim)     step=1 ;;
    speckit-clarify)   step=2 ;;
    speckit-checklist) step=3 ;;
    speckit-plan)      step=4 ;;
    speckit-tasks)     step=5 ;;
    speckit-analyze)   step=6 ;;
    speckit-implement) step=7 ;;
    speckit-deploy)
        rm -f "$STATE_FILE"
        echo "{}"
        exit 0
        ;;
    *)
        echo "{}"
        exit 0
        ;;
esac

mkdir -p "$HOME/.claude/MEMORY/STATE"
updated=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
node -e "
const fs = require('fs');
fs.writeFileSync('$STATE_FILE', JSON.stringify({
    skill: '/$skill',
    step: $step,
    updated: '$updated'
}, null, 2));
" 2>/dev/null || true

echo "{}"
exit 0
