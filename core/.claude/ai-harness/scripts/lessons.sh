#!/usr/bin/env bash
# The lessons the hooks captured for the current project, kept in ~/.claude/ai-harness/lessons/.
#
#   bash ~/.claude/ai-harness/scripts/lessons.sh path        the folder (inbox.md, reviews.md)
#   bash ~/.claude/ai-harness/scripts/lessons.sh reviews [n] the last n lines of earlier reviews (default 200)
set -uo pipefail
. "$(dirname "$0")/../hooks/lib.sh"

root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
dir=$(lessons_dir "$root")
case "${1:-path}" in
  path) printf '%s\n' "$dir" ;;
  reviews) tail -n "${2:-200}" "$dir/reviews.md" 2>/dev/null || echo "(no earlier reviews of this project)" ;;
  *) echo "usage: lessons.sh path | reviews [n]" >&2; exit 1 ;;
esac
