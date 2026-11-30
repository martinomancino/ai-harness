#!/usr/bin/env bash
# Install, update or remove the harness for every project on this machine.
#
#   ./install.sh [packs...]     install or update into ~/.claude (or $CLAUDE_CONFIG_DIR)
#   ./install.sh --uninstall    remove everything it installed (your lessons are kept)
#
# Packs: supabase, react. Nothing is written into any project.
# Needs git, Node 18+, jq and perl; it checks for them first and says how to install what's missing.
#
# What it does:
#   - skills, agents and rules go into ~/.claude/{skills,agents,rules}; hooks, adapters and scripts
#     into ~/.claude/ai-harness/. Your own skills, agents and rules are never touched.
#   - its permissions, sandbox settings and hooks are merged into ~/.claude/settings.json. What it
#     added is recorded, so updates and --uninstall remove exactly that and keep your own settings.
#     The first run backs the file up to settings.json.before-ai-harness.
#   - if pnpm is installed and has no cooldown yet, it sets pnpm's global minimumReleaseAge to 7 days.
# Re-running updates; files it no longer ships are removed. Bash 3.2-compatible (macOS).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 1; }
is_pack() { case "$1" in */* | . | .. | "") return 1 ;; esac; [ -d "$here/packs/$1" ]; }

uninstall=false packs=()
for arg in "$@"; do
  case "$arg" in
    --uninstall) uninstall=true ;;
    -h | --help) usage ;;
    -*) echo "error: unknown option $arg" >&2; usage ;;
    *) is_pack "$arg" || { echo "error: unknown pack '$arg' (available: $(ls "$here/packs" | tr '\n' ' '))" >&2; exit 1; }
       packs+=("$arg") ;;
  esac
done
# Required tools, all checked up front so one run tells you everything that's missing.
missing=()
for tool in git node jq perl; do
  command -v "$tool" >/dev/null || missing+=("$tool")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "error: missing ${missing[*]} (the installer and the hooks need them). Install, then re-run:" >&2
  echo "  macOS:          brew install ${missing[*]}" >&2
  apt=("${missing[@]/#node/nodejs}") # Debian names the package nodejs
  echo "  Debian/Ubuntu:  sudo apt install ${apt[*]}" >&2
  exit 1
fi
node_major=$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)
if [ "$node_major" -lt 18 ]; then
  echo "error: Node 18 or later is required (found $(node --version 2>/dev/null || echo none)). macOS: brew install node" >&2
  exit 1
fi

mkdir -p "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
root=$(cd "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" && pwd)
tools="$root/ai-harness"
manifest="$tools/manifest"
settings="$root/settings.json"
record="$tools/settings-added.json"

# Merge or unmerge the harness's settings. Everything the harness added is recorded in $record, so
# it can be taken out again without touching values that were there before.
settings_merge() { # fragment-or-empty
  node - "$settings" "$record" "${1:-}" <<'EOF'
const fs = require("fs");
const [file, recordFile, fragmentFile] = process.argv.slice(2);
const read = (f, fallback) => { try { return JSON.parse(fs.readFileSync(f, "utf8")); } catch (e) {
  if (e.code === "ENOENT") return fallback; console.error(`error: ${f} is not valid JSON: ${e.message}`); process.exit(1); } };
const s = read(file, {});
const prev = read(recordFile, { arrays: {}, scalars: [] });
const get = (o, path) => path.reduce((x, k) => (x == null ? undefined : x[k]), o);
const set = (o, path, v) => { let x = o; for (const k of path.slice(0, -1)) x = x[k] ??= {}; x[path.at(-1)] = v; };
const unset = (o, path) => { const parent = get(o, path.slice(0, -1)); if (parent) delete parent[path.at(-1)]; };
const prune = (o) => { for (const k of Object.keys(o)) if (o[k] && typeof o[k] === "object" && !Array.isArray(o[k])) { prune(o[k]); if (!Object.keys(o[k]).length) delete o[k]; } };
const isHarnessHook = (entry) => (entry.hooks ?? []).some((h) => /\/ai-harness\/hooks\//.test(h.command ?? ""));

const frag = fragmentFile ? JSON.parse(fs.readFileSync(fragmentFile, "utf8")) : {};
const wanted = { arrays: {}, scalars: {} }; // what the fragment asks for, by dotted key
const collect = (node, path) => {
  for (const [k, v] of Object.entries(node)) {
    const p = [...path, k];
    if (p[0] === "$schema" || p[0] === "hooks") continue;
    if (Array.isArray(v)) wanted.arrays[p.join(".")] = v;
    else if (v && typeof v === "object") collect(v, p);
    else wanted.scalars[p.join(".")] = v;
  }
};
collect(frag, []);

// 1. Take out what the harness added last time and no longer wants. Values it still wants stay
//    where they are, so re-running changes nothing.
for (const [key, values] of Object.entries(prev.arrays)) {
  const path = key.split(".");
  const cur = get(s, path);
  const keep = wanted.arrays[key] ?? [];
  if (!Array.isArray(cur)) continue;
  const left = cur.filter((v) => !values.includes(v) || keep.includes(v));
  if (left.length) set(s, path, left);
  else unset(s, path); // the harness created this list; don't leave an empty one behind
}
for (const key of prev.scalars) if (!(key in wanted.scalars)) unset(s, key.split("."));
for (const event of Object.keys(s.hooks ?? {})) s.hooks[event] = s.hooks[event].filter((e) => !isHarnessHook(e));

// 2. Add the fragment. Record as harness-owned what it added now or had added before.
const added = { arrays: {}, scalars: [] };
for (const [key, values] of Object.entries(wanted.arrays)) {
  const path = key.split(".");
  const cur = get(s, path) ?? [];
  const mine = values.filter((v) => !cur.includes(v) || (prev.arrays[key] ?? []).includes(v));
  set(s, path, [...cur, ...values.filter((v) => !cur.includes(v))]);
  if (mine.length) added.arrays[key] = mine;
}
for (const [key, value] of Object.entries(wanted.scalars)) {
  const path = key.split(".");
  if (get(s, path) === undefined) { set(s, path, value); added.scalars.push(key); }
  else if (prev.scalars.includes(key)) added.scalars.push(key);
}
if (fragmentFile) {
  s.hooks ??= {};
  for (const [event, entries] of Object.entries(frag.hooks)) s.hooks[event] = [...(s.hooks[event] ?? []), ...entries];
}
for (const event of Object.keys(s.hooks ?? {})) if (!s.hooks[event].length) delete s.hooks[event];
prune(s);
fs.writeFileSync(file, JSON.stringify(s, null, 2) + "\n");
if (fragmentFile) fs.writeFileSync(recordFile, JSON.stringify(added, null, 2) + "\n");
else fs.rmSync(recordFile, { force: true });
EOF
}

remove_manifest_files() { # keep-list-file-or-empty
  [ -f "$manifest" ] || return 0
  while IFS= read -r old; do
    [ -n "$old" ] || continue
    case "$old" in /* | *..*) continue ;; esac # never follow odd paths
    if [ -n "${1:-}" ] && grep -Fxq "$old" "$1"; then continue; fi
    [ -e "$root/$old" ] && { rm -rf "${root:?}/$old"; removed+=("$old"); }
  done <"$manifest"
  return 0
}

removed=()
if $uninstall; then
  [ -f "$settings" ] && settings_merge ""
  remove_manifest_files ""
  if [ -f "$tools/pnpm-cooldown" ]; then
    if pnpm config delete --global minimumReleaseAge >/dev/null 2>&1; then
      echo "Removed pnpm's global 7-day cooldown (the harness had set it)."
    else
      echo "Couldn't remove pnpm's 7-day cooldown (pnpm didn't run); remove it with: pnpm config delete --global minimumReleaseAge"
    fi
  fi
  rm -rf "$tools/hooks" "$tools/scripts" "$tools/state" "$manifest" "$tools/source" "$tools/pnpm-cooldown"
  echo "Harness removed from $root (${#removed[@]} files, plus its hooks and settings)."
  [ -d "$tools/lessons" ] && echo "Your captured lessons are kept in $tools/lessons/. Delete that folder if you don't want them."
  rmdir "$tools" 2>/dev/null || true
  echo "Restart open Claude Code sessions."
  exit 0
fi

# 0. Third-party skills are fetched from their authors, not committed here.
if [ "$(cat "$here/vendor/.stamp" 2>/dev/null)" != "$(git hash-object "$here/vendor.tsv")" ]; then
  echo "Fetching third-party skills pinned in vendor.tsv..."
  "$here/scripts/vendor-skills.sh" || { echo "error: could not fetch skills (needs git and github.com)" >&2; exit 1; }
fi

# 1. Stage exactly what should exist under ~/.claude, with @HARNESS@ replaced by the real path.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
for unit in core ${packs[@]+$(printf 'packs/%s ' "${packs[@]}")}; do
  for d in "$here/$unit/.claude" "$here/vendor/$unit/.claude"; do
    [ -d "$d" ] && cp -R "$d/." "$stage/"
  done
done
# Settings: the core's, plus one fragment per adapter (ai-harness/adapters/<name>.settings.json),
# combined into one: lists are joined without duplicates, objects merged. The fragments themselves
# aren't installed.
node - "$stage.settings.json" "$stage/settings.json" "$stage"/ai-harness/adapters/*.settings.json <<'EOF'
const fs = require("fs");
const [out, ...files] = process.argv.slice(2);
const merge = (a, b) => {
  if (Array.isArray(a) && Array.isArray(b)) return [...a, ...b.filter((x) => !a.includes(x))];
  if (a && b && typeof a === "object" && typeof b === "object") {
    const m = { ...a };
    for (const [k, v] of Object.entries(b)) m[k] = k in a ? merge(a[k], v) : v;
    return m;
  }
  return a ?? b;
};
const combined = files.filter((f) => fs.existsSync(f)).map((f) => JSON.parse(fs.readFileSync(f, "utf8"))).reduce(merge, {});
fs.writeFileSync(out, JSON.stringify(combined, null, 2) + "\n");
EOF
rm -f "$stage/settings.json" "$stage"/ai-harness/adapters/*.settings.json
{ find "$stage" -type f \( -name '*.md' -o -name '*.sh' -o -name '*.mjs' \); echo "$stage.settings.json"; } |
  while IFS= read -r f; do HARNESS_PATH="$tools" perl -pi -e 's/\@HARNESS\@/$ENV{HARNESS_PATH}/g' "$f"; done

# 2. Copy. Skill folders are replaced wholesale so files removed upstream disappear too.
created=() updated=() owned=()
note() { # path existed changed
  if [ "$2" = no ]; then created+=("$1"); elif [ "$3" = yes ]; then updated+=("$1"); fi
}
for skill in "$stage/skills"/*/; do
  [ -d "$skill" ] || continue
  rel="skills/$(basename "$skill")"
  dest="$root/$rel"
  if [ ! -d "$dest" ]; then note "$rel/" no no
  elif diff -rq "$skill" "$dest" >/dev/null 2>&1; then note "$rel/" yes no
  else note "$rel/" yes yes; fi
  rm -rf "$dest"
  mkdir -p "$dest"
  cp -R "$skill." "$dest"
  owned+=("$rel")
done
while IFS= read -r rel; do
  dest="$root/$rel"
  owned+=("$rel")
  if [ ! -e "$dest" ]; then note "$rel" no no
  elif cmp -s "$stage/$rel" "$dest"; then note "$rel" yes no
  else note "$rel" yes yes; fi
  mkdir -p "$(dirname "$dest")"
  cp "$stage/$rel" "$dest"
done < <(cd "$stage" && find . -type f ! -name '.DS_Store' ! -path './skills/*' | sed 's#^\./##' | sort)
chmod +x "$tools"/hooks/*.sh "$tools"/scripts/*.sh

# 3. Remove what a previous install put here but this one no longer ships.
keep=$(mktemp)
printf '%s\n' "${owned[@]}" >"$keep"
remove_manifest_files "$keep"
rm -f "$keep"
printf '%s\n' "${owned[@]}" >"$manifest"
printf '%s\n' "$here" >"$tools/source"

# 4. Settings.
[ -f "$settings" ] && [ ! -f "$settings.before-ai-harness" ] && cp "$settings" "$settings.before-ai-harness"
before=$(cat "$settings" 2>/dev/null || true)
settings_merge "$stage.settings.json"
rm -f "$stage.settings.json"
[ "$before" = "$(cat "$settings")" ] || updated+=("settings.json (harness permissions, sandbox and hooks merged)")

# 5. Supply chain: pnpm refuses package versions published less than 7 days ago, in every project.
# Best effort: a missing or broken pnpm (a Corepack shim with a half-downloaded version, say) is
# reported and skipped, never a reason to fail an install that has already been done.
cooldown=""
if ! command -v pnpm >/dev/null; then
  :
elif ! pnpm --version >/dev/null 2>&1; then
  cooldown="skipped: pnpm is on your PATH but doesn't run (try: pnpm --version). Fix it and re-run to set the 7-day cooldown"
else
  current=$(pnpm config get minimumReleaseAge 2>/dev/null || true)
  if [ -n "$current" ] && [ "$current" != undefined ]; then
    cooldown="pnpm minimumReleaseAge already set ($current minutes); left as is"
  elif pnpm config set --global minimumReleaseAge 10080 >/dev/null 2>&1; then
    : >"$tools/pnpm-cooldown"
    cooldown="set pnpm's global minimumReleaseAge to 10080 (7 days)"
  else
    cooldown="skipped: pnpm config set failed; set it yourself with: pnpm config set --global minimumReleaseAge 10080"
  fi
fi

# 6. Report.
list() { local title=$1; shift; [ $# -gt 0 ] || return 0; echo "$title"; printf '  %s\n' "$@"; }
echo "Harness installed into $root"
[ ${#packs[@]} -gt 0 ] && echo "Packs: ${packs[*]}"
list "Created" ${created[@]+"${created[@]}"}
list "Updated" ${updated[@]+"${updated[@]}"}
list "Removed (no longer shipped)" ${removed[@]+"${removed[@]}"}
[ ${#created[@]} -eq 0 ] && [ ${#updated[@]} -eq 0 ] && [ ${#removed[@]} -eq 0 ] && echo "Everything already up to date"
[ -n "$cooldown" ] && echo "Supply chain: $cooldown"
echo
echo "Next: restart open Claude Code sessions. Nothing needs installing in your projects."
if printf '%s\n' ${packs[@]+"${packs[@]}"} | grep -qx supabase && ! command -v squawk >/dev/null; then
  echo "  - supabase pack: npm i -g squawk-cli, so migrations get linted in projects that don't install it"
fi
exit 0
