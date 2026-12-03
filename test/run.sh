#!/usr/bin/env bash
# Self-test for the harness. Installs it into a throwaway home, then runs its hooks against a small
# TypeScript project (test/fixture) and checks they pass clean work, block sloppy work, use only the
# project's own tools, and write nothing into the project.
#
#   test/run.sh           installer, settings merge, lesson capture, slop-check (fast, no npm install)
#   test/run.sh --gates   also installs the fixture's dev dependencies and runs the real gate
#
# Needs git, node, jq, perl; --gates also needs pnpm and network access. Bash 3.2-compatible.
set -uo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
gates=false
[ "${1:-}" = "--gates" ] && gates=true
# Work through a symlink, as macOS does for /tmp and as a symlinked projects folder would: the hooks
# must compare paths in their physical form.
work_real=$(mktemp -d)
ln -s "$work_real" "$work_real.link"
work="$work_real.link"
trap 'rm -rf "$work_real" "$work_real.link"' EXIT
real_home=$HOME
export HOME="$work/home" XDG_CONFIG_HOME="$work/home/.config"
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR
claude="$HOME/.claude" tools="$HOME/.claude/ai-harness"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

passed=0 failed=0
ok() { passed=$((passed + 1)); printf '  ok   %s\n' "$1"; }
fail() { failed=$((failed + 1)); printf '  FAIL %s\n' "$1"; return 1; }
show() { printf '%s\n' "$1" | tail -n 15 | sed 's/^/       | /'; } # context for a failure in CI logs
check() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else fail "$name"; fi; }
has() { grep -q -- "$2" <<<"$1"; }

new_project() { # dir -> fresh git repo holding the fixture
  rm -rf "$1"
  cp -R "$here/test/fixture" "$1"
  git -C "$1" init -q -b main
  git -C "$1" add -A
  git -C "$1" commit -qm fixture
}
# Hook input as Claude Code sends it.
event() { # session cwd [file]
  jq -n --arg s "$1" --arg c "$2" --arg f "${3:-}" '{session_id: $s, cwd: $c, stop_hook_active: false, tool_input: {file_path: $f}}'
}
# Claude Code runs pre-edit before an edit lands and post-edit after it; tests do the same.
pre_hook() { event "$1" "$2" "$3" | "$tools/hooks/pre-edit.sh"; }   # session cwd file
edit_hook() { event "$1" "$2" "$3" | "$tools/hooks/post-edit.sh"; } # session cwd file
stop_hook() { event "$1" "$2" | "$tools/hooks/stop-verify.sh"; }   # session cwd

echo "install"
mkdir -p "$claude/skills/my-skill" "$claude/rules"
echo own >"$claude/skills/my-skill/SKILL.md"
echo own >"$claude/rules/personal.md"
cat >"$claude/settings.json" <<'EOF'
{
  "model": "opus",
  "permissions": { "allow": ["Bash(ls *)", "Bash(pnpm test *)"] },
  "hooks": { "Stop": [{ "hooks": [{ "type": "command", "command": "my-own-hook.sh" }] }] }
}
EOF
cp "$claude/settings.json" "$work/settings.original.json"
out=$("$here/install.sh" supabase react 2>&1)
check "installs the skills, next to your own" test "$(ls "$claude/skills" | wc -l | tr -d ' ')" -eq 27
check "installs both agents and the standards" test -f "$claude/agents/executor.md" -a -f "$claude/agents/deep-reviewer.md" -a -f "$claude/rules/standards.md"
check "leaves your own skill and rule alone" test -f "$claude/skills/my-skill/SKILL.md" -a -f "$claude/rules/personal.md"
check "every vendored skill carries a licence" bash -c 'for d in "$0"/skills/*/; do case "$d" in *my-skill/|*deep-review/|*harness-tune/|*build-review/|*build-plan/|*ship/) continue;; esac; ls "$d" | grep -Eqi "^(licen[cs]e|notice)" || exit 1; done' "$claude"
check "installs the reviewer personas with their licence, react lenses only with the pack" bash -c 'for f in security-auditor test-engineer web-performance-auditor accessibility-auditor; do [ -f "$0/personas/$f.md" ] && [ -f "$0/personas/$f.LICENSE" ] || exit 1; done' "$tools"
check "no two skills compete for the same requests" node "$here/scripts/skill-overlap.mjs" "$claude/skills" --max 0.2 --allow "$here/scripts/skill-overlap.allow"
check "no @HARNESS@ placeholder is left anywhere" bash -c '! grep -rq "@HARNESS@" "$0"' "$claude"
check "executor's gate points at the installed hook" grep -qF "$tools/hooks/stop-verify.sh" "$claude/agents/executor.md"
check "hooks and scripts are executable" test -x "$tools/hooks/stop-verify.sh" -a -x "$tools/scripts/mutate.sh" -a -x "$tools/scripts/db-check.sh"
check "records where it was installed from" test "$(cat "$tools/source")" = "$here"
check "installs the adapters, not their settings fragments" bash -c '[ -f "$0/adapters/node.sh" ] && [ -f "$0/adapters/python.sh" ] && [ -f "$0/adapters/supabase.sh" ] && ! ls "$0"/adapters/*.json >/dev/null 2>&1' "$tools"
check "backs up your settings once" cmp -s "$work/settings.original.json" "$claude/settings.json.before-ai-harness"

