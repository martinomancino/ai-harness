# Adapters: how the gate supports a stack

The hooks don't know any language. They record which files Claude edits, run slop-check, and hand
each edited file to the **adapter** that owns it. An adapter knows one stack: which files it covers,
which of the project's tools to run on them, and which installs to guard.

| Adapter | Covers | On edit | Before Claude finishes |
| --- | --- | --- | --- |
| [`node`](../core/.claude/ai-harness/adapters/node.sh) | `.ts .tsx .mts .cts .js .jsx .mjs .cjs` | Prettier or Biome (if the file was formatted); new errors from Oxlint, ESLint or Biome | new tsc errors anywhere in the program, new lint errors, related tests via the project's own test script |
| [`python`](../core/.claude/ai-harness/adapters/python.sh) | `.py` | ruff format (if the file was formatted); new ruff findings | new ruff findings |
| [`supabase`](../packs/supabase/.claude/ai-harness/adapters/supabase.sh) (Supabase pack) | `supabase/migrations/*.sql` | nothing | Squawk, plus Supabase's advisors when the local stack runs |

Every adapter uses only what the project itself has. The Node adapter uses a tool only when a
`package.json` from the file's folder up to the repo root declares it and it's installed. The Python
adapter uses ruff only when the project configures it. A project with none of these gets slop-check,
the standards and the reviewer.

The Python adapter is deliberately small. It has no type checker yet, and no related tests: pytest
has no built-in way to select the tests for a changed file. Both are good first contributions.

## The interface

An adapter is one Bash file, `adapters/<name>.sh`, sourced by the hooks. `<name>` is letters, digits
and underscores. It defines three functions, and a fourth to hold the line:

```bash
<name>_owns FILE                # succeed if this adapter checks FILE
<name>_on_edit FILE ROOT        # right after Claude edits FILE: format, report. Print problems and
                                # return non-zero to send them straight back to Claude.
<name>_on_stop ROOT FILES...    # before Claude can finish, with every changed file it owns. For
                                # each problem, call:  fail "<label>" "<output>"
<name>_on_baseline FILE ROOT    # optional: before Claude's first edit to FILE this session, record
                                # the problems it already has under "$HARNESS_BASE/<name>/"
```

The gate's rule is "no new problems". An adapter that records a baseline compares against it and
reports only what's new; one that doesn't (the Supabase pack's, for migrations Claude writes fresh)
reports everything. The hooks only pass an adapter files that still differ from their baseline.

`ROOT` is the project root and every `FILE` is an absolute path. `on_stop` runs in the hook's own
shell, so it can call `fail`. It must not exit, and it must return 0 when it has nothing to say.
More than one adapter can own a file. The hooks also give adapters a few helpers (in
[`lib.sh`](../core/.claude/ai-harness/hooks/lib.sh)):

| Helper | What it does |
| --- | --- |
| `find_up FILE ROOT TEST ARGS...` | the nearest folder, from FILE's up to ROOT, for which `TEST FOLDER ARGS...` succeeds |
| `has_file FOLDER NAME` | a ready-made TEST: the folder contains NAME |
| `group ROOT TEST ARG FILES...` and `per_group FN` | run FN once per folder (a monorepo package, say), with that folder's files: `per_group FN < <(group ROOT TEST ARG FILES...)` |
| `rel FOLDER FILE` | FILE's path relative to FOLDER, for readable labels |
| `keyed_issues FILE LABEL` | turn `LINE<TAB>RULE<TAB>MESSAGE` lines (stdin) into problems keyed by rule, message and the code on that line |
| `new_issues BEFORE AFTER` | print the problems in AFTER that BEFORE doesn't have, ignoring line numbers |
| `name_for PATH` | a file name for storing PATH's baseline under `$HARNESS_BASE` |

An adapter can ship `adapters/<name>.settings.json`. The installer merges it into
`~/.claude/settings.json` with the core settings. That's the place for:
- the stack's installs, as `ask` rules (`pip install`, `cargo add`, ...);
- edits to its tool configs, as `ask` rules;
- its package registry, added to `sandbox.network.allowedDomains`.

Packs can ship adapters too, as the Supabase pack does.

## Adding a stack

Take Go as the example.

1. **Write `core/.claude/ai-harness/adapters/go.sh`:**

   ```bash
   # shellcheck shell=bash
   # Adapter: Go. gofmt on edit; go vet and the edited packages' tests before Claude finishes.
   go_owns() { case "$1" in *.go) return 0 ;; esac; return 1; }

   go_on_edit() { # file root
     command -v gofmt >/dev/null || return 0
     gofmt -w "$1" 2>&1
   }

   go_on_stop() { # root files...
     local root=$1
     shift
     command -v go >/dev/null || return 0
     # One run per Go module: files outside any module (no go.mod above them) are left alone.
     per_group go_check < <(group "$root" has_file go.mod "$@")
   }

   go_check() { # module-dir files...
     local dir=$1 pkgs out
     shift
     pkgs=$(for f in "$@"; do printf './%s\n' "$(rel "$dir" "$(dirname "$f")")"; done | sort -u)
     # shellcheck disable=SC2086 # one argument per package
     out=$(cd "$dir" && go vet $pkgs 2>&1 && go test $pkgs 2>&1) || fail "go ($(basename "$dir"))" "$out"
   }
   ```

   Keep to what the project already uses. Here that's `go.mod` and the Go toolchain; an adapter that
   imposes its own config would argue with the projects it runs in.
2. **Optionally write `adapters/go.settings.json`,** for example:

   ```json
   {
     "permissions": { "ask": ["Bash(go get *)", "Bash(go install *)"] },
     "sandbox": { "network": { "allowedDomains": ["proxy.golang.org", "sum.golang.org"] } }
   }
   ```

3. **Teach slop-check the language** in
   [`languages.mjs`](../core/.claude/ai-harness/scripts/languages.mjs): which files are source and
   which are tests (`_test.go`). Universal rules then apply straight away: secrets, TODOs without a
   link, pattern-named abstractions, untested changes. Add habits specific to Go to `RULES.go` in
   `slop-check.mjs` if you have some.
4. **Test it** in `test/run.sh`. The Python adapter's tests show the pattern: a small project with a
   stand-in tool that fails on a known input. Then check:
   - the edit hook sends the problem back (exit 2);
   - the Stop gate blocks with your label;
   - it passes once fixed;
   - it does nothing in a project that doesn't use the stack.
5. **Re-run `./install.sh`.** The new adapter is active in every project that uses the stack, and
   inert everywhere else.
