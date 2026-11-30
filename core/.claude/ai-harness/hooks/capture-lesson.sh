#!/usr/bin/env bash
# UserPromptSubmit: when a prompt reads like a correction ("don't...", "stop...", "I told you..."),
# append it to this project's inbox in ~/.claude/ai-harness/lessons/ for /harness-tune to triage.
# Never blocks and never adds context: capture only. False positives are cheap (triage drops them);
# a missed correction is the costly case, so the pattern is broad.
# Lessons live outside the project, so raw prompts never end up in a repo.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
prompt=$(jq -r '.prompt // empty' <<<"$input" 2>/dev/null) || exit 0
[ -n "$prompt" ] || exit 0
case "$prompt" in /*) exit 0 ;; esac # slash commands are instructions, not corrections

pattern="(^|[^a-z])(don'?t|do not|never|stop|avoid|instead of|why did you|why are you|i told you|i said|i asked|not like that|that's wrong|this is wrong|wrong again|again\?|shouldn'?t|should not|no more|please remove|revert|undo that|too complex|over-?engineer|over-?complicated|unnecessary|keep it simple)([^a-z]|$)"
printf '%s' "$prompt" | tr '[:upper:]' '[:lower:]' | grep -Eq "$pattern" || exit 0

root=$(project_root "$input")
dir=$(lessons_dir "$root")
mkdir -p "$dir" 2>/dev/null || exit 0
printf '%s\n' "$root" >"$dir/project"
text=$(printf '%s' "$prompt" | tr '\n\r\t' '   ' | cut -c1-500)
printf -- '- %s [correction] %s\n' "$(date '+%Y-%m-%d %H:%M')" "$text" >>"$dir/inbox.md"
exit 0
