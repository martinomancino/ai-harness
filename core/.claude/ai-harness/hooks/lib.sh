# shellcheck shell=bash
# Shared by the harness hooks; sourced, not run. Bash 3.2-compatible (macOS).
#
# The harness lives in ~/.claude and adds nothing to projects. The hooks are stack-neutral: what to
# check for a given kind of file comes from the adapters in ~/.claude/ai-harness/adapters/, each of
# which uses only the tools the project itself has. Hooks, scripts, adapters, state and lessons all
# live in ~/.claude/ai-harness/. This file holds what the hooks and adapters share.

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

# The baseline: before Claude's first edit to a file in a session, the pre-edit hook records the
# file's content hash (in state/<session>.orig) and lets each adapter record the problems the file,
# or its whole program, already has (under $HARNESS_BASE/<adapter>/). The gate then counts only
# problems that weren't there before: hold the line.
content_hash() { if [ -f "$1" ]; then git hash-object "$1"; else echo none; fi; } # file
name_for() { printf '%s' "$1" | git hash-object --stdin; }                         # path -> file name

# Problems in AFTER that BEFORE didn't have. Each line is "KEY<TAB>DISPLAY"; KEY identifies a
# problem without its line number (rule, message, the code on that line), so code moving up or down
# doesn't make old problems look new. Each BEFORE occurrence cancels one AFTER occurrence; the
# DISPLAY of what's left is printed. A missing BEFORE means everything is new.
new_issues() { # before-file after-file
  local before=$1
  [ -f "$before" ] || before=/dev/null
  awk 'FILENAME == ARGV[1] { k = $0; sub(/\t.*/, "", k); seen[k]++; next }
       { k = $0; sub(/\t.*/, "", k); d = $0; sub(/^[^\t]*\t/, "", d)
         if (seen[k] > 0) seen[k]--; else print d }' "$before" "$2"
}

# Turn "LINE<TAB>RULE<TAB>MESSAGE" problems for one file into "KEY<TAB>DISPLAY" lines, keyed by
# rule, message and the trimmed code on that line.
keyed_issues() { # file label
  awk -F'\t' -v label="$2" 'FILENAME == ARGV[1] { src[FNR] = $0; next }
    { code = src[$1]; gsub(/^[ \t]+|[ \t]+$/, "", code)
      print $2 "|" $3 "|" code "\t" label ":" $1 "  " $3 "  (" $2 ")" }' "$1" -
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

has_file() { [ -f "$1/$2" ]; } # dir name

rel() { printf '%s' "${2#"$1"/}"; } # dir file -> path relative to dir

# Group files by the folder a tool runs from: prints "dir<TAB>file" lines, sorted.
group() { # root test-fn arg files...
  local root=$1 fn=$2 arg=$3 f dir
  shift 3
  for f in "$@"; do dir=$(find_up "$f" "$root" "$fn" "$arg") && printf '%s\t%s\n' "$dir" "$f"; done | sort
}
# Run a command once per group, in this shell (so it can call fail): cmd is called as cmd dir files...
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

# Load every adapter. An adapter is adapters/<name>.sh defining <name>_owns, <name>_on_edit and
# <name>_on_stop (see docs/adapters.md). Names are letters, digits and underscores.
ADAPTERS=()
for adapter in "$HARNESS_DIR"/adapters/*.sh; do
  [ -f "$adapter" ] || continue
  # shellcheck source=/dev/null
  . "$adapter"
  ADAPTERS+=("$(basename "$adapter" .sh)")
done
unset adapter
