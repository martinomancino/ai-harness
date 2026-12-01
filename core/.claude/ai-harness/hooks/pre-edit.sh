#!/usr/bin/env bash
# PreToolUse(Edit|Write|MultiEdit|NotebookEdit): before Claude's first edit to a file in a session,
# record the file as it is now, and let its adapter record the problems it already has. The gate
# then holds Claude to "no new problems", not to fixing what was there before. Never blocks.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
file=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$input")
[ -n "$file" ] || exit 0
case "$file" in */node_modules/* | */.venv/*) exit 0 ;; esac
[ -d "$(dirname "$file")" ] && file=$(physical "$file")
orig=$(session_file "$input" orig)
awk -F'\t' -v f="$file" '$1 == f { found = 1 } END { exit !found }' "$orig" 2>/dev/null && exit 0

printf '%s\t%s\n' "$file" "$(content_hash "$file")" >>"$orig"
root=$(project_root "$input")
HARNESS_BASE=$(session_file "$input" base)
export HARNESS_BASE
for adapter in ${ADAPTERS[@]+"${ADAPTERS[@]}"}; do
  "${adapter}_owns" "$file" || continue
  mkdir -p "$HARNESS_BASE/$adapter"
  if declare -F "${adapter}_on_baseline" >/dev/null; then "${adapter}_on_baseline" "$file" "$root" >/dev/null 2>&1; fi
done
exit 0
