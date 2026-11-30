#!/usr/bin/env bash
# PostToolUse(Edit|Write|MultiEdit|NotebookEdit): remember which file Claude edited (the Stop gate
# checks only those), format it with the project's formatter, apply the project linter's safe
# fixes, and send remaining lint errors back to Claude (exit 2 = stderr is shown to Claude).
# Uses only tools the project already declares; does nothing in projects without them.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
file=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$input")
[ -n "$file" ] && [ -f "$file" ] || exit 0
case "$file" in */node_modules/*) exit 0 ;; esac
file=$(cd "$(dirname "$file")" && pwd)/$(basename "$file")
root=$(project_root "$input")
printf '%s\n' "$file" >>"$(session_file "$input" files)"

# Prune state from sessions older than a week (cheap, and keeps ~/.claude tidy).
find "$HARNESS_DIR/state" -type f -mtime +7 -delete 2>/dev/null

if is_js "$file"; then
  if dir=$(find_up "$file" "$root" declares prettier); then
    "$(bin_from "$dir" prettier)" --write --log-level=warn "$file" >/dev/null 2>&1
  elif dir=$(find_up "$file" "$root" declares @biomejs/biome); then
    (cd "$dir" && "$(bin_from "$dir" biome)" format --write "$file" >/dev/null 2>&1)
  fi
  spec=$(linter_for "$file" "$root") || exit 0
  if ! out=$(run_linter "${spec%%|*}" "${spec#*|}" yes "$file" 2>&1); then
    printf 'Lint errors in %s. Fix the cause; do not add disables:\n%s\n' "$file" "$(printf '%s\n' "$out" | tail -n 40)" >&2
    exit 2
  fi
elif [ "${file##*.}" = py ] && uses_ruff "$root" && ruff=$(ruff_bin "$root"); then
  "$ruff" format --quiet "$file" >/dev/null 2>&1
  if ! out=$(cd "$root" && "$ruff" check --fix --quiet "$file" 2>&1); then
    printf 'Lint errors in %s. Fix the cause; do not add noqa:\n%s\n' "$file" "$(printf '%s\n' "$out" | tail -n 40)" >&2
    exit 2
  fi
fi
exit 0
