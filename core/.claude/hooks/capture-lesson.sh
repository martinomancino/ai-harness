#!/usr/bin/env bash
# UserPromptSubmit: when a prompt reads like a correction ("don't...", "stop...", "I told you..."),
# append it to .claude/lessons/inbox.md for /harness-tune to triage later.
# Never blocks and never adds context: capture only. False positives are cheap (triage drops them);
# a missed correction is the costly case, so the pattern is broad.
# The lessons folder is gitignored: raw prompts can contain things that shouldn't be committed.
set -uo pipefail

input=$(cat)
prompt=$(jq -r '.prompt // empty' <<<"$input" 2>/dev/null) || exit 0
[ -n "$prompt" ] || exit 0
case "$prompt" in /*) exit 0 ;; esac # slash commands are instructions, not corrections

pattern="(^|[^a-z])(don'?t|do not|never|stop|avoid|instead of|why did you|why are you|i told you|i said|i asked|not like that|that's wrong|this is wrong|wrong again|again\?|shouldn'?t|should not|no more|please remove|revert|undo that|too complex|over-?engineer|over-?complicated|unnecessary|keep it simple)([^a-z]|$)"
printf '%s' "$prompt" | tr '[:upper:]' '[:lower:]' | grep -Eq "$pattern" || exit 0

dir="${CLAUDE_PROJECT_DIR:-.}/.claude/lessons"
mkdir -p "$dir" 2>/dev/null || exit 0
text=$(printf '%s' "$prompt" | tr '\n\r\t' '   ' | cut -c1-500)
printf -- '- %s [correction] %s\n' "$(date '+%Y-%m-%d %H:%M')" "$text" >>"$dir/inbox.md"
exit 0
