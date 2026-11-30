# Harness log

Why each rule, hook, and threshold in this harness exists, and whether it worked.
Not loaded into every session. Read it (or run `/harness-tune`) when changing the harness or
switching model. One entry per problem; append new attempts under the same problem.
Never delete an entry, even when its rule is removed: the record of what failed is the point.

Format:

## H-<n>: <the problem, as observed behaviour>
- Seen: <date>, <model>, <repo>. Evidence: <PR / review finding / session>
- Attempt <date>: <what changed, which files>
  - Expected: <observable effect, and how you'll check it>
  - Observed: <filled in later: what actually happened>
  - Status: active | revised | removed

---

## H-1: Agent stops with type errors or failing tests and reports "done"
- Seen: 2026-11, Claude Opus 5.5, all repos. Evidence: original blueprint's Stop hook exited 1, which doesn't block.
- Attempt 2026-11-27: `stop-verify.sh` runs typecheck, lint, arch, slop-check, and related tests; exit 2 blocks; gives up after 3 retries.
  - Expected: no session ends with a red `pnpm verify`; CI failures from agent PRs drop to near zero.
  - Observed:
  - Status: active

## H-2: Over-engineered diffs (single-use abstractions, pass-through layers, defensive noise)
- Seen: 2026-11, Claude Opus 5.5. Evidence: recurring review comments.
- Attempt 2026-11-27: standards.md simplicity rules 1–13; ESLint size limits; Knip; slop-check pattern warnings; `/staff-review` simplicity pass.
  - Expected: `/staff-review` "Simplify" section averages fewer than 2 items per PR within a month.
  - Observed:
  - Status: active

## H-3: Agent makes checks pass by weakening them
- Seen: general failure mode of coding agents.
- Attempt 2026-11-27: `ask` permission on gate config edits; slop-check errors on `.only`, `.skip`, reasonless `eslint-disable`, double casts; warning on deleted tests.
  - Expected: no gate-config change lands without a log entry here.
  - Observed:
  - Status: active

## H-4: Gaps the harness doesn't cover: misaligned plans, unstructured debugging, slow architectural decay, missing stack knowledge
- Seen: 2026-11, Claude Opus 5.5. Evidence: harness review against mattpocock/skills, Supabase and Vercel skill sets.
- Attempt 2026-11-27: vendored skills pinned in `vendor.tsv` (grill-me, diagnosing-bugs, improve-codebase-architecture, handoff; Supabase and React packs). Skipped full frameworks (Superpowers, Addy Osmani) as competing workflows.
  - Expected: fewer "not what I meant" rewrites after `/grill-me`; bug fixes land with a red-then-green loop shown; `/staff-review` finds fewer RLS/index issues in Supabase repos.
  - Observed:
  - Status: active
