#!/usr/bin/env bash
# SubagentStop: when the staff-reviewer finishes, append its findings to this project's reviews.md
# in ~/.claude/ai-harness/lessons/
# (with date and commit), so recurring findings can be spotted and promoted by /harness-tune and the
# reviewer can see what it found before. Capture is done here, not by the reviewer, so the reviewer
# stays read-only. Never blocks.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
[ "$(jq -r '.agent_type // empty' <<<"$input" 2>/dev/null)" = "staff-reviewer" ] || exit 0
findings=$(jq -r '.last_assistant_message // empty' <<<"$input" 2>/dev/null)
[ -n "$findings" ] || exit 0

root=$(project_root "$input")
dir=$(lessons_dir "$root")
mkdir -p "$dir" 2>/dev/null || exit 0
printf '%s\n' "$root" >"$dir/project"
commit=$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo "no-commit")
{
  printf '\n## %s · %s\n\n' "$(date '+%Y-%m-%d %H:%M')" "$commit"
  printf '%s\n' "$findings"
} >>"$dir/reviews.md"
exit 0