echo "settings merge"
s="$claude/settings.json"
check "keeps your own settings" bash -c 'jq -e ".model == \"opus\" and (.permissions.allow | index(\"Bash(ls *)\"))" "$0"' "$s"
check "keeps your own hooks" bash -c 'jq -e "[.hooks.Stop[].hooks[].command] | index(\"my-own-hook.sh\")" "$0"' "$s"
check "adds the harness gate" bash -c 'jq -e --arg c "\"$1/hooks/stop-verify.sh\"" "[.hooks.Stop[].hooks[].command] | index(\$c)" "$0"' "$s" "$tools"
check "adds every harness hook event" bash -c 'jq -e "[\"PostToolUse\",\"Stop\",\"UserPromptSubmit\",\"SubagentStop\",\"SessionStart\"] - (.hooks | keys) == []" "$0"' "$s"
check "doesn't duplicate a rule you already had" test "$(jq '[.permissions.allow[] | select(. == "Bash(pnpm test *)")] | length' "$s")" -eq 1
before=$(cat "$s")
out=$("$here/install.sh" supabase react 2>&1)
check "re-run reports nothing to do" has "$out" "Everything already up to date"
check "re-run leaves settings byte-identical" test "$before" = "$(cat "$s")"
"$here/install.sh" react >/dev/null 2>&1
check "dropping a pack removes its rule, script and skills" test ! -e "$claude/rules/supabase.md" -a ! -e "$tools/scripts/db-check.sh" -a ! -d "$claude/skills/supabase"
check "and its adapter and settings" bash -c '[ ! -e "$0/adapters/supabase.sh" ] && ! grep -q "supabase db push" "$1"' "$tools" "$claude/settings.json"
"$here/install.sh" supabase react >/dev/null 2>&1
echo '{ broken' >"$work/bad.json"
out=$(CLAUDE_CONFIG_DIR="$work/badhome" bash -c 'mkdir -p "$CLAUDE_CONFIG_DIR" && cp "$1" "$CLAUDE_CONFIG_DIR/settings.json" && "$2/install.sh"' _ "$work/bad.json" "$here" 2>&1); status=$?
check "refuses to touch an invalid settings.json" bash -c '[ "$0" -ne 0 ] && grep -q "not valid JSON" <<<"$1" && cmp -s "$2" "$3"' "$status" "$out" "$work/bad.json" "$work/badhome/settings.json"

# A pnpm that's on PATH but crashes (a Corepack shim with a missing download) mustn't stop the install.
mkdir -p "$work/brokenbin"
printf '#!/bin/sh\necho "Error: Cannot find module pnpm.cjs" >&2\nexit 1\n' >"$work/brokenbin/pnpm"
chmod +x "$work/brokenbin/pnpm"
out=$(CLAUDE_CONFIG_DIR="$work/brokenhome" PATH="$work/brokenbin:$PATH" "$here/install.sh" 2>&1); status=$?
check "a broken pnpm doesn't stop the install" bash -c '[ "$0" -eq 0 ] && [ -f "$1/rules/standards.md" ]' "$status" "$work/brokenhome"
check "and it says the cooldown was skipped" has "$out" "pnpm is on your PATH but doesn't run"
out=$(CLAUDE_CONFIG_DIR="$work/brokenhome" PATH="$work/brokenbin:$PATH" "$here/install.sh" --uninstall 2>&1); status=$?
check "uninstall works with a broken pnpm too" test "$status" -eq 0

# Missing tools are all reported at once, with the command to install them.
mkdir -p "$work/minbin"
for t in dirname git perl; do ln -s "$(command -v "$t")" "$work/minbin/$t"; done
out=$(PATH="$work/minbin" "$BASH" "$here/install.sh" 2>&1); status=$?
check "lists every missing tool with install commands" bash -c '[ "$0" -eq 1 ] && grep -q "missing node jq" <<<"$1" && grep -q "brew install node jq" <<<"$1" && grep -q "apt install nodejs jq" <<<"$1"' "$status" "$out"
mkdir -p "$work/oldnode"
printf '#!/bin/sh\ncase "$1" in -p) echo 16 ;; *) echo v16.20.0 ;; esac\n' >"$work/oldnode/node"
chmod +x "$work/oldnode/node"
out=$(CLAUDE_CONFIG_DIR="$work/oldnodehome" PATH="$work/oldnode:$PATH" "$here/install.sh" 2>&1); status=$?
check "refuses Node older than 18" bash -c '[ "$0" -eq 1 ] && grep -q "Node 18 or later is required (found v16.20.0)" <<<"$1" && [ ! -e "$2" ]' "$status" "$out" "$work/oldnodehome/settings.json"

echo "permissions and supply chain"
for rule in "Bash(npm *)" "Bash(npx *)" "Bash(pnpm add *)" "Bash(pnpm dlx *)" "Bash(git push *)" "Bash(codex exec *)" "Edit(package.json)" "Edit(/$tools/**)"; do
  check "asks before $rule" bash -c 'jq -e --arg r "$1" ".permissions.ask | index(\$r)" "$0" >/dev/null' "$s" "$rule"
done
for rule in "Read(.env)" "Bash(git commit --no-verify*)" "Bash(git push --force *)"; do
  check "denies $rule" bash -c 'jq -e --arg r "$1" ".permissions.deny | index(\$r)" "$0" >/dev/null' "$s" "$rule"
done
check "sandbox egress is the installed adapters' registries only" test "$(jq -c '.sandbox.network.allowedDomains' "$s")" = '["registry.npmjs.org","pypi.org","files.pythonhosted.org"]'
if command -v pnpm >/dev/null; then
  check "sets pnpm's 7-day cooldown machine-wide" test "$(pnpm config get minimumReleaseAge)" = 10080
fi

