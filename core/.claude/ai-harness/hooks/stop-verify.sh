#!/usr/bin/env bash
# Stop (and the executor's SubagentStop): the gate Claude must pass before it can finish.
#
# Checks only the files Claude edited in this session, with the tools the project already has:
#   - slop-check (secrets, disabled tests, reasonless suppressions; no dependencies) in git repos;
#   - typecheck: the nearest tsconfig.json with the project's tsc; errors count only when they
#     are in an edited file, so a codebase with existing errors doesn't block every session;
#   - lint: the project's oxlint, eslint or biome on the edited files;
#   - tests: the tests related to the edited files, run like the project's own "test:unit" or
#     "test" script (its env and flags), else with its vitest or jest directly;
#   - Python: ruff, when the project configures it;
#   - migrations: the Supabase pack's db-check, when installed.
# Your own uncommitted work is never checked. Exit 2 blocks the stop and shows stderr to Claude.
# After 3 failed retries it gives up with exit 1 (shown to you) so it can't loop forever.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

input=$(cat)
root=$(project_root "$input")
files_log=$(session_file "$input" files)
[ -f "$files_log" ] || exit 0

edited=() js=() py=() sql=()
while IFS= read -r f; do
  [ -f "$f" ] || continue
  case "$f" in "$root"/*) ;; *) continue ;; esac
  edited+=("$f")
  if is_js "$f"; then js+=("$f"); fi
  case "$f" in *.py) py+=("$f") ;; */supabase/migrations/*.sql) sql+=("$f") ;; esac
done < <(sort -u "$files_log")
[ "${#edited[@]}" -eq 0 ] && exit 0

# Skip when the edited files are unchanged since the last pass.
stamp=$(for f in "${edited[@]}"; do printf '%s ' "$f"; git hash-object "$f"; done | git hash-object --stdin)
verified=$(session_file "$input" verified)
[ "$(cat "$verified" 2>/dev/null)" = "$stamp" ] && exit 0

failures=""
fail() { failures+=$'\n\n'"## $1"$'\n'"$(printf '%s\n' "$2" | tail -n 40)"; }
rel() { printf '%s' "${2#"$1"/}"; } # dir file -> path relative to dir

# Group files by the folder a tool runs from: prints "dir<TAB>file" lines, sorted.
group() { # test-fn arg files...
  local fn=$1 arg=$2 f dir
  shift 2
  for f in "$@"; do dir=$(find_up "$f" "$root" "$fn" "$arg") && printf '%s\t%s\n' "$dir" "$f"; done | sort
}
# Run a command once per group: cmd is called as cmd dir files...
per_group() { # cmd < groups
  local cmd=$1 dir f cur="" batch=()
  while IFS=$'\t' read -r dir f; do
    if [ -n "$cur" ] && [ "$dir" != "$cur" ]; then "$cmd" "$cur" "${batch[@]}"; batch=(); fi
    cur=$dir
    batch+=("$f")
  done
  [ -n "$cur" ] && "$cmd" "$cur" "${batch[@]}"
  return 0
}

# 1. slop-check on the edited files (git repos only; it diffs against the main branch).
if git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
  rels=()
  for f in "${edited[@]}"; do rels+=("$(rel "$root" "$f")"); done
  out=$(cd "$root" && node "$HARNESS_DIR/scripts/slop-check.mjs" --quiet "${rels[@]}" 2>&1) || fail "slop-check" "$out"
fi

# 2. TypeScript: errors in edited files only.
typecheck() { # dir files...
  local dir=$1 tsc out f mine="" ts_files=0
  shift
  for f in "$@"; do case "$f" in *.ts | *.tsx | *.mts | *.cts) ts_files=1 ;; esac; done
  [ "$ts_files" -eq 1 ] || return 0
  tsc=$(bin_from "$dir" tsc) || return 0
  out=$(cd "$dir" && "$tsc" --noEmit --pretty false -p tsconfig.json 2>&1) && return 0
  for f in "$@"; do mine+=$(grep -F -- "$(rel "$dir" "$f")(" <<<"$out")$'\n'; done
  if [ -n "${mine//$'\n'/}" ]; then
    fail "typecheck ($(rel "$root" "$dir"))" "$mine"
  elif ! grep -Eq '^[^ ].*\([0-9]+,[0-9]+\): error' <<<"$out"; then
    fail "typecheck ($(rel "$root" "$dir"))" "$out" # a config-level error, not one in some other file
  fi
}
# Process substitution, not a pipe: per_group must run in this shell so fail() can record failures.
[ "${#js[@]}" -gt 0 ] && per_group typecheck < <(group has_file tsconfig.json "${js[@]}")

# 3. Lint with the project's linter (no fixes here; post-edit already applied them).
lint() { # dir files... (dir is "folder|tool")
  local spec=$1 out
  shift
  out=$(run_linter "${spec%%|*}" "${spec#*|}" no "$@" 2>&1) || fail "lint (${spec#*|})" "$out"
}
if [ "${#js[@]}" -gt 0 ]; then
  per_group lint < <(for f in "${js[@]}"; do spec=$(linter_for "$f" "$root") && printf '%s\t%s\n' "$spec" "$f"; done | sort)
fi

# 4. Tests related to the edited files, the way the project's own test script runs them.
related_tests() { # dir files...
  local dir=$1 runner spec label cmd out
  shift
  if declares "$dir" vitest; then runner=vitest; else runner=jest; fi
  spec=$(related_tests_command "$dir" "$runner" "$@")
  [ -n "$spec" ] || return 0 # a test script that isn't a plain jest/vitest command: don't guess
  label=${spec%%$'\n'*} cmd=${spec#*$'\n'}
  out=$(cd "$dir" && PATH="$(node_bins "$dir" "$root")$PATH" bash -c "$cmd" 2>&1) || fail "tests: $label" "$out"
}
[ "${#js[@]}" -gt 0 ] && per_group related_tests < <(group declares_tests x "${js[@]}")

# 5. Python.
if [ "${#py[@]}" -gt 0 ] && uses_ruff "$root" && ruff=$(ruff_bin "$root"); then
  out=$(cd "$root" && "$ruff" check --quiet "${py[@]}" 2>&1) || fail "lint (ruff)" "$out"
fi

# 6. Database migrations (Supabase pack).
if [ "${#sql[@]}" -gt 0 ] && [ -f "$HARNESS_DIR/scripts/db-check.sh" ]; then
  out=$(cd "$root" && bash "$HARNESS_DIR/scripts/db-check.sh" "${sql[@]}" 2>&1) || fail "database" "$out"
fi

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
