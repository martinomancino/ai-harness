# shellcheck shell=bash
# Adapter: Supabase migrations (Supabase pack). Sourced by the harness hooks; see docs/adapters.md.
#   on stop: db-check on the edited migrations (Squawk, plus Supabase's advisors when the local
#            stack is running)

supabase_owns() { case "$1" in */supabase/migrations/*.sql) return 0 ;; esac; return 1; }

supabase_on_edit() { return 0; } # migrations are checked as a whole, before Claude finishes

supabase_on_stop() { # root files...
  local root=$1 out
  shift
  out=$(cd "$root" && bash "$HARNESS_DIR/scripts/db-check.sh" "$@" 2>&1) || fail "database" "$out"
}
