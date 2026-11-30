#!/usr/bin/env bash
# Stop: the gate Claude must pass before it can finish a turn.
# Scoped to changed TypeScript files, skipped when nothing changed since the last pass.
# Exit 2 blocks the stop and shows stderr to Claude. After 3 failed retries it gives up
# with exit 1 (shown to you, not to Claude) so it can never loop forever.
set -uo pipefail

input=$(cat)
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
git_dir=$(git rev-parse --git-dir 2>/dev/null) || exit 0

# Bash 3.2-compatible (macOS default shell): no mapfile, no GNU-only flags.
changed=()
while IFS= read -r f; do
  [ -f "$f" ] && changed+=("$f")
done < <({ git diff --name-only HEAD; git ls-files --others --exclude-standard; } | grep -E '\.(ts|tsx|mts|cts)$' | sort -u)
[ "${#changed[@]}" -eq 0 ] && exit 0

# Skip if the working tree is identical to the last state that passed.
stamp=$({
  git diff HEAD
  git ls-files --others --exclude-standard | while IFS= read -r f; do git hash-object "$f"; done
} | git hash-object --stdin)
[ "$(cat "$git_dir/claude-verified" 2>/dev/null)" = "$stamp" ] && exit 0

failures=""
check() {
  local name=$1 out
  shift
  if ! out=$("$@" 2>&1); then
    failures+=$'\n\n'"## $name"$'\n'"$(printf '%s\n' "$out" | tail -n 40)"
  fi
}

check "typecheck" pnpm -s typecheck
check "lint" pnpm exec eslint --no-warn-ignored --max-warnings=0 "${changed[@]}"
check "architecture" pnpm -s arch
check "slop-check" node scripts/slop-check.mjs --quiet
check "tests" pnpm exec vitest related --run --passWithNoTests --allowOnly=false "${changed[@]}"

attempts_file="$git_dir/claude-verify-attempts"
if [ -z "$failures" ]; then
  printf '%s' "$stamp" >"$git_dir/claude-verified"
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

printf 'Not done: verification failed. Fix the causes. Do not weaken checks, skip tests, or add disables.%s\n' "$failures" >&2
exit 2
