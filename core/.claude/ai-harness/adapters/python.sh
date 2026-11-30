# shellcheck shell=bash
# Adapter: Python. Sourced by the harness hooks; see docs/adapters.md.
#
# Lint only, with ruff, when the project configures it (ruff.toml, .ruff.toml or [tool.ruff] in
# pyproject.toml) and ruff is installed (the project's .venv, else on PATH):
#   on edit: ruff format, then ruff check --fix; the rest goes back to Claude
#   on stop: ruff check on the edited files
# Not yet: a type checker (mypy, pyright) and related tests (pytest has no built-in way to select
# the tests for a file). Contributions welcome; docs/adapters.md says how.

python_owns() { case "$1" in *.py) return 0 ;; esac; return 1; }

python_on_edit() { # file root
  local file=$1 root=$2 ruff
  python_uses_ruff "$root" && ruff=$(python_ruff "$root") || return 0
  "$ruff" format --quiet "$file" >/dev/null 2>&1
  (cd "$root" && "$ruff" check --fix --quiet "$file" 2>&1)
}

python_on_stop() { # root files...
  local root=$1 ruff out
  shift
  python_uses_ruff "$root" && ruff=$(python_ruff "$root") || return 0
  out=$(cd "$root" && "$ruff" check --quiet "$@" 2>&1) || fail "lint (ruff)" "$out"
}

python_ruff() { # root
  if [ -x "$1/.venv/bin/ruff" ]; then printf '%s' "$1/.venv/bin/ruff"; else command -v ruff; fi
}
python_uses_ruff() { # root
  [ -f "$1/ruff.toml" ] || [ -f "$1/.ruff.toml" ] || grep -q '^\[tool\.ruff' "$1/pyproject.toml" 2>/dev/null
}
