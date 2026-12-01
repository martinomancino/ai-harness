# shellcheck shell=bash
# Adapter: JavaScript and TypeScript (Node). Sourced by the harness hooks; see docs/adapters.md.
#
# Uses only what the project declares in a package.json (from the file's folder up to the repo
# root) and has installed in node_modules, with the project's own config. Holds the line: only
# problems Claude introduces count, never ones the code already had.
#   baseline: before Claude's first edit to a file, its lint errors and whether it was formatted;
#             before the first edit in a TypeScript program, that program's type errors
#   on edit:  Prettier or Biome formats the file, only if it was already formatted (or is new);
#             new lint errors in it go back to Claude
#   on stop:  new type errors anywhere in the program; new lint errors in the changed files; the
#             related tests, run like the project's own test script

node_owns() { case "$1" in *.ts | *.tsx | *.mts | *.cts | *.js | *.jsx | *.mjs | *.cjs) return 0 ;; esac; return 1; }

node_on_baseline() { # file root
  local file=$1 root=$2 base="$HARNESS_BASE/node" name dir
  name=$(name_for "$file")
  mkdir -p "$base/lint" "$base/formatted" "$base/tsc"
  if [ -f "$file" ]; then
    node_lint_issues "$file" "$root" >"$base/lint/$name"
    node_is_formatted "$file" "$root" && : >"$base/formatted/$name"
  else
    : >"$base/formatted/$name" # a new file is all Claude's: format it
  fi
  case "$file" in *.ts | *.tsx | *.mts | *.cts) ;; *) return 0 ;; esac
  dir=$(find_up "$file" "$root" has_file tsconfig.json) || return 0
  [ -f "$base/tsc/$(name_for "$dir")" ] || node_type_errors "$dir" >"$base/tsc/$(name_for "$dir")"
}

node_on_edit() { # file root
  local file=$1 root=$2 base="$HARNESS_BASE/node" dir name
  name=$(name_for "$file")
  if [ -f "$base/formatted/$name" ]; then
    if dir=$(find_up "$file" "$root" node_declares prettier); then
      "$(node_bin "$dir" prettier)" --write --log-level=warn "$file" >/dev/null 2>&1
    elif dir=$(find_up "$file" "$root" node_declares @biomejs/biome); then
      (cd "$dir" && "$(node_bin "$dir" biome)" format --write "$file" >/dev/null 2>&1)
    fi
  fi
  node_new_lint_errors "$file" "$root"
}

node_on_stop() { # root files...
  local root=$1 f out
  shift
  NODE_ROOT=$root # for the per-package steps below, which per_group calls with a package folder
  per_group node_typecheck < <(group "$root" has_file tsconfig.json "$@")
  for f in "$@"; do
    out=$(node_new_lint_errors "$f" "$root") || fail "lint: new errors in $(rel "$root" "$f")" "$out"
  done
  per_group node_related_tests < <(group "$root" node_declares_tests x "$@")
}

# Print the lint errors in a file that weren't there before Claude's first edit; fail if any.
node_new_lint_errors() { # file root
  local file=$1 root=$2 now out
  now=$(mktemp)
  node_lint_issues "$file" "$root" >"$now"
  out=$(new_issues "$HARNESS_BASE/node/lint/$(name_for "$file")" "$now")
  rm -f "$now"
  [ -z "$out" ] || { printf '%s\n' "$out"; return 1; }
}

# A file's lint errors (not warnings) from the project's linter, as "KEY<TAB>DISPLAY" lines.
node_lint_issues() { # file root
  local file=$1 root=$2 spec dir tool bin args=()
  spec=$(node_linter_for "$file" "$root") || return 0
  dir=${spec%%|*} tool=${spec#*|}
  case "$tool" in
    oxlint)
      bin=$(node_bin "$dir" oxlint)
      node_bin "$dir" tsgolint >/dev/null && args+=(--type-aware)
      (cd "$dir" && "$bin" ${args[@]+"${args[@]}"} --format json "$file" 2>/dev/null) |
        jq -r '.diagnostics[]? | select(.severity == "error") | [(.labels[0].span.line // 0), .code, .message] | @tsv' ;;
    eslint)
      (cd "$dir" && "$(node_bin "$dir" eslint)" -f json "$file" 2>/dev/null) |
        jq -r '.[]?.messages[]? | select(.severity == 2) | [(.line // 0), (.ruleId // "eslint"), .message] | @tsv' ;;
    @biomejs/biome)
      (cd "$dir" && "$(node_bin "$dir" biome)" lint --reporter=json "$file" 2>/dev/null) |
        jq -r '.diagnostics[]? | select(.severity == "error") | [(.location.start.line // 0), .category, .message] | @tsv' ;;
  esac | keyed_issues "$file" "$(rel "$root" "$file")"
}

node_is_formatted() { # file root
  local dir
  if dir=$(find_up "$1" "$2" node_declares prettier); then
    "$(node_bin "$dir" prettier)" --check --log-level=silent "$1" >/dev/null 2>&1
  elif dir=$(find_up "$1" "$2" node_declares @biomejs/biome); then
    (cd "$dir" && "$(node_bin "$dir" biome)" format "$1" >/dev/null 2>&1)
  else
    return 1
  fi
}

# A program's type errors as "KEY<TAB>DISPLAY" lines, keyed by file, code and message (not line).
node_type_errors() { # tsconfig-dir
  local tsc
  tsc=$(node_bin "$1" tsc) || return 0
  (cd "$1" && "$tsc" --noEmit --pretty false -p tsconfig.json 2>&1) | node_keyed_type_errors
}
node_keyed_type_errors() { # < tsc output
  awk '/^[^ ].*\([0-9]+,[0-9]+\): error TS[0-9]+:/ {
    file = $0; sub(/\(.*/, "", file)
    rest = $0; sub(/^[^)]*\): error /, "", rest)
    print file "|" rest "\t" $0 }'
}

# Typecheck the whole program (an error can surface far from its cause) and count only errors that
# weren't there before Claude's first edit in it, wherever they are. Without a baseline (the
# pre-edit hook didn't run), fall back to errors located in the changed files.
node_typecheck() { # dir files...
  local dir=$1 tsc out f now new base ts_files=0
  shift
  for f in "$@"; do case "$f" in *.ts | *.tsx | *.mts | *.cts) ts_files=1 ;; esac; done
  [ "$ts_files" -eq 1 ] || return 0
  tsc=$(node_bin "$dir" tsc) || return 0
  out=$(cd "$dir" && "$tsc" --noEmit --pretty false -p tsconfig.json 2>&1) && return 0
  if ! grep -Eq '^[^ ].*\([0-9]+,[0-9]+\): error' <<<"$out"; then
    fail "typecheck ($(rel "$NODE_ROOT" "$dir"))" "$out" # a config-level error, not one in some file
    return 0
  fi
  base="$HARNESS_BASE/node/tsc/$(name_for "$dir")"
  if [ -f "$base" ]; then
    now=$(mktemp)
    node_keyed_type_errors <<<"$out" >"$now"
    new=$(new_issues "$base" "$now")
    rm -f "$now"
  else
    new=""
    for f in "$@"; do new+=$(grep -F -- "$(rel "$dir" "$f")(" <<<"$out")$'\n'; done
    new=${new%$'\n'}
  fi
  [ -z "${new//$'\n'/}" ] || fail "typecheck: new errors ($(rel "$NODE_ROOT" "$dir"))" "$new"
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
