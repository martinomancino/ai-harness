#!/usr/bin/env bash
# SubagentStop: when the staff-reviewer finishes, append its findings to .claude/lessons/reviews.md
# (with date and commit), so recurring findings can be spotted and promoted by /harness-tune and the
# reviewer can see what it found before. Capture is done here, not by the reviewer, so the reviewer
# stays read-only. Never blocks.
set -uo pipefail

input=$(cat)
[ "$(jq -r '.agent_type // empty' <<<"$input" 2>/dev/null)" = "staff-reviewer" ] || exit 0
findings=$(jq -r '.last_assistant_message // empty' <<<"$input" 2>/dev/null)
[ -n "$findings" ] || exit 0

cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
mkdir -p .claude/lessons 2>/dev/null || exit 0
commit=$(git rev-parse --short HEAD 2>/dev/null || echo "no-commit")
{
  printf '\n## %s · %s\n\n' "$(date '+%Y-%m-%d %H:%M')" "$commit"
  printf '%s\n' "$findings"
} >>.claude/lessons/reviews.md
exit 0
