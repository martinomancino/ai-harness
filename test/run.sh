#!/usr/bin/env bash
# Self-test for the harness. Runs the installer in every mode against a throwaway ~/.claude and a
# small TypeScript fixture, then checks that the gates pass clean code and block sloppy code.
#
#   test/run.sh           installer + slop-check tests (fast, no npm install)
#   test/run.sh --gates   also installs the fixture's dev dependencies and runs the real hooks
#
# Needs git, node, jq; --gates also needs pnpm and network access. Bash 3.2-compatible.
set -uo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
gates=false
[ "${1:-}" = "--gates" ] && gates=true
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export CLAUDE_CONFIG_DIR="$work/home/.claude"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

passed=0 failed=0
ok() { passed=$((passed + 1)); printf '  ok   %s\n' "$1"; }
fail() { failed=$((failed + 1)); printf '  FAIL %s\n' "$1"; }
check() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else fail "$name"; fi; }
has() { grep -q -- "$2" <<<"$1"; }

new_project() { # dir -> fresh git repo holding the fixture
  rm -rf "$1"
  cp -R "$here/test/fixture" "$1"
  git -C "$1" init -q -b main
  git -C "$1" add -A
  git -C "$1" commit -qm fixture
}

echo "machine install (--user)"
mkdir -p "$CLAUDE_CONFIG_DIR/skills/my-skill" "$CLAUDE_CONFIG_DIR/rules"
echo own >"$CLAUDE_CONFIG_DIR/skills/my-skill/SKILL.md"
echo own >"$CLAUDE_CONFIG_DIR/rules/personal.md"
out=$("$here/install.sh" --user supabase react 2>&1)
check "installs 15 skills next to your own" test "$(ls "$CLAUDE_CONFIG_DIR/skills" | wc -l | tr -d ' ')" = 16
check "installs the executor and the reviewer agents" test -f "$CLAUDE_CONFIG_DIR/agents/executor.md" -a -f "$CLAUDE_CONFIG_DIR/agents/staff-reviewer.md"
check "installs standards and reviewer" test -f "$CLAUDE_CONFIG_DIR/rules/standards.md" -a -f "$CLAUDE_CONFIG_DIR/agents/staff-reviewer.md"
check "leaves your own skill and rule alone" test -f "$CLAUDE_CONFIG_DIR/skills/my-skill/SKILL.md" -a -f "$CLAUDE_CONFIG_DIR/rules/personal.md"
check "every vendored skill carries a licence" bash -c 'for d in "$0"/skills/*/; do case "$d" in *my-skill/|*staff-review/|*harness-tune/|*build-review/) continue;; esac; ls "$d" | grep -Eqi "^(licen[cs]e|notice)" || exit 1; done' "$CLAUDE_CONFIG_DIR"
out=$("$here/install.sh" --user supabase react 2>&1)
check "re-run reports nothing to do" has "$out" "Everything already up to date"
out=$("$here/install.sh" --user supabase 2>&1)
check "dropping a pack removes its skills" test ! -d "$CLAUDE_CONFIG_DIR/skills/webapp-testing"
"$here/install.sh" --user supabase react >/dev/null 2>&1

echo "agent and skill definitions"
check "every agent and skill has valid frontmatter with name and description" node -e '
  const fs = require("fs"), path = require("path");
  const files = process.argv.slice(1);
  for (const f of files) {
    const m = /^---\n([\s\S]*?)\n---\n/.exec(fs.readFileSync(f, "utf8"));
    if (!m) throw new Error("no frontmatter: " + f);
    const fm = m[1];
    if (!/^name: \S+/m.test(fm) || !/^description: \S/m.test(fm)) throw new Error("missing name/description: " + f);
    const name = /^name: (\S+)/m.exec(fm)[1];
    const expected = f.endsWith("SKILL.md") ? path.basename(path.dirname(f)) : path.basename(f, ".md");
    if (name !== expected) throw new Error(`name ${name} != ${expected}: ${f}`);
  }' "$here"/core/.claude/agents/*.md "$here"/core/.claude/skills/*/SKILL.md
check "executor cannot finish without passing stop-verify" bash -c 'grep -A4 "^  Stop:" "$0" | grep -q "stop-verify.sh"' "$here/core/.claude/agents/executor.md"
check "executor cannot spawn further agents" bash -c 'grep -E "^tools:" "$0" | grep -vq "Agent"' "$here/core/.claude/agents/executor.md"
check "critic stays read-only" bash -c 'grep -E "^disallowedTools:.*Edit.*Write" "$0" >/dev/null' "$here/core/.claude/agents/staff-reviewer.md"

