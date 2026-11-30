#!/usr/bin/env bash
# PostToolUse(Edit|Write|MultiEdit|NotebookEdit): remember which file Claude edited (the Stop gate
# checks only those), then let the adapter for that kind of file format it, apply safe fixes and
# report what's left. Problems go straight back to Claude (exit 2 = stderr is shown to Claude).
# Adapters use only the tools the project has, so this does nothing where it has none.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
file=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$input")
[ -n "$file" ] && [ -f "$file" ] || exit 0
case "$file" in */node_modules/* | */.venv/*) exit 0 ;; esac
file=$(physical "$file")
root=$(project_root "$input")
printf '%s\n' "$file" >>"$(session_file "$input" files)"

# Prune state from sessions older than a week (cheap, and keeps ~/.claude tidy).
find "$HARNESS_DIR/state" -type f -mtime +7 -delete 2>/dev/null

for adapter in ${ADAPTERS[@]+"${ADAPTERS[@]}"}; do
  "${adapter}_owns" "$file" || continue
  if ! out=$("${adapter}_on_edit" "$file" "$root" 2>&1); then
    printf 'Problems in %s (%s). Fix the cause; do not add suppressions:\n%s\n' "$file" "$adapter" "$(printf '%s\n' "$out" | tail -n 40)" >&2
    exit 2
  fi
done
exit 0
