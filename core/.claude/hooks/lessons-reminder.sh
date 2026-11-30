#!/usr/bin/env bash
# SessionStart: if enough unprocessed lessons have piled up, tell Claude (stdout becomes context)
# so it can suggest /harness-tune. Silent otherwise. Never blocks.
set -uo pipefail

dir="${CLAUDE_PROJECT_DIR:-.}/.claude/lessons"
corrections=$(grep -c '^- ' "$dir/inbox.md" 2>/dev/null || true)
reviews=$(grep -c '^## ' "$dir/reviews.md" 2>/dev/null || true)
total=$((${corrections:-0} + ${reviews:-0}))
[ "$total" -ge 5 ] || exit 0
printf 'Harness: %s unprocessed lessons (%s corrections, %s reviews) in .claude/lessons/. Mention once, briefly, that the user can run /harness-tune to turn recurring ones into checks.\n' \
  "$total" "${corrections:-0}" "${reviews:-0}"
exit 0