echo "agent and skill definitions"
check "every agent and skill has valid frontmatter with name and description" node -e '
  const fs = require("fs"), path = require("path");
  for (const f of process.argv.slice(1)) {
    const m = /^---\n([\s\S]*?)\n---\n/.exec(fs.readFileSync(f, "utf8"));
    if (!m) throw new Error(`no frontmatter: ${f}`);
    const name = /^name:\s*(\S+)/m.exec(m[1])?.[1];
    if (!name || !/^description:\s*\S/m.test(m[1])) throw new Error(`missing name/description: ${f}`);
    const expected = path.basename(f) === "SKILL.md" ? path.basename(path.dirname(f)) : path.basename(f, ".md");
    if (name !== expected) throw new Error(`name ${name} != ${expected}: ${f}`);
  }' "$claude"/agents/*.md "$claude"/skills/{deep-review,build-review,build-plan,ship,harness-tune}/SKILL.md
check "executor cannot spawn further agents" bash -c 'grep -E "^tools:" "$0" | grep -vq "Agent"' "$claude/agents/executor.md"
check "critic stays read-only" grep -Eq "^disallowedTools:.*Edit.*Write" "$claude/agents/deep-reviewer.md"
check "build-review writes the tests first, as expected failures" bash -c 'grep -q "phase: tests" "$0" && grep -q "test.fails" "$0" && grep -q "phase: tests" "$1"' "$claude/skills/build-review/SKILL.md" "$claude/agents/executor.md"
check "build-review feeds surviving mutants to the critic" grep -q "$tools/scripts/mutate.sh" "$claude/skills/build-review/SKILL.md"
check "the Codex critic runs read-only" grep -q "codex exec --sandbox read-only" "$claude/skills/build-review/SKILL.md"
check "/ship runs its specialist lenses inside the read-only reviewer" bash -c 'grep -q "deep-reviewer" "$0" && grep -qF "$1/personas/" "$0"' "$claude/skills/ship/SKILL.md" "$tools"
check "/build-plan reuses build-review's loop and keeps its state through lessons.sh" bash -c 'grep -qF "$1/../skills/build-review/SKILL.md" "$0" && grep -qF "$1/scripts/lessons.sh plan" "$0"' "$claude/skills/build-plan/SKILL.md" "$tools"
skills="$work/overlap"
mkdir -p "$skills/a" "$skills/b" "$skills/c"
printf -- '---\nname: a\ndescription: Review pull requests for correctness and security before merge.\n---\n' >"$skills/a/SKILL.md"
printf -- '---\nname: b\ndescription: |\n  Review pull requests for security and correctness before you merge.\n---\n' >"$skills/b/SKILL.md"
printf -- '---\nname: c\ndescription: Review pull requests for correctness and security.\ndisable-model-invocation: true\n---\n' >"$skills/c/SKILL.md"
out=$(node "$here/scripts/skill-overlap.mjs" "$skills" --max 0.5); status=$?
check "overlap check fails on two skills competing for the same words" bash -c '[ "$0" -eq 1 ] && grep -q "a / b  <- competes" <<<"$1"' "$status" "$out"
check "overlap check ignores skills only the user can invoke" bash -c '! grep -q " c$\| c \| / c" <<<"$0" && grep -q "^2 skills" <<<"$0"' "$out"

echo "learning loop"
p="$work/project"
new_project "$p"
prompt() { jq -n --arg p "$1" --arg c "$p/src" '{prompt: $p, cwd: $c}' | "$tools/hooks/capture-lesson.sh"; }
prompt "Don't wrap every call in try/catch, I told you before"
prompt "Thanks, looks good"
prompt "/deep-review"
prompt "Why did you add a factory here?
It has one implementation."
lessons=$(cd "$p" && bash "$tools/scripts/lessons.sh" path)
check "lessons live in ~/.claude, keyed by project" bash -c 'case "$0" in "$1"/lessons/project-*) [ "$(cat "$0/project")" = "$(cd "$2" && pwd -P)" ];; *) exit 1;; esac' "$lessons" "$tools" "$p"
check "captures a correction" grep -q "try/catch" "$lessons/inbox.md"
check "ignores a non-correction and slash commands" test "$(grep -c '^- ' "$lessons/inbox.md")" -eq 2
check "multi-line prompt is stored on one line" grep -q "factory here? It has one" "$lessons/inbox.md"
jq -n --arg c "$p" '{agent_type: "deep-reviewer", cwd: $c, last_assistant_message: "**Verdict:** rethink"}' | "$tools/hooks/capture-review.sh"
jq -n --arg c "$p" '{agent_type: "Explore", cwd: $c, last_assistant_message: "found files"}' | "$tools/hooks/capture-review.sh"
check "captures deep-review findings with a commit" bash -c 'grep -q "Verdict:\*\* rethink" "$0" && grep -Eq "^## .* · [0-9a-f]+" "$0"' "$lessons/reviews.md"
check "ignores other subagents" bash -c '! grep -q "found files" "$0"' "$lessons/reviews.md"
check "the reviewer can read its earlier reviews" bash -c 'cd "$0" && bash "$1/scripts/lessons.sh" reviews | grep -q rethink' "$p" "$tools"
plan=$(cd "$p" && bash "$tools/scripts/lessons.sh" plan)
check "a /build-plan state file is kept outside the project, one per branch" bash -c 'case "$0" in "$1"/plans/main.md) ;; *) exit 1;; esac; git -C "$2" checkout -qb feat/x && cd "$2" && [ "$(bash "$3/scripts/lessons.sh" plan)" = "$1/plans/feat-x.md" ] && git -C "$2" checkout -q main && [ -z "$(git -C "$2" status --porcelain)" ]' "$plan" "$lessons" "$p" "$tools"
remind() { jq -n --arg c "$p" '{cwd: $c}' | "$tools/hooks/lessons-reminder.sh"; }
check "reminder stays silent below 5 lessons" test -z "$(remind)"
for i in 1 2; do prompt "never use barrel files ($i)"; done
check "reminder speaks at 5 lessons" has "$(remind)" "5 unprocessed lessons"
check "another project's lessons are kept apart" bash -c 'mkdir -p "$0/other" && git -C "$0/other" init -q && jq -n --arg c "$0/other" "{prompt: \"stop doing that\", cwd: \$c}" | "$1/hooks/capture-lesson.sh" && [ "$(ls "$1/lessons" | wc -l | tr -d " ")" -eq 2 ]' "$work" "$tools"

