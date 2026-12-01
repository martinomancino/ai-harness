# shellcheck shell=bash
# Adapter: Python. Sourced by the harness hooks; see docs/adapters.md.
#
# Lint only, with ruff, when the project configures it (ruff.toml, .ruff.toml or [tool.ruff] in
# pyproject.toml) and ruff is installed (the project's .venv, else on PATH). Holds the line like
# every adapter: only problems Claude introduces count.
#   baseline: before Claude's first edit to a file, its ruff findings and whether it was formatted
#   on edit:  ruff format, only if the file was already formatted (or is new); new findings go back
#   on stop:  new ruff findings in the changed files
# Not yet: a type checker (mypy, pyright) and related tests (pytest has no built-in way to select
# the tests for a file). Contributions welcome; docs/adapters.md says how.

python_owns() { case "$1" in *.py) return 0 ;; esac; return 1; }

python_on_baseline() { # file root
  local file=$1 root=$2 ruff base="$HARNESS_BASE/python" name
  python_uses_ruff "$root" && ruff=$(python_ruff "$root") || return 0
  name=$(name_for "$file")
  mkdir -p "$base/lint" "$base/formatted"
  if [ -f "$file" ]; then
    python_issues "$file" "$root" "$ruff" >"$base/lint/$name"
    "$ruff" format --check --quiet "$file" >/dev/null 2>&1 && : >"$base/formatted/$name"
  else
    : >"$base/formatted/$name"
  fi
  return 0
}

python_on_edit() { # file root
  local file=$1 root=$2 ruff
  python_uses_ruff "$root" && ruff=$(python_ruff "$root") || return 0
  [ -f "$HARNESS_BASE/python/formatted/$(name_for "$file")" ] && "$ruff" format --quiet "$file" >/dev/null 2>&1
  python_new_issues "$file" "$root" "$ruff"
}

python_on_stop() { # root files...
  local root=$1 ruff f out
  shift
  python_uses_ruff "$root" && ruff=$(python_ruff "$root") || return 0
  for f in "$@"; do
    out=$(python_new_issues "$f" "$root" "$ruff") || fail "lint (ruff): new findings in $(rel "$root" "$f")" "$out"
  done
}

python_new_issues() { # file root ruff
  local now out
  now=$(mktemp)
  python_issues "$1" "$2" "$3" >"$now"
  out=$(new_issues "$HARNESS_BASE/python/lint/$(name_for "$1")" "$now")
  rm -f "$now"
  [ -z "$out" ] || { printf '%s\n' "$out"; return 1; }
}

python_issues() { # file root ruff
  (cd "$2" && "$3" check --output-format json --quiet "$1" 2>/dev/null) |
    jq -r '.[]? | [(.location.row // 0), (.code // "ruff"), .message] | @tsv' |
    keyed_issues "$1" "$(rel "$2" "$1")"
}

python_ruff() { # root
  if [ -x "$1/.venv/bin/ruff" ]; then printf '%s' "$1/.venv/bin/ruff"; else command -v ruff; fi
}
python_uses_ruff() { # root
  [ -f "$1/ruff.toml" ] || [ -f "$1/.ruff.toml" ] || grep -q '^\[tool\.ruff' "$1/pyproject.toml" 2>/dev/null
}
