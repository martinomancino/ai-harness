# shellcheck shell=bash
# Adapter: JavaScript and TypeScript (Node). Sourced by the harness hooks; see docs/adapters.md.
#
# Uses only what the project declares in a package.json (from the file's folder up to the repo
# root) and has installed in node_modules, with the project's own config:
#   on edit: Prettier or Biome formats the file; Oxlint, ESLint or Biome applies safe fixes and
#            reports the rest
#   on stop: tsc on the nearest tsconfig.json (only errors in edited files count); the linter on
#            the edited files; the related tests, run like the project's own test script

node_owns() { case "$1" in *.ts | *.tsx | *.mts | *.cts | *.js | *.jsx | *.mjs | *.cjs) return 0 ;; esac; return 1; }

node_on_edit() { # file root
  local file=$1 root=$2 dir spec
  if dir=$(find_up "$file" "$root" node_declares prettier); then
    "$(node_bin "$dir" prettier)" --write --log-level=warn "$file" >/dev/null 2>&1
  elif dir=$(find_up "$file" "$root" node_declares @biomejs/biome); then
    (cd "$dir" && "$(node_bin "$dir" biome)" format --write "$file" >/dev/null 2>&1)
  fi
  spec=$(node_linter_for "$file" "$root") || return 0
  node_run_linter "${spec%%|*}" "${spec#*|}" yes "$file" 2>&1
}

node_on_stop() { # root files...
  local root=$1 f spec
  shift
  NODE_ROOT=$root # for the per-package steps below, which per_group calls with a package folder
  per_group node_typecheck < <(group "$root" has_file tsconfig.json "$@")
  per_group node_lint < <(for f in "$@"; do spec=$(node_linter_for "$f" "$root") && printf '%s\t%s\n' "$spec" "$f"; done | sort)
  per_group node_related_tests < <(group "$root" node_declares_tests x "$@")
}

# Typecheck with the project's tsc. The whole program is checked (a type error can surface far from
# its cause) but only errors located in the edited files count, so existing errors elsewhere don't
# block. A config-level error with no file location still fails.
node_typecheck() { # dir files...
  local dir=$1 tsc out f mine="" ts_files=0
  shift
  for f in "$@"; do case "$f" in *.ts | *.tsx | *.mts | *.cts) ts_files=1 ;; esac; done
  [ "$ts_files" -eq 1 ] || return 0
  tsc=$(node_bin "$dir" tsc) || return 0
  out=$(cd "$dir" && "$tsc" --noEmit --pretty false -p tsconfig.json 2>&1) && return 0
  for f in "$@"; do mine+=$(grep -F -- "$(rel "$dir" "$f")(" <<<"$out")$'\n'; done
  if [ -n "${mine//$'\n'/}" ]; then
    fail "typecheck ($(rel "$NODE_ROOT" "$dir"))" "$mine"
  elif ! grep -Eq '^[^ ].*\([0-9]+,[0-9]+\): error' <<<"$out"; then
    fail "typecheck ($(rel "$NODE_ROOT" "$dir"))" "$out"
  fi
}

# Lint without fixes (the edit hook already applied them). spec is "folder|tool".
node_lint() { # spec files...
  local spec=$1 out
  shift
  out=$(node_run_linter "${spec%%|*}" "${spec#*|}" no "$@" 2>&1) || fail "lint (${spec#*|})" "$out"
}

node_related_tests() { # dir files...
  local dir=$1 runner spec label cmd out
  shift
  if node_declares "$dir" vitest; then runner=vitest; else runner=jest; fi
  spec=$(node_related_tests_command "$dir" "$runner" "$@")
  [ -n "$spec" ] || return 0 # a test script that isn't a plain jest/vitest command: don't guess
  label=${spec%%$'\n'*} cmd=${spec#*$'\n'}
  out=$(cd "$dir" && PATH="$(node_bins "$dir" "$NODE_ROOT")$PATH" bash -c "$cmd" 2>&1) || fail "tests: $label" "$out"
}

# The project's linter for a JS/TS file, as "dir|tool": oxlint, else eslint, else biome.
node_linter_for() { # file root
  local dir tool
  for tool in oxlint eslint @biomejs/biome; do
    if dir=$(find_up "$1" "$2" node_declares "$tool"); then printf '%s|%s' "$dir" "$tool"; return 0; fi
  done
  return 1
}

# Run the project's linter on files that share one package folder. fix=yes applies safe fixes.
node_run_linter() { # dir tool fix files...
  local dir=$1 tool=$2 fix=$3 bin args=()
  shift 3
  case "$tool" in
    oxlint)
      bin=$(node_bin "$dir" oxlint)
      node_bin "$dir" tsgolint >/dev/null && args+=(--type-aware)
      [ "$fix" = yes ] && args+=(--fix)
      (cd "$dir" && "$bin" ${args[@]+"${args[@]}"} "$@") ;;
    eslint)
      bin=$(node_bin "$dir" eslint)
      [ "$fix" = yes ] && args+=(--fix)
      (cd "$dir" && "$bin" ${args[@]+"${args[@]}"} "$@") ;;
    @biomejs/biome)
      bin=$(node_bin "$dir" biome)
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
NODE_TEST_SCRIPT_RE='^[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|cross-env|npx|pnpm[[:space:]]+exec)[[:space:]]+)*(jest|vitest)([[:space:]]|$)'
node_related_tests_command() { # dir default-runner files...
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
    [[ $script =~ $NODE_TEST_SCRIPT_RE ]] || return 0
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
node_declares_tests() { node_declares "$1" vitest || node_declares "$1" jest; } # dir

node_declares() { # dir tool: package.json in dir lists the tool, and its binary is installed here or above
  [ -f "$1/package.json" ] || return 1
  jq -e --arg n "$2" '((.dependencies // {}) + (.devDependencies // {})) | has($n)' "$1/package.json" >/dev/null 2>&1 || return 1
  node_bin "$1" "$2" >/dev/null
}

# Print the path of an installed node binary, looking in node_modules/.bin from dir upwards.
node_bin() { # dir name
  local dir=$1
  while :; do
    [ -x "$dir/node_modules/.bin/$2" ] && { printf '%s' "$dir/node_modules/.bin/$2"; return 0; }
    [ "$dir" = / ] && return 1
    dir=$(dirname "$dir")
  done
}
