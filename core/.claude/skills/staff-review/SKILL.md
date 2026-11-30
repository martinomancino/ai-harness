---
name: staff-review
description: Fresh-context Staff-level review of the current change for correctness, over-engineering and AI slop, test quality, and scalability. Run before pushing.
context: fork
agent: staff-reviewer
disable-model-invocation: true
argument-hint: "[focus, e.g. 'the webhook handler']"
allowed-tools: Bash(node @HARNESS@/scripts/slop-check.mjs *) Bash(bash @HARNESS@/scripts/lessons.sh *) Bash(pnpm test *) Bash(pnpm exec vitest *)
---

Review the current change: everything in the working tree (including untracked files) compared
with the merge-base of `origin/main` (or `main`). Get the full diff yourself with
`git diff $(git merge-base origin/main HEAD)` and `git status --short`.

Extra focus from the author, if any: $ARGUMENTS

## Deterministic signals

!`cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" && node "@HARNESS@/scripts/slop-check.mjs" --report`

## Changed files

!`git status --short 2>/dev/null || echo "not a git repository"`
