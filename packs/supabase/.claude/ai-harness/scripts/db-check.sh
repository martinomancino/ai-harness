#!/usr/bin/env bash
# Database checks for Supabase projects (Supabase pack). The Stop hook runs it, from the project
# root, when Claude edits a migration. You can run it yourself the same way.
#
#   bash ~/.claude/scripts/db-check.sh [files.sql...]   lint these (default: migrations changed vs main)
#   bash ~/.claude/scripts/db-check.sh --base <ref>     lint migrations changed vs <ref>
#
# 1. Squawk lints migrations for operations that lock tables or break running clients. It uses the
#    project's squawk (node_modules) or one on PATH, and the project's .squawk.toml if it has one;
#    skipped with a note when squawk isn't installed (npm i -g squawk-cli).
# 2. If the local Supabase stack is running, `supabase db advisors` checks the resulting schema
#    for security and performance problems (RLS off, unindexed foreign keys, ...). Skipped, with
#    a note, when the stack isn't up.
# Bash 3.2-compatible.
set -uo pipefail

base=""
files=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base=$2; shift 2 ;;
    *) files+=("$1"); shift ;;
  esac
done

if [ ${#files[@]} -eq 0 ]; then
  if [ -z "$base" ]; then
    for ref in origin/main main HEAD; do git rev-parse --verify --quiet "$ref^{commit}" >/dev/null && { base=$ref; break; }; done
  fi
  mb=$(git merge-base "$base" HEAD 2>/dev/null || echo "$base")
  while IFS= read -r f; do
    [ -f "$f" ] && files+=("$f")
  done < <({ git diff --name-only --diff-filter=AM "$mb" -- 'supabase/migrations/*.sql'; git ls-files --others --exclude-standard -- 'supabase/migrations/*.sql'; } | sort -u)
fi

status=0
migrations=()
for f in ${files[@]+"${files[@]}"}; do
  case "$f" in supabase/migrations/*.sql | */supabase/migrations/*.sql) migrations+=("$f") ;; esac
done

if [ -x node_modules/.bin/squawk ]; then squawk=node_modules/.bin/squawk; else squawk=$(command -v squawk || true); fi
# Without a project config, skip prefer-robust-stmts: it asks for IF NOT EXISTS everywhere, which
# migration tools that track applied versions don't need.
squawk_args=(--reporter gcc)
[ -f .squawk.toml ] || squawk_args+=(--exclude prefer-robust-stmts)
if [ ${#migrations[@]} -gt 0 ] && [ -z "$squawk" ]; then
  echo "db-check: squawk isn't installed; skipped migration lint (npm i -g squawk-cli)."
elif [ ${#migrations[@]} -gt 0 ]; then
  if ! "$squawk" "${squawk_args[@]}" "${migrations[@]}"; then
    echo "Migration lint failed. Fix the migration (e.g. SET lock_timeout/statement_timeout, CONCURRENTLY, expand/contract instead of rename)." >&2
    status=1
  fi
fi

if command -v supabase >/dev/null 2>&1 && supabase status >/dev/null 2>&1; then
  if ! supabase db advisors --type all --level warn --fail-on error; then
    echo "Supabase advisors found errors in the local schema (see above)." >&2
    status=1
  fi
else
  echo "db-check: local Supabase stack not running; skipped advisors (run supabase start to include them)."
fi
exit $status
