#!/usr/bin/env bash
# Mutation testing on changed code: plants small bugs in the source files this change touches
# and checks the tests catch them. Each surviving mutant is a concrete bug the tests would miss.
#
#   scripts/mutate.sh [--base <ref>] [--fail-under <score>] [files.ts...]
#
# Default: source files changed vs merge-base(origin/main|main). Report-only unless --fail-under.
# Skips cleanly when Stryker isn't installed or nothing relevant changed. Bash 3.2-compatible.
set -uo pipefail

base="" fail_under="" files=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base=$2; shift 2 ;;
    --fail-under) fail_under=$2; shift 2 ;;
    *) files+=("$1"); shift ;;
  esac
done

is_source() { case "$1" in *.test.* | *.spec.* | *.d.ts) return 1 ;; src/*.ts | src/*.tsx | src/*/*) case "$1" in *.ts | *.tsx) return 0 ;; esac ;; esac; return 1; }

if [ ${#files[@]} -eq 0 ]; then
  if [ -z "$base" ]; then
    for ref in origin/main main HEAD; do git rev-parse --verify --quiet "$ref^{commit}" >/dev/null && { base=$ref; break; }; done
  fi
  mb=$(git merge-base "$base" HEAD 2>/dev/null || echo "$base")
  while IFS= read -r f; do
    [ -f "$f" ] && is_source "$f" && files+=("$f")
  done < <({ git diff --name-only --diff-filter=AM "$mb"; git ls-files --others --exclude-standard; } | sort -u)
fi

if [ ${#files[@]} -eq 0 ]; then
  echo "mutate: no changed source files to mutate."
  exit 0
fi
if ! pnpm exec stryker --version >/dev/null 2>&1; then
  echo "mutate: Stryker isn't installed. pnpm add -D @stryker-mutator/core @stryker-mutator/vitest-runner"
  exit 0
fi

list=$(IFS=,; printf '%s' "${files[*]}")
echo "mutate: ${#files[@]} file(s): $list"
pnpm exec stryker run --mutate "$list" --reporters json,progress >/dev/null 2>&1 || {
  echo "mutate: Stryker failed to run. Re-run with: pnpm exec stryker run --mutate \"$list\"" >&2
  exit 1
}

node - "${fail_under:-}" <<'EOF'
const fs = require("fs");
const [failUnder] = process.argv.slice(2);
const report = JSON.parse(fs.readFileSync("reports/mutation/mutation.json", "utf8"));
let killed = 0, total = 0;
const gaps = [];
for (const [file, { mutants, source }] of Object.entries(report.files)) {
  const lines = source.split("\n");
  for (const m of mutants) {
    if (m.status === "CompileError" || m.status === "RuntimeError" || m.status === "Ignored") continue;
    total++;
    if (m.status === "Killed" || m.status === "Timeout") { killed++; continue; }
    const at = m.location.start;
    const code = (lines[at.line - 1] ?? "").trim().slice(0, 80);
    gaps.push(`  ${file}:${at.line}  ${m.status === "NoCoverage" ? "not covered by any test" : "survived"}: ${m.mutatorName}${m.replacement ? ` → ${m.replacement}` : ""}   | ${code}`);
  }
}
const score = total ? Math.round((killed / total) * 1000) / 10 : 100;
console.log(`Mutation score on changed code: ${score}% (${killed}/${total} mutants killed)`);
if (gaps.length) console.log("Bugs these tests would miss:\n" + gaps.join("\n"));
if (failUnder && score < Number(failUnder)) {
  console.error(`mutate: score ${score}% is below ${failUnder}%`);
  process.exit(1);
}
EOF