echo "slop-check"
slop="$tools/scripts/slop-check.mjs"
check "clean tree passes" bash -c 'cd "$0" && node "$1" --quiet' "$p" "$slop"
mkdir -p "$work/nogit"
check "outside a git repo it exits cleanly" bash -c 'cd "$0" && node "$1" --quiet' "$work/nogit" "$slop"
cat >"$p/src/services/reportManager.ts" <<'EOF'
export class ReportManager {
  run(): number {
    // eslint-disable-next-line no-console
    return 1;
  }
}
EOF
cat >"$p/src/services/reportManager.test.ts" <<'EOF'
import { it } from "vitest";
it.only("runs", () => {});
it.skip("later", () => {});
it.fails("not built yet", () => {});
EOF
out=$(cd "$p" && node "$slop" 2>&1); status=$?
check "sloppy change fails" test "$status" -eq 1
check "catches .only" has "$out" "focused test"
check "catches .skip" has "$out" "test disabled"
check "catches eslint-disable without a reason" has "$out" "without \`-- reason\`"
check "warns on a pattern-named class" has "$out" "pattern-name abstraction"
check "warns on a leftover expected-failure test" has "$out" "expected-failure test (.fails)"
check "--report never fails" bash -c 'cd "$0" && node "$1" --report' "$p" "$slop"
check "paths limit the check to those files" bash -c 'cd "$0" && node "$1" --quiet src/services/stories.ts' "$p" "$slop"
rm "$p/src/services/reportManager.ts" "$p/src/services/reportManager.test.ts"

mkdir -p "$p/app"
cat >"$p/app/orders.py" <<'EOF'
import os  # noqa
total = compute()  # type: ignore
fine = 1  # noqa: E501 long URL in a fixture
# TODO tidy this up
EOF
cat >"$p/app/test_orders.py" <<'EOF'
import pytest
@pytest.mark.skip(reason="later")
def test_total(): ...
@pytest.mark.skipif(True, reason="platform")
def test_other(): ...
EOF
out=$(cd "$p" && node "$slop" 2>&1); status=$?
check "python: a sloppy change fails" test "$status" -eq 1
check "python: catches a blanket # noqa" has "$out" "app/orders.py:1  blanket \`# noqa\`"
check "python: catches a blanket # type: ignore" has "$out" "app/orders.py:2  blanket \`# type: ignore\`"
check "python: allows # noqa with a rule code" bash -c '! grep -q "orders.py:3" <<<"$0"' "$out"
check "python: catches a skipped test, not skipif" bash -c 'grep -q "test_orders.py:2  test disabled (pytest skip)" <<<"$0" && ! grep -q "test_orders.py:4" <<<"$0"' "$out"
check "universal rules apply to python too" has "$out" "app/orders.py:4  TODO without an issue link"
rm -rf "$p/app"

# Fake credentials are assembled at runtime so no key-shaped string lives in this repo.
node -e '
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const jwt = (role) => [b64({ alg: "HS256", typ: "JWT" }), b64({ iss: "supabase", role }), "s".repeat(43)].join(".");
  const fs = require("fs");
  fs.writeFileSync(process.argv[1] + "/src/lib-config.ts", [
    `export const anthropic = "${"sk-" + "ant-api03-" + "A".repeat(40)}";`,
    `export const anon = "${jwt("anon")}";`,
    `export const service = "${jwt("service_role")}";`,
    `export const fake = "${"sk_" + "live_" + "0".repeat(24)}"; // slop-check: allow-secret`,
  ].join("\n") + "\n");
  fs.writeFileSync(process.argv[1] + "/NOTES.md", "aws " + "AK" + "IA" + "Z".repeat(16) + "\n");
  fs.writeFileSync(process.argv[1] + "/.env.local", "X=1\n");
' "$p"
git -C "$p" add -f .env.local
out=$(cd "$p" && node "$slop" 2>&1); status=$?
check "a committed key fails the check" test "$status" -eq 1
check "catches an Anthropic key in code" has "$out" "lib-config.ts:1  possible Anthropic API key"
check "catches a Supabase service-role JWT" has "$out" "lib-config.ts:3  possible Supabase service-role JWT"
check "lets the public anon key through" bash -c '! grep -q "lib-config.ts:2" <<<"$0"' "$out"
check "allow-secret marker downgrades to a warning" has "$out" "marked as allowed"
check "scans docs too, not just code" has "$out" "NOTES.md:1  possible AWS access key"
check "flags a committed env file" has "$out" ".env.local  env file in the change"
check "never prints the secret itself" bash -c '! grep -Eq "A{20}|Z{16}" <<<"$0"' "$out"
git -C "$p" rm -q --cached .env.local
rm "$p/src/lib-config.ts" "$p/NOTES.md" "$p/.env.local"

