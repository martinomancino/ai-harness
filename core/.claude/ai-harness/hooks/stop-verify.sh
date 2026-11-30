#!/usr/bin/env bash
# Stop (and the executor's SubagentStop): the gate Claude must pass before it can finish.
#
# Checks only the files Claude edited in this session:
#   - slop-check (secrets, disabled tests, reasonless suppressions; no dependencies) in git repos;
#   - each adapter's checks on the edited files it owns: for the Node adapter, typecheck, lint and
#     related tests; for Python, ruff; for the Supabase pack, migrations. Adapters use only the
#     tools the project has (docs/adapters.md).
# Your own uncommitted work is never checked. Exit 2 blocks the stop and shows stderr to Claude.
# After 3 failed retries it gives up with exit 1 (shown to you) so it can't loop forever.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
root=$(project_root "$input")
files_log=$(session_file "$input" files)
[ -f "$files_log" ] || exit 0

edited=()
while IFS= read -r f; do
  [ -f "$f" ] || continue
  case "$f" in "$root"/*) edited+=("$f") ;; esac
done < <(sort -u "$files_log")
[ "${#edited[@]}" -eq 0 ] && exit 0

# Skip when the edited files are unchanged since the last pass.
stamp=$(for f in "${edited[@]}"; do printf '%s ' "$f"; git hash-object "$f"; done | git hash-object --stdin)
verified=$(session_file "$input" verified)
[ "$(cat "$verified" 2>/dev/null)" = "$stamp" ] && exit 0

failures=""
fail() { failures+=$'\n\n'"## $1"$'\n'"$(printf '%s\n' "$2" | tail -n 40)"; } # label output (adapters call it)

# slop-check on the edited files (git repos only; it diffs against the main branch).
if git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
  rels=()
  for f in "${edited[@]}"; do rels+=("$(rel "$root" "$f")"); done
  out=$(cd "$root" && node "$HARNESS_DIR/scripts/slop-check.mjs" --quiet "${rels[@]}" 2>&1) || fail "slop-check" "$out"
fi

# Each adapter checks the edited files it owns. Called in this shell so it can call fail.
for adapter in ${ADAPTERS[@]+"${ADAPTERS[@]}"}; do
  owned=()
  for f in "${edited[@]}"; do "${adapter}_owns" "$f" && owned+=("$f"); done
  [ "${#owned[@]}" -gt 0 ] && "${adapter}_on_stop" "$root" "${owned[@]}"
done

attempts_file=$(session_file "$input" attempts)
if [ -z "$failures" ]; then
  printf '%s' "$stamp" >"$verified"
  rm -f "$attempts_file"
  exit 0
fi

if [ "$(jq -r '.stop_hook_active // false' <<<"$input")" != "true" ]; then
  attempts=0
else
  attempts=$(($(cat "$attempts_file" 2>/dev/null || echo 0) + 1))
fi
printf '%s' "$attempts" >"$attempts_file"

if [ "$attempts" -ge 3 ]; then
  printf 'Verification still failing after 3 attempts. Review before trusting this change.%s\n' "$failures" >&2
  exit 1
fi
printf 'Not done: verification failed on files you edited. Fix the causes. Do not weaken checks, skip tests, or add disables.%s\n' "$failures" >&2
exit 2