echo "project install"
p="$work/project"
new_project "$p"
echo "# my notes" >"$p/CLAUDE.md"
git -C "$p" add -A && git -C "$p" commit -qm notes
out=$("$here/install.sh" "$p" supabase react 2>&1)
check "full install ships skills into the repo" test -d "$p/.claude/skills/grill-me"
check "hooks are executable" test -x "$p/.claude/hooks/stop-verify.sh" -a -x "$p/.claude/hooks/post-edit.sh"
check "existing CLAUDE.md is kept" test "$(cat "$p/CLAUDE.md")" = "# my notes"
check "package.json gets the harness scripts" bash -c 'grep -q "\"verify\"" "$0/package.json"' "$p"
check "warns that standards would load twice" has "$out" "standards load twice"
out=$("$here/install.sh" "$p" --lean supabase react 2>&1)
check "--lean removes shared skills, agent and standards" test ! -e "$p/.claude/skills" -a ! -e "$p/.claude/agents" -a ! -e "$p/.claude/rules/standards.md"
check "--lean keeps hooks and pack rules" test -x "$p/.claude/hooks/stop-verify.sh" -a -f "$p/.claude/rules/supabase.md"
out=$("$here/install.sh" "$p" bogus 2>&1)
check "rejects an unknown pack" has "$out" "unknown pack"

echo "supply chain and permissions"
settings="$p/.claude/settings.json"
for rule in "Bash(npm *)" "Bash(npx *)" "Bash(pnpm install *)" "Bash(pnpm i *)" "Bash(pnpm dlx *)" "Bash(git -C * push *)"; do
  check "asks before $rule" bash -c 'jq -e --arg r "$1" ".permissions.ask | index(\$r)" "$0" >/dev/null' "$settings" "$rule"
done
check "sandbox egress is the npm registry only" test "$(jq -c '.sandbox.network.allowedDomains' "$settings")" = '["registry.npmjs.org"]'
check "installer adds a 7-day package cooldown" grep -qx 'minimumReleaseAge: 10080' "$p/pnpm-workspace.yaml"
check "cooldown is added only once" test "$(grep -c '^minimumReleaseAge:' "$p/pnpm-workspace.yaml")" -eq 1
p2="$work/project2"
new_project "$p2"
printf 'packages:\n  - "apps/*"\n' >"$p2/pnpm-workspace.yaml"
"$here/install.sh" "$p2" --lean >/dev/null 2>&1
check "cooldown is appended to an existing workspace file" bash -c 'grep -q "apps/\*" "$0" && grep -qx "minimumReleaseAge: 10080" "$0"' "$p2/pnpm-workspace.yaml"
check "supabase pack ships migration lint, config and CI" test -f "$p/scripts/db-check.sh" -a -f "$p/.squawk.toml" -a -f "$p/.github/workflows/db-check.yml"
check "supabase pack adds the db:check script" bash -c 'jq -e ".scripts[\"db:check\"] | test(\"squawk\")" "$0/package.json" >/dev/null' "$p"
check "core ships Dependabot with a cooldown" bash -c 'grep -q "default-days: 7" "$0/.github/dependabot.yml"' "$p"
check "CI pins every action to a commit SHA" bash -c '! grep -hE "^\s*-?\s*uses:" "$0"/.github/workflows/*.yml | grep -vE "@[0-9a-f]{40}( |$)"' "$p"

echo "learning loop"
check "installer gitignores .claude/lessons/" bash -c 'grep -qxF ".claude/lessons/" "$0/.gitignore"' "$p"
"$here/install.sh" "$p" --lean supabase react >/dev/null 2>&1
check "gitignore line is added only once" test "$(grep -cxF '.claude/lessons/' "$p/.gitignore")" -eq 1
export CLAUDE_PROJECT_DIR="$p"
inbox="$p/.claude/lessons/inbox.md" reviews="$p/.claude/lessons/reviews.md"
prompt() { jq -n --arg p "$1" '{prompt: $p}' | "$p/.claude/hooks/capture-lesson.sh"; }
prompt "Don't wrap every call in try/catch, I told you before"
prompt "Thanks, looks good"
prompt "/staff-review"
prompt "Why did you add a factory here?
It has one implementation."
check "captures a correction" grep -q "try/catch" "$inbox"
check "ignores a non-correction and slash commands" test "$(grep -c '^- ' "$inbox")" -eq 2
check "multi-line prompt is stored on one line" grep -q "factory here? It has one" "$inbox"
jq -n '{agent_type: "staff-reviewer", last_assistant_message: "**Verdict:** rethink"}' | "$p/.claude/hooks/capture-review.sh"
jq -n '{agent_type: "Explore", last_assistant_message: "found files"}' | "$p/.claude/hooks/capture-review.sh"
check "captures staff-review findings with a commit" bash -c 'grep -q "Verdict:\*\* rethink" "$0" && grep -Eq "^## .* · [0-9a-f]+" "$0"' "$reviews"
check "ignores other subagents" bash -c '! grep -q "found files" "$0"' "$reviews"
out=$(echo '{}' | "$p/.claude/hooks/lessons-reminder.sh")
check "reminder stays silent below 5 lessons" test -z "$out"
for i in 1 2; do prompt "never use barrel files ($i)"; done
out=$(echo '{}' | "$p/.claude/hooks/lessons-reminder.sh")
check "reminder speaks at 5 lessons" has "$out" "5 unprocessed lessons"
check "lessons don't show up in git status" bash -c 'cd "$0" && ! git status --porcelain | grep -q lessons' "$p"
unset CLAUDE_PROJECT_DIR