echo "probe"
probe="$tools/scripts/probe.mjs"
printf 'export const ids = (x?: string[]) => x ?? [];\n' >"$p/src/services/ids.ts"
git -C "$p" add -A && git -C "$p" commit -qm "add ids"
planted=$(git -C "$p" rev-parse --short=8 HEAD)
printf 'it("lists", () => { const y = z ?? []; });\n' >"$p/src/services/ids.test.ts"
git -C "$p" add -A && git -C "$p" commit -qm "add ids test"
printf 'const v = maybe ?? [];\n' >"$work/bad.ts"
printf 'const v = maybe ?? defaultIds;\n' >"$work/good.ts"
out=$(cd "$p" && node "$probe" --pattern '\?\? \[\]' --bad "$work/bad.ts" --good "$work/good.ts" 2>&1); status=$?
check "probe: the rule catches the recorded case and spares the near-miss" bash -c '[ "$0" -eq 0 ] && grep -q "1/1 bad flagged, 0/1 good flagged" <<<"$1"' "$status" "$out"
check "probe: lists where it would have fired in history" has "$out" "$planted  src/services/ids.ts:1"
check "probe: source scope leaves tests out" bash -c '! grep -q "ids.test.ts" <<<"$0"' "$out"
out=$(cd "$p" && node "$probe" --pattern '\?\? \[\]' --scope test 2>&1)
check "probe: test scope looks at tests only" bash -c 'grep -q "ids.test.ts" <<<"$0" && ! grep -q "ids.ts:" <<<"$0"' "$out"
out=$(cd "$p" && node "$probe" --pattern 'maybe \?\? \[\]' --bad "$work/bad.ts" --good "$work/bad.ts" 2>&1); status=$?
check "probe: fails when the rule flags a good example" bash -c '[ "$0" -eq 1 ] && grep -q "WRONGLY FLAGGED" <<<"$1"' "$status" "$out"
out=$(cd "$p" && node "$probe" --pattern 'nothing-matches' --bad "$work/bad.ts" 2>&1); status=$?
check "probe: fails when the rule misses a recorded case" bash -c '[ "$0" -eq 1 ] && grep -q "MISSED" <<<"$1"' "$status" "$out"
out=$(cd "$p" && node "$probe" --command '! grep -n "?? \[\]" $PROBE_FILES' --commits 5 2>&1)
check "probe: runs any command over past commits" bash -c 'grep -q "$1  src/services/ids.ts" <<<"$0" && grep -q "flagged 1 commits" <<<"$0"' "$out" "$planted"
out=$(cd "$p" && GITHUB_ACTIONS=true node "$probe" --command 'echo "Found 0 warnings and 0 errors."' --commits 5 2>&1)
check "probe: output alone isn't a hit (linters print summaries)" has "$out" "flagged 0 commits"
check "probe: leaves no scratch worktree and a clean tree" bash -c '[ "$(git -C "$0" worktree list | wc -l | tr -d " ")" -eq 1 ] && [ -z "$(git -C "$0" status --porcelain)" ]' "$p"
check "probe: rejects ambiguous arguments" bash -c 'cd "$0" && node "$1" --pattern x --command y; [ $? -eq 2 ]' "$p" "$probe"
check "harness-tune probes before proposing" bash -c 'grep -q "Probe each candidate check" "$0" && grep -q "$1" "$0"' "$claude/skills/harness-tune/SKILL.md" "$probe"

echo "hooks without project tools"
bare="$work/bare"
mkdir -p "$bare"
echo "print('hi')" >"$bare/app.py"
check "edit hook is a no-op where the project has no tools" bash -c 'event() { jq -n --arg f "$1/app.py" --arg c "$1" "{session_id: \"bare\", cwd: \$c, tool_input: {file_path: \$f}}"; }; event "$0" | "$1/hooks/post-edit.sh"' "$bare" "$tools"
check "stop gate passes outside git with nothing to run" bash -c 'jq -n --arg c "$0" "{session_id: \"bare\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$bare" "$tools"
check "stop gate does nothing when Claude edited nothing" bash -c 'jq -n --arg c "$0" "{session_id: \"fresh\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$p" "$tools"
# Related tests run the way the project's own test script does. A fake runner records how it was called.
fake="$work/fakejest"
mkdir -p "$fake/src" "$fake/node_modules/.bin"
echo 'export const a = 1;' >"$fake/src/a.ts"
for runner in jest vitest; do
  printf '#!/bin/sh\n{ echo "runner=%s"; echo "TEST_TYPE=${TEST_TYPE:-}"; echo "NODE_OPTIONS=${NODE_OPTIONS:-}"; echo "args=$*"; } >"%s/calls.log"\nexit ${FAKE_FAIL:-0}\n' "$runner" "$fake" >"$fake/node_modules/.bin/$runner"
  chmod +x "$fake/node_modules/.bin/$runner"
