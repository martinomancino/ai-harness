#!/usr/bin/env bash
# Re-vendor the third-party skills listed in vendor.tsv.
#
#   scripts/vendor-skills.sh            fetch each skill at its pinned commit (restores pristine copies)
#   scripts/vendor-skills.sh --latest   move every repo to its current default-branch commit and update vendor.tsv
#
# Each skill is copied verbatim into <destination>/.claude/skills/<skill>/. If the skill folder has no
# licence file, the upstream repo's LICENSE is copied in (MIT/Apache require the notice to travel with copies).
# Afterwards: review `git diff`, add a harness-log entry, commit.
# Bash 3.2-compatible (macOS default shell).
set -euo pipefail

cd "$(dirname "$0")/.."
latest=false
[ "${1:-}" = "--latest" ] && latest=true

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
new_tsv="$tmp/vendor.tsv"

checkout() { # repo sha -> prints local dir
  local repo=$1 sha=$2 dir
  dir="$tmp/$(printf '%s' "$repo" | tr '/' '_')"
  if [ ! -d "$dir" ]; then
    git init -q "$dir"
    git -C "$dir" remote add origin "https://github.com/$repo.git"
    if $latest; then
      git -C "$dir" fetch -q --depth 1 origin HEAD
    else
      git -C "$dir" fetch -q --depth 1 origin "$sha"
    fi
    git -C "$dir" checkout -q FETCH_HEAD
  fi
  printf '%s' "$dir"
}

while IFS= read -r line; do
  case "$line" in "#"* | "") printf '%s\n' "$line" >>"$new_tsv"; continue ;; esac
  IFS=$'\t' read -r skill dest repo path sha <<<"$line"
  dir=$(checkout "$repo" "$sha")
  head_sha=$(git -C "$dir" rev-parse HEAD)
  src="$dir/$path"
  [ -f "$src/SKILL.md" ] || { echo "error: $repo@$head_sha has no $path/SKILL.md" >&2; exit 1; }

  target="$dest/.claude/skills/$skill"
  rm -rf "$target"
  mkdir -p "$target"
  cp -R "$src/." "$target/"
  if ! ls "$target" | grep -qi '^licen[cs]e'; then
    if [ -f "$dir/LICENSE" ]; then
      cp "$dir/LICENSE" "$target/LICENSE"
    else
      printf 'Upstream %s ships no LICENSE file. Licence as declared upstream (README / SKILL.md frontmatter).\nSource: https://github.com/%s/tree/%s/%s\n' \
        "$repo" "$repo" "$head_sha" "$path" >"$target/NOTICE"
    fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$skill" "$dest" "$repo" "$path" "$head_sha" >>"$new_tsv"
  printf '  %-34s %s@%s\n' "$skill" "$repo" "${head_sha:0:8}"
done <vendor.tsv

cp "$new_tsv" vendor.tsv
echo "Done. Review with: git diff --stat && git diff vendor.tsv"
