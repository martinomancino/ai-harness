#!/usr/bin/env bash
# PostToolUse(Edit|Write|MultiEdit|NotebookEdit): remember which file Claude edited (the Stop gate
# checks only those), then let the adapter for that kind of file format it (only if it was already
# formatted) and report problems the edit introduced: new ones, not ones the file already had.
# Problems go straight back to Claude (exit 2 = stderr is shown to Claude). Adapters use only the
# tools the project has, so this does nothing where it has none.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
file=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$input")
[ -n "$file" ] && [ -f "$file" ] || exit 0
case "$file" in */node_modules/* | */.venv/*) exit 0 ;; esac
file=$(physical "$file")
root=$(project_root "$input")
printf '%s\n' "$file" >>"$(session_file "$input" files)"
HARNESS_BASE=$(session_file "$input" base)
export HARNESS_BASE

# Prune state from sessions older than a week (cheap, and keeps ~/.claude tidy).
find "$HARNESS_DIR/state" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} + 2>/dev/null

for adapter in ${ADAPTERS[@]+"${ADAPTERS[@]}"}; do
  "${adapter}_owns" "$file" || continue
  if ! out=$("${adapter}_on_edit" "$file" "$root" 2>&1); then
    printf 'New problems in %s (%s), introduced by this edit. Fix the cause; do not add suppressions:\n%s\n' "$file" "$adapter" "$(printf '%s\n' "$out" | tail -n 40)" >&2
    exit 2
  fi
done
exit 0