done
gate_with_scripts() { # devDependency scripts-json: a fresh session that edited src/a.ts
  jq -n --arg d "$1" --argjson s "$2" '{name: "fake", devDependencies: {($d): "1"}, scripts: $s}' >"$fake/package.json"
  rm -f "$fake/calls.log"
  session="fake-$RANDOM$RANDOM"
  pre_hook "$session" "$fake" "$fake/src/a.ts"
  echo "// $session" >>"$fake/src/a.ts"
  edit_hook "$session" "$fake" "$fake/src/a.ts" >/dev/null 2>&1
}
run_gate() { out=$(event "$session" "$fake" | FAKE_FAIL=${1:-0} "$tools/hooks/stop-verify.sh" 2>&1); status=$?; } # [fail]
gate_with_scripts jest '{"test": "jest", "test:unit": "TEST_TYPE=unit NODE_OPTIONS=--experimental-vm-modules jest --runInBand --forceExit", "test:integration": "TEST_TYPE=integration jest"}'
run_gate
check "tests run like the project's test:unit script (its env and flags)" bash -c 'grep -qx "TEST_TYPE=unit" "$0" && grep -qx "NODE_OPTIONS=--experimental-vm-modules" "$0" && grep -q "^args=--runInBand --forceExit --ci --passWithNoTests --findRelatedTests .*/src/a.ts$" "$0"' "$fake/calls.log"
gate_with_scripts jest '{"test:unit": "TEST_TYPE=unit jest"}'
run_gate 1
check "a failure names the script it ran" bash -c '[ "$0" -eq 2 ] && grep -q "## tests: \"test:unit\" script (jest)" <<<"$1"' "$status" "$out"
gate_with_scripts jest '{"test": "turbo run test"}'
run_gate 1
check "a test script that isn't plain jest/vitest is skipped, not guessed" bash -c '[ "$0" -eq 0 ] && [ ! -f "$1" ]' "$status" "$fake/calls.log"
gate_with_scripts jest '{}'
run_gate
check "without a test script the runner is called directly" bash -c 'grep -qx "TEST_TYPE=" "$0" && grep -q "^args=--ci --passWithNoTests --findRelatedTests " "$0"' "$fake/calls.log"
gate_with_scripts vitest '{"test": "vitest run --coverage"}'
run_gate
check "a vitest script becomes vitest related, keeping its flags" bash -c 'grep -qx "runner=vitest" "$0" && grep -q "^args=related --run --passWithNoTests --allowOnly=false --coverage .*/src/a.ts$" "$0"' "$fake/calls.log"
rm -f "$fake/calls.log"

# Any adapter dropped into adapters/ is used: this one owns *.demo files and rejects the word "bad".
cat >"$tools/adapters/demo.sh" <<'EOF'
demo_owns() { case "$1" in *.demo) return 0 ;; esac; return 1; }
demo_on_edit() { ! grep -q bad "$1" || { echo "demo: bad word in $1"; return 1; }; }
demo_on_stop() { local root=$1 f; shift; for f in "$@"; do grep -q bad "$f" && fail "demo" "bad word in $f"; done; return 0; }
EOF
pre_hook demo1 "$fake" "$fake/x.demo"
echo "bad" >"$fake/x.demo"
out=$(edit_hook demo1 "$fake" "$fake/x.demo" 2>&1); status=$?
check "a new adapter's edit check sends problems back (exit 2)" bash -c '[ "$0" -eq 2 ] && grep -q "New problems in .*x.demo (demo)" <<<"$1" && grep -q "demo: bad word" <<<"$1"' "$status" "$out"
out=$(stop_hook demo1 "$fake" 2>&1); status=$?
check "and its stop check blocks Claude from finishing" bash -c '[ "$0" -eq 2 ] && grep -q "## demo" <<<"$1"' "$status" "$out"
echo "good" >"$fake/x.demo"
check "and lets it finish once fixed" bash -c 'jq -n --arg c "$0" "{session_id: \"demo1\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$fake" "$tools"
rm -f "$tools/adapters/demo.sh" "$fake/x.demo"

# Python adapter, with a stand-in ruff in the project's .venv that rejects the word "bad".
py="$work/pyproj"
mkdir -p "$py/.venv/bin"
echo "[lint]" >"$py/ruff.toml"
printf '#!/bin/sh\n[ "$1" = format ] && exit 0\nfor f; do case "$f" in -* | check | json) ;; *) grep -q bad "$f" && { echo "[{\\"code\\": \\"F821\\", \\"message\\": \\"undefined name bad\\", \\"location\\": {\\"row\\": 1, \\"column\\": 5}}]"; exit 1; } ;; esac; done; echo "[]"\n' >"$py/.venv/bin/ruff"
chmod +x "$py/.venv/bin/ruff"
pre_hook py1 "$py" "$py/app.py"
echo "x = bad" >"$py/app.py"
out=$(edit_hook py1 "$py" "$py/app.py" 2>&1); status=$?
check "python adapter: ruff's findings go straight back (exit 2)" bash -c '[ "$0" -eq 2 ] && grep -q "F821" <<<"$1"' "$status" "$out"
out=$(stop_hook py1 "$py" 2>&1); status=$?
check "python adapter: the stop gate blocks on ruff" bash -c '[ "$0" -eq 2 ] && grep -q "## lint (ruff): new findings in app.py" <<<"$1"' "$status" "$out"
rm "$py/ruff.toml"
echo "x = 1" >"$py/other.py"
check "python adapter: does nothing where ruff isn't configured" bash -c 'event() { jq -n --arg f "$1/other.py" --arg c "$1" "{session_id: \"py2\", cwd: \$c, tool_input: {file_path: \$f}}"; }; event "$0" | "$1/hooks/post-edit.sh"' "$py" "$tools"

check "session state files are named after the session" test -f "$tools/state/$session.files"
check "hooks wrote nothing into the projects" bash -c '[ -z "$(git -C "$0" status --porcelain)" ] && [ "$(ls -A "$1")" = app.py ]' "$p" "$bare"

