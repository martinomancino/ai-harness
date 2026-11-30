#!/usr/bin/env bash
# PostToolUse(Edit|Write): format the edited file, auto-fix lint, and send any
# remaining lint errors back to Claude (exit 2 = stderr is shown to Claude).
set -uo pipefail

file=$(jq -r '.tool_input.file_path // empty')
[[ "$file" =~ \.(ts|tsx|mts|cts)$ ]] || exit 0
[[ -f "$file" ]] || exit 0
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0

pnpm exec prettier --write --log-level=warn "$file" >/dev/null 2>&1

if ! out=$(pnpm exec eslint --fix --no-warn-ignored --max-warnings=0 "$file" 2>&1); then
  printf 'ESLint errors in %s. Fix the cause; do not add disables:\n%s\n' "$file" "$out" >&2
  exit 2
fi
exit 0
