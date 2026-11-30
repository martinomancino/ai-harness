#!/usr/bin/env bash
# Install or update the harness in a project.
#
#   ./install.sh <project-dir> [supabase] [react]
#
# Shared files (standards, hooks, reviewer, skills, slop-check) are always overwritten, so re-running
# this updates a project to the current harness. Per-project files (CLAUDE.md, settings, harness log,
# lint/arch/dead-code configs, CI) are only created when missing, never overwritten.
# Missing package.json scripts are added; existing ones are left alone and reported.
# Nothing is committed. Review with `git status` / `git diff` in the project afterwards.
# Bash 3.2-compatible (macOS default shell).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
[ $# -ge 1 ] || usage
target=$(cd "$1" 2>/dev/null && pwd) || { echo "error: $1 is not a directory" >&2; exit 1; }
shift
[ "$target" != "$here" ] || { echo "error: target is the harness repo itself" >&2; exit 1; }
git -C "$target" rev-parse --git-dir >/dev/null 2>&1 || { echo "error: $target is not a git repository" >&2; exit 1; }

sources=("$here/core")
for pack in "$@"; do
  [ -d "$here/packs/$pack" ] || { echo "error: unknown pack '$pack' (available: $(ls "$here/packs" | tr '\n' ' '))" >&2; exit 1; }
  sources+=("$here/packs/$pack")
done

# Copied only when absent: these get edited per project.
per_project='^(CLAUDE\.md|\.claude/settings\.json|\.claude/harness-log\.md|eslint\.config\.mjs|\.dependency-cruiser\.cjs|knip\.json|\.github/workflows/verify\.yml)$'

created=() updated=() kept=()
record() { # rel-path existed-before? changed?
  if [ "$2" = no ]; then created+=("$1"); elif [ "$3" = yes ]; then updated+=("$1"); fi
}
for src in "${sources[@]}"; do
  # Skills: replace each shipped folder wholesale, so files removed upstream disappear too.
  # Skills of your own that the harness doesn't ship are never touched.
  for skill in "$src/.claude/skills"/*/; do
    [ -d "$skill" ] || continue
    rel=".claude/skills/$(basename "$skill")/"
    dest="$target/$rel"
    if [ ! -d "$dest" ]; then record "$rel" no no
    elif diff -rq "$skill" "$dest" >/dev/null 2>&1; then record "$rel" yes no
    else record "$rel" yes yes; fi
    rm -rf "$dest"
    mkdir -p "$dest"
    cp -R "$skill." "$dest"
  done
  # Everything else, file by file.
  while IFS= read -r rel; do
    dest="$target/$rel"
    if printf '%s' "$rel" | grep -Eq "$per_project" && [ -e "$dest" ]; then
      cmp -s "$src/$rel" "$dest" || kept+=("$rel")
      continue
    fi
    if [ ! -e "$dest" ]; then record "$rel" no no
    elif cmp -s "$src/$rel" "$dest"; then record "$rel" yes no
    else record "$rel" yes yes; fi
    mkdir -p "$(dirname "$dest")"
    cp "$src/$rel" "$dest"
  done < <(cd "$src" && find . -type f ! -name '.DS_Store' ! -path './.claude/skills/*' | sed 's#^\./##' | sort)
done
chmod +x "$target/.claude/hooks/"*.sh

# package.json scripts: add the ones the hooks and CI call, if missing.
script_report=""
if [ -f "$target/package.json" ]; then
  script_report=$(node - "$target/package.json" <<'EOF'
const fs = require("fs");
const file = process.argv[2];
const raw = fs.readFileSync(file, "utf8");
const pkg = JSON.parse(raw);
const want = {
  typecheck: "tsc -p tsconfig.json",
  lint: "eslint . --max-warnings=0",
  format: "prettier --write src",
  "format:check": "prettier --check src",
  test: "vitest run",
  "test:related": "vitest related --run --passWithNoTests",
  arch: "depcruise src --config .dependency-cruiser.cjs",
  deadcode: "knip",
  slop: "node scripts/slop-check.mjs",
  verify: "pnpm typecheck && pnpm lint && pnpm arch && pnpm deadcode && pnpm test && pnpm slop",
};
pkg.scripts ??= {};
const added = [], differs = [];
for (const [name, cmd] of Object.entries(want)) {
  if (!(name in pkg.scripts)) { pkg.scripts[name] = cmd; added.push(name); }
  else if (pkg.scripts[name] !== cmd) differs.push(`${name}: keeps "${pkg.scripts[name]}" (harness default: "${cmd}")`);
}
if (added.length) fs.writeFileSync(file, JSON.stringify(pkg, null, raw.match(/^\s+/m)?.[0] ?? 2) + (raw.endsWith("\n") ? "\n" : ""));
console.log(added.length ? `  added scripts: ${added.join(", ")}` : "  all harness scripts already present");
for (const d of differs) console.log(`  kept existing ${d}`);
EOF
  )
fi

list() { local title=$1; shift; [ $# -gt 0 ] || return 0; echo "$title"; printf '  %s\n' "$@"; }
echo "Harness installed into $target"
[ $# -gt 0 ] && echo "Packs: $*"
list "Created" ${created[@]+"${created[@]}"}
list "Updated" ${updated[@]+"${updated[@]}"}
[ ${#created[@]} -eq 0 ] && [ ${#updated[@]} -eq 0 ] && echo "Shared files already up to date"
list "Kept your version (per-project file differs from the harness; compare with $here/core/)" ${kept[@]+"${kept[@]}"}
if [ -n "$script_report" ]; then echo "package.json"; echo "$script_report"; else echo "package.json: none found. Add the scripts listed in $here/README.md."; fi

echo
echo "Next:"
command -v jq >/dev/null || echo "  - install jq (the hooks need it): brew install jq"
echo "  - pnpm add -D typescript eslint @eslint/js typescript-eslint prettier knip dependency-cruiser vitest @types/node"
echo "  - fill in CLAUDE.md, adjust .dependency-cruiser.cjs paths and knip.json entry"
echo "  - pnpm verify, then commit"