if $gates; then
  echo "gates (real hooks, the project's own tools)"
  (cd "$p" && HOME="$real_home" pnpm install --silent >/dev/null 2>&1) || fail "pnpm install"

  pre_hook s1 "$p" "$p/src/services/load.ts"
  printf 'export async function loadAll(ids: string[], get: (id: string) => Promise<number>): Promise<number[]> {\n  const out: number[] = [];\n  for (const id of ids) out.push(await get(id));\n  return out;\n}\n' >"$p/src/services/load.ts"
  out=$(edit_hook s1 "$p" "$p/src/services/load.ts" 2>&1); status=$?
  check "edit hook sends the project linter's errors back (exit 2)" test "$status" -eq 2
  check "names the rule from the project's own config" has "$out" "no-await-in-loop"
  out=$(stop_hook s1 "$p" 2>&1); status=$?
  check "stop gate blocks a failing edit (exit 2)" test "$status" -eq 2
  rm "$p/src/services/load.ts"
  check "stop gate passes once the file is gone" bash -c 'jq -n --arg c "$0" "{session_id: \"s1\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$p" "$tools"

  pre_hook s2 "$p" "$p/src/services/fmt.ts"
  printf 'export const  messy = {a:1}\n' >"$p/src/services/fmt.ts"
  edit_hook s2 "$p" "$p/src/services/fmt.ts" >/dev/null 2>&1
  check "edit hook formats with the project's prettier" grep -qx 'export const messy = { a: 1 };' "$p/src/services/fmt.ts"
  rm "$p/src/services/fmt.ts"

  # Your own broken work, which Claude didn't touch, must not block Claude.
  printf 'export const broken: number = "nope";\n' >"$p/src/services/mine.ts"
  pre_hook s3 "$p" "$p/src/services/double.ts"
  printf 'export function double(n: number): number {\n  return n * 2;\n}\n' >"$p/src/services/double.ts"
  edit_hook s3 "$p" "$p/src/services/double.ts" >/dev/null 2>&1
  out=$(stop_hook s3 "$p" 2>&1); status=$?
  check "type errors in files Claude didn't edit don't block" test "$status" -eq 0
  printf 'export function double(n: number): number {\n  return String(n);\n}\n' >"$p/src/services/double.ts"
  out=$(stop_hook s3 "$p" 2>&1); status=$?
  check "a type error in an edited file blocks" bash -c '[ "$0" -eq 2 ] && grep -q "double.ts" <<<"$1" && ! grep -q "mine.ts" <<<"$1"' "$status" "$out"
  rm "$p/src/services/mine.ts" "$p/src/services/double.ts"

  # Related tests: break the code a test covers.
  cp "$p/src/services/stories.ts" "$work/stories.ts"
  pre_hook s4 "$p" "$p/src/services/stories.ts"
  sed -i.bak 's/listStoriesByOwner(userId, 20)/[]/' "$p/src/services/stories.ts" && rm -f "$p/src/services/stories.ts.bak"
  edit_hook s4 "$p" "$p/src/services/stories.ts" >/dev/null 2>&1
  out=$(stop_hook s4 "$p" 2>&1); status=$?
  check "related tests that fail block (vitest)" bash -c '[ "$0" -eq 2 ] && grep -q "## tests: \"test\" script (vitest)" <<<"$1"' "$status" "$out"
  cp "$work/stories.ts" "$p/src/services/stories.ts"
  check "fixing it lets Claude finish" bash -c 'jq -n --arg c "$0" "{session_id: \"s4\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$p" "$tools"

  mkdir -p "$p/supabase/migrations"
  mig="$p/supabase/migrations/20261129000000_stories_owner.sql"
  pre_hook s5 "$p" "$mig"
  printf 'CREATE INDEX stories_owner_idx ON stories (owner_id);\nALTER TABLE stories RENAME COLUMN title TO name;\n' >"$mig"
  edit_hook s5 "$p" "$mig" >/dev/null 2>&1
  out=$(stop_hook s5 "$p" 2>&1); status=$?
  check "stop gate blocks a dangerous migration (exit 2)" test "$status" -eq 2
  check "names the migration problems" bash -c 'grep -q "## database" <<<"$0" && grep -q "renaming-column" <<<"$0" && grep -q "require-concurrent-index-creation" <<<"$0"' "$out"
  printf "SET lock_timeout = '5s';\nSET statement_timeout = '60s';\nCREATE INDEX CONCURRENTLY stories_owner_idx ON stories (owner_id);\n" >"$mig"
  out=$(stop_hook s5 "$p" 2>&1); status=$?
  check "stop gate accepts a safe migration" test "$status" -eq 0
  rm -rf "$p/supabase"

  # Hold the line on a legacy file: an existing lint error and unformatted code, committed.
  legacy="$p/src/services/legacy.ts"
  printf 'export function legacy(): void {\n  console.log(  "old"  )\n}\n' >"$legacy"
  git -C "$p" add "$legacy" && git -C "$p" commit -qm "legacy file"
  pre_hook s6 "$p" "$legacy"
  printf 'export function added(n: number): number {\n  return n + 1;\n}\n' >>"$legacy"
  out=$(edit_hook s6 "$p" "$legacy" 2>&1); status=$?
  check "hold the line: an existing lint error doesn't block an edit" test "$status" -eq 0
  check "hold the line: an unformatted file isn't reformatted" grep -qF 'console.log(  "old"  )' "$legacy"
  check "hold the line: nor does it block finishing" bash -c 'jq -n --arg c "$0" "{session_id: \"s6\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$p" "$tools"
  printf 'export function noisy(): void {\n  console.log("new");\n}\n' >>"$legacy"
  out=$(edit_hook s6 "$p" "$legacy" 2>&1); status=$?
  check "hold the line: a new lint error goes back, and only that one" bash -c '[ "$0" -eq 2 ] && grep -q "legacy.ts:8 .*no-console" <<<"$1" && ! grep -q "legacy.ts:2 " <<<"$1"' "$status" "$out"
  out=$(stop_hook s6 "$p" 2>&1); status=$?
  check "hold the line: the stop gate blocks on the new error only" bash -c '[ "$0" -eq 2 ] && [ "$(grep -c "no-console" <<<"$1")" -eq 1 ]' "$status" "$out"
  out=$(stop_hook s6 "$p" 2>&1); status=$?
  check "no repeat block when nothing changed since Claude was told" bash -c '[ "$0" -eq 1 ] && grep -q "Not blocking again" <<<"$1"' "$status" "$out"
  git -C "$p" checkout -q -- "$legacy"
  check "a file put back as it was isn't checked" bash -c 'jq -n --arg c "$0" "{session_id: \"s6\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$p" "$tools"

  # The same with ESLint and typescript-eslint, on a file that already has three `any`s: the case
  # that first showed the gate blaming Claude for old problems.
  es="$work/eslint-project"
  cp -R "$here/test/fixture-eslint" "$es" && git -C "$es" init -q -b main && git -C "$es" add -A && git -C "$es" commit -qm eslint
  (cd "$es" && HOME="$real_home" pnpm install --silent >/dev/null 2>&1) || fail "pnpm install (eslint fixture)"
  pre_hook e1 "$es" "$es/src/queue.ts"
  printf 'export const limit = 3;\n' >>"$es/src/queue.ts"
  out=$(edit_hook e1 "$es" "$es/src/queue.ts" 2>&1); status=$?
  check "eslint: existing errors in an edited file don't block" bash -c '[ "$0" -eq 0 ] && jq -n --arg c "$1" "{session_id: \"e1\", cwd: \$c}" | "$2/hooks/stop-verify.sh"' "$status" "$es" "$tools"
  printf 'export const parse = (raw: any) => raw;\n' >>"$es/src/queue.ts"
  out=$(edit_hook e1 "$es" "$es/src/queue.ts" 2>&1); status=$?
  check "eslint: a new error is caught, and only it" bash -c '[ "$0" -eq 2 ] && [ "$(grep -c "no-explicit-any" <<<"$1")" -eq 1 ] && grep -q "queue.ts:8 " <<<"$1"' "$status" "$out"
  git -C "$es" checkout -q -- src/queue.ts
  check "eslint: a file put back as it was passes" bash -c 'jq -n --arg c "$0" "{session_id: \"e1\", cwd: \$c}" | "$1/hooks/stop-verify.sh"' "$es" "$tools"

  # A type error the change causes in a file Claude didn't touch still counts.
  printf 'export function half(n: number): number {\n  return n / 2;\n}\n' >"$p/src/services/api.ts"
  printf 'import { half } from "./api.js";\n\nexport const h = half(4);\n' >"$p/src/services/use.ts"
  git -C "$p" add -A src/services && git -C "$p" commit -qm "api and caller"
  pre_hook s7 "$p" "$p/src/services/api.ts"
  printf 'export function half(n: string): number {\n  return Number(n) / 2;\n}\n' >"$p/src/services/api.ts"
  edit_hook s7 "$p" "$p/src/services/api.ts" >/dev/null 2>&1
  out=$(stop_hook s7 "$p" 2>&1); status=$?
  check "a new type error in a file Claude didn't edit blocks" bash -c '[ "$0" -eq 2 ] && grep -q "use.ts(3," <<<"$1"' "$status" "$out"
  git -C "$p" checkout -q -- src/services/api.ts

  printf '\nexport function isAdult(age: number): boolean {\n  return age >= 18;\n}\n' >>"$p/src/services/stories.ts"
  out=$(cd "$p" && bash "$tools/scripts/mutate.sh" 2>&1); status=$?
  check "mutation testing runs on the changed file only" has "$out" "1 file(s): src/services/stories.ts"
  check "lists the bugs the tests would miss" bash -c 'grep -q "Bugs these tests would miss" <<<"$0" && grep -q "stories.ts:.*age >= 18" <<<"$0"' "$out"
  check "mutation testing is report-only by default" test "$status" -eq 0
  (cd "$p" && bash "$tools/scripts/mutate.sh" --fail-under 90 >/dev/null 2>&1); status=$?
  check "--fail-under turns a low score into a failure" test "$status" -eq 1
  git -C "$p" checkout -q src/services/stories.ts
  printf 'export function log(): void {\n  console.log("x");\n}\n' >"$p/src/services/log.ts"
  git -C "$p" add -A && git -C "$p" commit -qm "add log"
  logged=$(git -C "$p" rev-parse --short=8 HEAD)
  out=$(cd "$p" && node "$probe" --command 'node_modules/.bin/oxlint -A all -D no-console $PROBE_FILES' --commits 10 2>&1)
  clean=$(git -C "$p" log --format=%h --abbrev=8 -1 --grep "api and caller")
  check "probe: replays a candidate lint rule with the project's own linter" bash -c 'grep -q "$1  src/services/log.ts" <<<"$0" && ! grep -q "^  $2 " <<<"$0"' "$out" "$logged" "$clean" || show "$out"
  check "the gate left nothing behind in the project" bash -c '[ -z "$(git -C "$0" status --porcelain --ignored | grep -Ev "node_modules|pnpm-lock.yaml")" ]' "$p"
fi

echo "uninstall"
out=$("$here/install.sh" --uninstall 2>&1)
check "removes skills, agents, rules and tools" test ! -e "$claude/skills/deep-review" -a ! -e "$claude/agents/executor.md" -a ! -e "$claude/rules/standards.md" -a ! -e "$tools/hooks"
check "keeps your own skill and rule" test -f "$claude/skills/my-skill/SKILL.md" -a -f "$claude/rules/personal.md"
check "restores your settings exactly" bash -c 'diff <(jq -S . "$0") <(jq -S . "$1")' "$work/settings.original.json" "$s"
check "keeps your captured lessons" test -f "$lessons/inbox.md"
if command -v pnpm >/dev/null; then
  check "removes the pnpm cooldown it set" bash -c 'v=$(pnpm config get minimumReleaseAge); [ -z "$v" ] || [ "$v" = undefined ]'
fi

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