echo "slop-check"
git -C "$p" add -A && git -C "$p" commit -qm harness
check "clean tree passes" bash -c 'cd "$0" && node scripts/slop-check.mjs --quiet' "$p"
mkdir -p "$work/nogit"
check "outside a git repo it exits cleanly" bash -c 'cd "$0" && node "$1" --quiet' "$work/nogit" "$p/scripts/slop-check.mjs"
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
EOF
out=$(cd "$p" && node scripts/slop-check.mjs 2>&1); status=$?
check "sloppy change fails" test "$status" -eq 1
check "catches .only" has "$out" "focused test"
check "catches .skip" has "$out" "test disabled"
check "catches eslint-disable without a reason" has "$out" "without \`-- reason\`"
check "warns on a pattern-named class" has "$out" "pattern-name abstraction"
out=$(cd "$p" && node scripts/slop-check.mjs --report 2>&1); status=$?
check "--report never fails" test "$status" -eq 0
rm "$p/src/services/reportManager.ts" "$p/src/services/reportManager.test.ts"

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
out=$(cd "$p" && node scripts/slop-check.mjs 2>&1); status=$?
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

if $gates; then
  echo "gates (real hooks, real tools)"
  (cd "$p" && pnpm install --silent >/dev/null 2>&1) || fail "pnpm install"
  export CLAUDE_PROJECT_DIR="$p"
  check "pnpm verify passes on clean code" bash -c 'cd "$0" && pnpm -s verify' "$p"
  printf 'export async function loadAll(ids: string[], get: (id: string) => Promise<number>): Promise<number[]> {\n  const out: number[] = [];\n  for (const id of ids) out.push(await get(id));\n  return out;\n}\n' >"$p/src/services/load.ts"
  out=$(printf '{"tool_input":{"file_path":"%s"}}' "$p/src/services/load.ts" | "$p/.claude/hooks/post-edit.sh" 2>&1); status=$?
  check "post-edit hook sends lint errors back (exit 2)" test "$status" -eq 2
  check "post-edit names the rule" has "$out" "no-await-in-loop"
  out=$(echo '{"stop_hook_active":false}' | "$p/.claude/hooks/stop-verify.sh" 2>&1); status=$?
  check "stop hook blocks a failing change (exit 2)" test "$status" -eq 2
  rm "$p/src/services/load.ts"
  out=$(echo '{"stop_hook_active":false}' | "$p/.claude/hooks/stop-verify.sh" 2>&1); status=$?
  check "stop hook lets a clean tree finish" test "$status" -eq 0

  mkdir -p "$p/supabase/migrations"
  mig="$p/supabase/migrations/20261129000000_stories_owner.sql"
  printf 'CREATE INDEX stories_owner_idx ON stories (owner_id);\nALTER TABLE stories RENAME COLUMN title TO name;\n' >"$mig"
  out=$(echo '{"stop_hook_active":false}' | "$p/.claude/hooks/stop-verify.sh" 2>&1); status=$?
  check "stop hook blocks a dangerous migration (exit 2)" test "$status" -eq 2
  check "names the migration problems" bash -c 'grep -q "## database" <<<"$0" && grep -q "renaming-column" <<<"$0" && grep -q "require-concurrent-index-creation" <<<"$0"' "$out"
  printf "SET lock_timeout = '5s';\nSET statement_timeout = '60s';\nCREATE INDEX CONCURRENTLY stories_owner_idx ON stories (owner_id);\n" >"$mig"
  out=$(echo '{"stop_hook_active":false}' | "$p/.claude/hooks/stop-verify.sh" 2>&1); status=$?
  check "stop hook accepts a safe migration" test "$status" -eq 0
  rm -rf "$p/supabase"
fi

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
