#!/usr/bin/env bash
# Fetch the third-party skills and reviewer personas listed in vendor.tsv into vendor/ (gitignored).
# A path ending in .md is a persona: it goes to ai-harness/personas/, where /ship uses it as a lens.
#
#   scripts/vendor-skills.sh            fetch each skill at its pinned commit
#   scripts/vendor-skills.sh --latest   move every repo to its current default-branch commit and update vendor.tsv
#
# The skills are not committed to this repo: they belong to their authors and are fetched from them,
# unchanged, at the commit vendor.tsv pins. install.sh runs this automatically when vendor/ is
# missing or vendor.tsv has changed. If a skill folder ships no licence file, the upstream repo's
# LICENSE is copied in, because MIT and Apache require the notice to travel with copies.
# Needs git and network access to github.com. Bash 3.2-compatible (macOS default shell).
set -euo pipefail

cd "$(dirname "$0")/.."
latest=false
[ "${1:-}" = "--latest" ] && latest=true

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
new_tsv="$tmp/vendor.tsv"
out="$tmp/vendor"

checkout() { # repo sha -> prints local dir
  local repo=$1 sha=$2 dir
  dir="$tmp/src/$(printf '%s' "$repo" | tr '/' '_')"
  if [ ! -d "$dir" ]; then
    git init -q "$dir"
    git -C "$dir" remote add origin "https://github.com/$repo.git"
    if $latest; then git -C "$dir" fetch -q --depth 1 origin HEAD
    else git -C "$dir" fetch -q --depth 1 origin "$sha"; fi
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

  case "$path" in
    *.md) # a reviewer persona: one file, used as a lens by the harness's read-only reviewer
      [ -f "$src" ] || { echo "error: $repo@$head_sha has no $path" >&2; exit 1; }
      target="$out/$dest/.claude/ai-harness/personas"
      mkdir -p "$target"
      cp "$src" "$target/$skill.md"
      licence="$target/$skill.LICENSE" notice="$target/$skill.NOTICE" shipped="" ;;
    *)
      [ -f "$src/SKILL.md" ] || { echo "error: $repo@$head_sha has no $path/SKILL.md" >&2; exit 1; }
      target="$out/$dest/.claude/skills/$skill"
      mkdir -p "$target"
      cp -R "$src/." "$target/"
      licence="$target/LICENSE" notice="$target/NOTICE"
      shipped=$(find "$target" -maxdepth 1 -iname 'licen[cs]e*' -print -quit) ;;
  esac
  if [ -z "$shipped" ]; then
    if [ -f "$dir/LICENSE" ]; then
      cp "$dir/LICENSE" "$licence"
    else
      printf 'Upstream %s ships no LICENSE file. Licence as declared upstream (README / SKILL.md frontmatter).\nSource: https://github.com/%s/tree/%s/%s\n' \
        "$repo" "$repo" "$head_sha" "$path" >"$notice"
    fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$skill" "$dest" "$repo" "$path" "$head_sha" >>"$new_tsv"
  printf '  %-34s %s@%s\n' "$skill" "$repo" "${head_sha:0:8}"
done <vendor.tsv

# Swap in only after every fetch succeeded, so a failed run never leaves a half-filled vendor/.
cp "$new_tsv" vendor.tsv
rm -rf vendor
mv "$out" vendor
git hash-object vendor.tsv >vendor/.stamp
$latest && echo "vendor.tsv updated. Review the skills you'll be installing: git diff vendor.tsv, then read vendor/."
exit 0
