#!/usr/bin/env bash
# Install or update the harness.
#
#   ./install.sh --user [packs...]              skills, reviewer agent and standards into ~/.claude,
#                                               available in every project on this machine
#   ./install.sh <project> --lean [packs...]    a project's enforcement only: hooks, settings, configs,
#                                               CI, slop-check, pack rules (use with --user)
#   ./install.sh <project> [packs...]           everything into the project (works in cloud sessions too)
#
# Packs: supabase, react. Re-running updates. Files the harness owns are overwritten, and ones it no
# longer ships are removed (tracked in ai-harness.manifest). Per-project files (CLAUDE.md, settings,
# harness log, lint/arch/dead-code configs, CI) are only created when missing. Your own skills, agents
# and rules are never touched. Nothing is committed. Bash 3.2-compatible (macOS default shell).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 1; }
is_pack() { case "$1" in */* | . | .. | "") return 1 ;; esac; [ -d "$here/packs/$1" ]; }

mode="" root="" lean=false packs=()
for arg in "$@"; do
  case "$arg" in
    --user) mode=user ;;
    --lean) lean=true ;;
    -h | --help) usage ;;
    -*) echo "error: unknown option $arg" >&2; usage ;;
    *)
      if is_pack "$arg"; then packs+=("$arg")
      elif [ -z "$mode" ]; then mode=project; root=$arg
      else echo "error: unknown pack '$arg' (available: $(ls "$here/packs" | tr '\n' ' '))" >&2; exit 1; fi ;;
  esac
done
[ -n "$mode" ] || usage
claude_home=${CLAUDE_CONFIG_DIR:-$HOME/.claude}

if [ "$mode" = user ]; then
  $lean && { echo "error: --lean is for projects" >&2; exit 1; }
  mkdir -p "$claude_home"
  root=$(cd "$claude_home" && pwd)
  skills_rel=skills
  manifest="$root/ai-harness.manifest"
else
  arg_root=$root
  root=$(cd "$arg_root" 2>/dev/null && pwd) || { echo "error: $arg_root is not a directory" >&2; exit 1; }
  [ "$root" != "$here" ] || { echo "error: target is the harness repo itself" >&2; exit 1; }
  git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || { echo "error: $root is not a git repository" >&2; exit 1; }
  skills_rel=.claude/skills
  manifest="$root/.claude/ai-harness.manifest"
fi

# 0. Third-party skills are fetched from their authors, not committed here.
if [ "$(cat "$here/vendor/.stamp" 2>/dev/null)" != "$(git hash-object "$here/vendor.tsv")" ]; then
  echo "Fetching third-party skills pinned in vendor.tsv..."
  "$here/scripts/vendor-skills.sh" || { echo "error: could not fetch skills (needs git and github.com)" >&2; exit 1; }
fi
v="$here/vendor"

# 1. Stage exactly what should exist under $root.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
if [ "$mode" = user ]; then
  mkdir -p "$stage/skills" "$stage/agents" "$stage/rules"
  for unit in core ${packs[@]+$(printf 'packs/%s ' "${packs[@]}")}; do
    for d in "$here/$unit" "$v/$unit"; do
      [ -d "$d/.claude/skills" ] && cp -R "$d/.claude/skills/." "$stage/skills/"
    done
  done
  cp -R "$here/core/.claude/agents/." "$stage/agents/"
  cp "$here/core/.claude/rules/standards.md" "$stage/rules/"
else
  for unit in core ${packs[@]+$(printf 'packs/%s ' "${packs[@]}")}; do
    for d in "$here/$unit" "$v/$unit"; do
      [ -d "$d" ] && cp -R "$d/." "$stage/"
    done
  done
  if $lean; then
    rm -rf "$stage/.claude/skills" "$stage/.claude/agents" "$stage/.claude/rules/standards.md"
    # The PR review runs in CI, where ~/.claude doesn't exist: it needs the reviewer and standards in the repo.
    if printf '%s\n' ${packs[@]+"${packs[@]}"} | grep -qx pr-review; then
      mkdir -p "$stage/.claude/agents" "$stage/.claude/rules"
      cp "$here/core/.claude/agents/staff-reviewer.md" "$stage/.claude/agents/"
      cp "$here/core/.claude/rules/standards.md" "$stage/.claude/rules/"
    fi
  fi
fi

# Copied only when absent: these get edited per project.
per_project='^(CLAUDE\.md|\.claude/settings\.json|\.claude/harness-log\.md|\.oxlintrc\.json|\.dependency-cruiser\.cjs|knip\.json|\.squawk\.toml|stryker\.config\.json|lefthook\.yml|\.github/dependabot\.yml|\.github/workflows/[^/]+\.yml)$'

# 2. Copy. Skill folders are replaced wholesale so files removed upstream disappear too.
created=() updated=() kept=() removed=() owned=()
record() { # path existed-before changed
  if [ "$2" = no ]; then created+=("$1"); elif [ "$3" = yes ]; then updated+=("$1"); fi
}
for skill in "$stage/$skills_rel"/*/; do
  [ -d "$skill" ] || continue
  rel="$skills_rel/$(basename "$skill")/"
  dest="$root/$rel"
  if [ ! -d "$dest" ]; then record "$rel" no no
  elif diff -rq "$skill" "$dest" >/dev/null 2>&1; then record "$rel" yes no
  else record "$rel" yes yes; fi
  rm -rf "$dest"
  mkdir -p "$dest"
  cp -R "$skill." "$dest"
  owned+=("$rel")
done
while IFS= read -r rel; do
  dest="$root/$rel"
  if [ "$mode" = project ] && printf '%s' "$rel" | grep -Eq "$per_project"; then
    if [ -e "$dest" ]; then cmp -s "$stage/$rel" "$dest" || kept+=("$rel"); continue; fi
  else
    owned+=("$rel")
  fi
  if [ ! -e "$dest" ]; then record "$rel" no no
  elif cmp -s "$stage/$rel" "$dest"; then record "$rel" yes no
  else record "$rel" yes yes; fi
  mkdir -p "$(dirname "$dest")"
  cp "$stage/$rel" "$dest"
done < <(cd "$stage" && find . -type f ! -name '.DS_Store' ! -path "./$skills_rel/*" | sed 's#^\./##' | sort)

# 3. Remove what a previous install put here but this one no longer ships.
if [ -f "$manifest" ]; then
  while IFS= read -r old; do
    [ -n "$old" ] || continue
    case "$old" in /* | *..*) continue ;; esac # never follow odd paths
    if ! printf '%s\n' ${owned[@]+"${owned[@]}"} | grep -Fxq "$old"; then
      [ -e "$root/$old" ] && { rm -rf "${root:?}/$old"; removed+=("$old"); }
    fi
  done <"$manifest"
fi
if [ "$mode" = project ]; then # tidy folders emptied by removals
  for d in "$root/.claude/skills" "$root/.claude/agents"; do [ -d "$d" ] && rmdir "$d" 2>/dev/null || true; done
fi
mkdir -p "$(dirname "$manifest")"
printf '%s\n' ${owned[@]+"${owned[@]}"} >"$manifest"

# 4. Project extras: hook permissions and package.json scripts.
script_report=""
if [ "$mode" = project ]; then
  chmod +x "$root/.claude/hooks/"*.sh
  # Supply chain: pnpm refuses package versions published less than 7 days ago. Most malicious
  # releases are caught and pulled well within that window.
  if [ -f "$root/package.json" ]; then
    ws="$root/pnpm-workspace.yaml"
    if [ ! -f "$ws" ]; then
      printf '# ai-harness: refuse package versions younger than 7 days (supply-chain cooldown)\nminimumReleaseAge: 10080\n' >"$ws"
      created+=("pnpm-workspace.yaml (7-day package cooldown)")
    elif ! grep -Eq '^minimumReleaseAge:' "$ws"; then
      printf '\n# ai-harness: refuse package versions younger than 7 days (supply-chain cooldown)\nminimumReleaseAge: 10080\n' >>"$ws"
      updated+=("pnpm-workspace.yaml: added 7-day package cooldown")
    fi
  fi
  # Raw lessons can contain pasted secrets or private notes: keep them out of git.
  if ! grep -qxF '.claude/lessons/' "$root/.gitignore" 2>/dev/null; then
    printf '\n# ai-harness: raw lessons captured by hooks (triaged by /harness-tune)\n.claude/lessons/\n' >>"$root/.gitignore"
    created+=(".gitignore: added .claude/lessons/")
  fi
  # Mutation testing writes a report and a scratch copy of the project.
  for ignore in reports/mutation/ .stryker-tmp/; do
    if ! grep -qxF "$ignore" "$root/.gitignore" 2>/dev/null; then
      printf '%s\n' "$ignore" >>"$root/.gitignore"
      created+=(".gitignore: added $ignore")
    fi
  done
  if [ -f "$root/package.json" ]; then
    script_report=$(node - "$root/package.json" ${packs[@]+"${packs[@]}"} <<'EOF'
const fs = require("fs");
const [file, ...packs] = process.argv.slice(2);
const raw = fs.readFileSync(file, "utf8");
const pkg = JSON.parse(raw);
const want = {
  typecheck: "tsc -p tsconfig.json",
  lint: "oxlint --type-aware --deny-warnings --report-unused-disable-directives src",
  format: "prettier --write src",
  "format:check": "prettier --check src",
  test: "vitest run",
  "test:related": "vitest related --run --passWithNoTests",
  arch: "depcruise src --config .dependency-cruiser.cjs",
  deadcode: "knip",
  slop: "node scripts/slop-check.mjs",
  mutate: "bash scripts/mutate.sh",
  verify: "pnpm typecheck && pnpm lint && pnpm arch && pnpm deadcode && pnpm test && pnpm slop",
};
// Naming squawk in the script fails fast if it isn't installed, and tells Knip the dependency is used.
if (packs.includes("supabase")) want["db:check"] = "squawk --version >/dev/null && bash scripts/db-check.sh";
pkg.scripts ??= {};
// Git hooks for commits made outside Claude Code. Only once lefthook is installed: a prepare script
// that can't run would break every pnpm install.
const deps = { ...pkg.dependencies, ...pkg.devDependencies };
if ("lefthook" in deps) want.prepare = "lefthook install";
const added = [], differs = [];
for (const [name, cmd] of Object.entries(want)) {
  if (!(name in pkg.scripts)) { pkg.scripts[name] = cmd; added.push(name); }
  else if (pkg.scripts[name] !== cmd) differs.push(`${name}: keeps "${pkg.scripts[name]}" (harness default: "${cmd}")`);
}
if (added.length) fs.writeFileSync(file, JSON.stringify(pkg, null, raw.match(/^\s+/m)?.[0] ?? 2) + (raw.endsWith("\n") ? "\n" : ""));
console.log(added.length ? `  added scripts: ${added.join(", ")}` : "  all harness scripts already present");
if (!("lefthook" in deps)) console.log("  git hooks: not set up yet (see Next)");
for (const d of differs) console.log(`  kept existing ${d}`);
EOF
    )
  fi
fi

# 5. Report.
list() { local title=$1; shift; [ $# -gt 0 ] || return 0; echo "$title"; printf '  %s\n' "$@"; }
if [ "$mode" = user ]; then echo "Harness installed for this machine into $root"
else echo "Harness installed into $root$($lean && echo ' (lean: shared skills, agent and standards come from ~/.claude)')"; fi
[ ${#packs[@]} -gt 0 ] && echo "Packs: ${packs[*]}"
list "Created" ${created[@]+"${created[@]}"}
list "Updated" ${updated[@]+"${updated[@]}"}
list "Removed (no longer shipped)" ${removed[@]+"${removed[@]}"}
[ ${#created[@]} -eq 0 ] && [ ${#updated[@]} -eq 0 ] && [ ${#removed[@]} -eq 0 ] && echo "Everything already up to date"
list "Kept your version (per-project file differs from the harness; compare with $here/core/)" ${kept[@]+"${kept[@]}"}

echo
if [ "$mode" = user ]; then
  echo "Next:"
  echo "  - restart any open Claude Code sessions to pick up the skills"
  echo "  - in each project: ./install.sh <project> --lean [packs]  for hooks, configs and CI"
  exit 0
fi
if [ -n "$script_report" ]; then echo "package.json"; echo "$script_report"
else echo "package.json: none found. Add the scripts listed in $here/README.md."; fi
if ! $lean && [ -f "$claude_home/rules/standards.md" ]; then
  echo "Note: ~/.claude has the harness too, so standards load twice here. Re-run with --lean unless this repo is used from cloud sessions."
fi
if $lean && [ ! -f "$claude_home/rules/standards.md" ]; then
  echo "Note: --lean expects ./install.sh --user on this machine; ~/.claude has no harness standards yet."
fi
echo "Next:"
command -v jq >/dev/null || echo "  - install jq (the hooks need it): brew install jq"
echo "  - pnpm add -D oxlint oxlint-tsgolint prettier knip dependency-cruiser vitest @types/node \\"
echo "      @typescript/native@npm:typescript@^7 typescript@npm:@typescript/typescript6@^6 \\"
echo "      @stryker-mutator/core @stryker-mutator/vitest-runner lefthook"
echo "    (tsc is TypeScript 7; tools that need the compiler API get TypeScript 6 under the typescript name)"
echo "  - git hooks for commits outside Claude: pnpm pkg set scripts.prepare=\"lefthook install\" && pnpm exec lefthook install"
for pack in ${packs[@]+"${packs[@]}"}; do
  [ "$pack" = supabase ] && echo "  - pnpm add -D squawk-cli   (migration linter for the Supabase pack)"
  [ "$pack" = pr-review ] && echo "  - claude setup-token, then add it as the CLAUDE_CODE_OAUTH_TOKEN repo secret and install the Claude GitHub App (docs/how-it-works.md#pr-review)"
done
echo "  - fill in CLAUDE.md, adjust .dependency-cruiser.cjs paths and knip.json entry"
echo "  - pnpm verify, then commit"
