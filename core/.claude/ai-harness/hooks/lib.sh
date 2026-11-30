# shellcheck shell=bash
# Shared by the harness hooks; sourced, not run. Bash 3.2-compatible (macOS).
#
# The harness lives in ~/.claude and adds nothing to projects. It checks Claude's work with the
# tools each project already has: a tool is used only when the project declares it in a
# package.json (or, for ruff, configures it) and it's installed. Its hooks, scripts, state and
# lessons all live in ~/.claude/ai-harness/.

HARNESS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# Paths are compared in their physical form (symlinks resolved): git reports the top level that way,
# and on macOS /tmp and /var are symlinks, as may be a folder you keep projects in.
physical() { (cd "$(dirname "$1")" 2>/dev/null && printf '%s/%s' "$(pwd -P)" "$(basename "$1")"); } # file

# The project root for a hook call: the git top level of the session's cwd, else the cwd.
project_root() { # input-json
  local cwd
  cwd=$(jq -r '.cwd // empty' <<<"$1" 2>/dev/null)
  [ -n "$cwd" ] || cwd=${CLAUDE_PROJECT_DIR:-$PWD}
  git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || (cd "$cwd" && pwd -P)
}

# Lessons are kept per project, outside the project: ~/.claude/ai-harness/lessons/<name>-<hash>/.
lessons_dir() { # root
  local slug
  slug="$(basename "$1")-$(printf '%s' "$1" | git hash-object --stdin | cut -c1-8)"
  printf '%s/lessons/%s' "$HARNESS_DIR" "$slug"
}

session_file() { # input-json suffix
  local id
  id=$(jq -r '.session_id // "default"' <<<"$1" 2>/dev/null)
  id=${id//[^A-Za-z0-9_-]/_}
  mkdir -p "$HARNESS_DIR/state"
  printf '%s/state/%s.%s' "$HARNESS_DIR" "$id" "$2"
}

# Walk up from a file's folder to the project root; print the first folder where the test passes.
find_up() { # file root test-fn [args...]
  local dir root=$2 fn=$3
  dir=$(cd "$(dirname "$1")" 2>/dev/null && pwd -P) || return 1
  shift 3
  while :; do
    "$fn" "$dir" "$@" && { printf '%s' "$dir"; return 0; }
    [ "$dir" = "$root" ] || [ "$dir" = / ] && return 1
    dir=$(dirname "$dir")
  done
}

declares() { # dir tool: package.json in dir lists the tool, and its binary is installed here or above
  [ -f "$1/package.json" ] || return 1
  jq -e --arg n "$2" '((.dependencies // {}) + (.devDependencies // {})) | has($n)' "$1/package.json" >/dev/null 2>&1 || return 1
  bin_from "$1" "$2" >/dev/null
}
has_file() { [ -f "$1/$2" ]; } # dir name

# Print the path of an installed node binary, looking in node_modules/.bin from dir upwards.
bin_from() { # dir name
  local dir=$1
  while :; do
    [ -x "$dir/node_modules/.bin/$2" ] && { printf '%s' "$dir/node_modules/.bin/$2"; return 0; }
    [ "$dir" = / ] && return 1
    dir=$(dirname "$dir")
  done
}

is_js() { case "$1" in *.ts | *.tsx | *.mts | *.cts | *.js | *.jsx | *.mjs | *.cjs) return 0 ;; esac; return 1; }

ruff_bin() { # root
  if [ -x "$1/.venv/bin/ruff" ]; then printf '%s' "$1/.venv/bin/ruff"; else command -v ruff; fi
}
uses_ruff() { # root
  [ -f "$1/ruff.toml" ] || [ -f "$1/.ruff.toml" ] || grep -q '^\[tool\.ruff' "$1/pyproject.toml" 2>/dev/null
}

# The project's linter for a JS/TS file, as "dir|tool": oxlint, else eslint, else biome.
linter_for() { # file root
  local dir tool
  for tool in oxlint eslint @biomejs/biome; do
    if dir=$(find_up "$1" "$2" declares "$tool"); then printf '%s|%s' "$dir" "$tool"; return 0; fi
  done
  return 1
}

# Run the project's linter on files that share one package folder. fix=yes applies safe fixes.
run_linter() { # dir tool fix files...
  local dir=$1 tool=$2 fix=$3 bin args=()
  shift 3
  case "$tool" in
    oxlint)
      bin=$(bin_from "$dir" oxlint)
      bin_from "$dir" tsgolint >/dev/null && args+=(--type-aware)
      [ "$fix" = yes ] && args+=(--fix)
      (cd "$dir" && "$bin" ${args[@]+"${args[@]}"} "$@") ;;
    eslint)
      bin=$(bin_from "$dir" eslint)
      [ "$fix" = yes ] && args+=(--fix)
      (cd "$dir" && "$bin" ${args[@]+"${args[@]}"} "$@") ;;
    @biomejs/biome)
      bin=$(bin_from "$dir" biome)
      [ "$fix" = yes ] && args+=(--write)
      (cd "$dir" && "$bin" lint ${args[@]+"${args[@]}"} "$@") ;;
  esac
}

# Related tests, run the way the project runs its own fast tests. Uses the package's "test:unit" or
# "test" script when it is a single jest or vitest command, keeping its environment variables and
# flags (TEST_TYPE, NODE_OPTIONS, --runInBand, ...), because those can decide which tests run and
# how. Without such a script it runs the runner directly. Prints "label<newline>command", or
# nothing when the script does something else (turbo, several commands): the caller then skips
# rather than guess at the project's setup.
TEST_SCRIPT_RE='^[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|cross-env|npx|pnpm[[:space:]]+exec)[[:space:]]+)*(jest|vitest)([[:space:]]|$)'
related_tests_command() { # dir default-runner files...
  local dir=$1 runner=$2 script="" name label f files=""
  shift 2
  for f in "$@"; do files+=" $(printf '%q' "$f")"; done
  for name in test:unit test; do
    script=$(jq -r --arg n "$name" '.scripts[$n] // empty' "$dir/package.json" 2>/dev/null)
    [ -n "$script" ] && break
  done
  if [ -z "$script" ]; then
    script=$runner label="$runner"
  else
    case "$script" in *'&&'* | *'||'* | *';'* | *'|'*) return 0 ;; esac
    [[ $script =~ $TEST_SCRIPT_RE ]] || return 0
    runner=${BASH_REMATCH[3]} label="\"$name\" script ($runner)"
  fi
  case "$runner" in
    jest) printf '%s\n%s --ci --passWithNoTests --findRelatedTests%s' "$label" "$script" "$files" ;;
    vitest) printf '%s\n%s%s' "$label" "$(sed -E 's/(^|[[:space:]])vitest([[:space:]]+(run|watch))?([[:space:]]|$)/\1vitest related --run --passWithNoTests --allowOnly=false\4/' <<<"$script")" "$files" ;;
  esac
}

# Every node_modules/.bin from dir up to the root, as a PATH prefix (what `pnpm run` provides).
node_bins() { # dir root
  local dir=$1 path=""
  while :; do
    [ -d "$dir/node_modules/.bin" ] && path+="$dir/node_modules/.bin:"
    [ "$dir" = "$2" ] || [ "$dir" = / ] && break
    dir=$(dirname "$dir")
  done
  printf '%s' "$path"
}
declares_tests() { declares "$1" vitest || declares "$1" jest; } # dir

