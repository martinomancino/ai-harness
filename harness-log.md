# Harness log

Why each rule, hook, and threshold in this harness exists, and whether it worked.
Kept in the source repository, not installed. Read it (or run `/harness-tune`) when changing the
harness or switching model. One entry per problem; append new attempts under the same problem.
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
- Attempt 2026-11-29 (machine-wide): the gate checks only files Claude edited this session, with the project's own tsc, linter and vitest/jest; type errors count only in edited files.
  - Expected: Claude never finishes with a type, lint or related-test failure in a file it touched; your own uncommitted work and existing errors elsewhere never block it.
  - Observed:
  - Status: active (previous attempt: revised)

## H-2: Over-engineered diffs (single-use abstractions, pass-through layers, defensive noise)
- Seen: 2026-11, Claude Opus 5.5. Evidence: recurring review comments.
- Attempt 2026-11-27: standards.md simplicity rules 1–13; ESLint size limits; Knip; slop-check pattern warnings; `/deep-review` simplicity pass.
  - Expected: `/deep-review` "Simplify" section averages fewer than 2 items per PR within a month.
  - Observed:
  - Status: active
- Attempt 2026-11-29 (machine-wide): harness-owned lint limits and Knip removed with the per-project configs; the simplicity rules, slop-check warnings and the reviewer remain. Size limits now come only from each project's own lint config.
  - Expected: Simplify findings don't rise in projects that have no size limits; if they do, add limits to those projects' configs (a project change, via /harness-tune).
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
  - Expected: fewer "not what I meant" rewrites after `/grill-me`; bug fixes land with a red-then-green loop shown; `/deep-review` finds fewer RLS/index issues in Supabase repos.
  - Observed:
  - Status: active

## H-5: The same correction has to be given more than once; review findings are forgotten after each review
- Seen: 2026-11, Claude Opus 5.5. Evidence: Claude Code's auto memory is machine-local, prose-only, and not loaded into subagents; `/deep-review` output was never kept.
- Attempt 2026-11-28: hooks capture corrections (UserPromptSubmit) and deep-review findings (SubagentStop) into `.claude/lessons/` (gitignored); SessionStart reminds at 5+ items; `/harness-tune` with no argument clusters them with auto-memory feedback and PR review comments and promotes clusters seen twice or more to checks.
  - Expected: a correction given twice gets promoted within one harvest; repeat rate of promoted clusters drops to near zero in later reviews (check the "(recurring)" marks in reviews.md).
  - Observed:
  - Status: active

## H-6: Changes reach the user unreviewed, or the review and its fixes need manual back-and-forth
- Seen: 2026-11, Claude Opus 5.5. Evidence: executor/critic loop used successfully in OpenCode; `/deep-review` required the user to relay findings by hand.
- Attempt 2026-11-29: `executor` agent gated by stop-verify through a frontmatter Stop hook; `/build-review` loops it against a fresh deep-reviewer per round, with disputes, a 3-round cap and an optional 3-critic panel.
  - Expected: most well-specified tasks approved within 2 rounds; disputes upheld twice are rare and genuinely ambiguous; `/deep-review` after a `/build-review` finds no Blockers.
  - Observed:
  - Status: active

## H-7: Agent can install hallucinated or freshly-compromised packages without a prompt
- Seen: 2026-11, harness audit. Evidence: only `pnpm add` asked; `pnpm i <pkg>`, `npx`, `npm i` ran unprompted under sandbox auto-allow; sandbox egress allowed github.com, and `git -C . push` bypassed the push rule.
- Attempt 2026-11-29: ask rules for every install/one-off-run form, `git -C * push *` and `git remote *`; sandbox egress limited to registry.npmjs.org; pnpm `minimumReleaseAge: 10080`; Dependabot 7-day cooldown.
  - Expected: no dependency enters a project without an approval prompt; no install of a version younger than 7 days.
  - Observed:
  - Status: active
- Attempt 2026-11-29 (machine-wide): cooldown moved to pnpm's global config (set by the installer); install ask rules and sandbox egress moved to user settings.
  - Expected: same as before, in every project, with nothing in the repo.
  - Observed:
  - Status: active

## H-8: Credentials committed by the agent (pasted to make an example run, or `git add -A` on an env file)
- Seen: general failure mode of coding agents; nothing in the harness checked written secrets.
- Attempt 2026-11-29: slop-check errors on known key formats in any file, service-role JWTs (decoded) and env files; Betterleaks on PR commits in CI; push protection recommended.
  - Expected: zero real credentials reach a remote; false positives on fake test values handled with the visible allow marker.
  - Observed:
  - Status: active
- Attempt 2026-11-29 (machine-wide): Betterleaks CI step removed with project CI; slop-check's secret rules still run on every edited file.
  - Expected: no credentials in commits Claude prepares; turn on GitHub push protection to cover the rest.
  - Observed:
  - Status: active

## H-9: Database standards (safe migrations, RLS, indexed foreign keys) were prose only
- Seen: 2026-11, harness audit. Evidence: the Stop gate looked only at .ts files.
- Attempt 2026-11-29: Supabase pack `db-check.sh` (Squawk + `supabase db advisors`) run by the gate on .sql changes and in a pack CI workflow.
  - Expected: no locking or breaking migration and no RLS-off table reaches main.
  - Observed:
  - Status: active
- Attempt 2026-11-29 (machine-wide): db-check installed in ~/.claude by the Supabase pack, using the project's or a global squawk; CI workflow removed.
  - Expected: Claude can't finish with a locking or breaking migration it wrote.
  - Observed:
  - Status: active

## H-10: Toolchain drift (ESLint 9 end-of-life; TypeScript 7 released)
- Seen: 2026-11, harness audit.
- Attempt 2026-11-29: Oxlint type-aware (tsgolint) replaces ESLint + typescript-eslint; `tsc` is TypeScript 7 with TypeScript 6 aliased as `typescript` for tools that need the API (dependency-cruiser). Dependabot on the harness repo keeps tool versions current.
  - Expected: Stop gate at least as strict with faster runs; drift caught by Dependabot PRs rather than audits.
  - Observed:
  - Status: active
- Attempt 2026-11-29 (machine-wide): the harness no longer chooses project tools; it uses whatever each project declares.
  - Status: removed

## H-11: Tests written after the code fit the code, not the requirement
- Seen: 2026-11, harness audit. Evidence: `/build-review` let the executor write code and tests together; the critic only saw both at once.
- Attempt 2026-11-29: tests-first phase: acceptance tests as `test.fails` reviewed against the criteria before implementation; slop-check warns on leftover `.fails`; the loop can't pass with one.
  - Expected: every criterion has a test agreed before the code; fewer "tests pass but behaviour is wrong" findings in later rounds.
  - Observed:
  - Status: active

## H-12: Green tests that wouldn't catch a bug
- Seen: 2026-11, harness audit. Evidence: coverage isn't a gate, and the only test-strength check was the reviewer's judgement.
- Attempt 2026-11-29: `scripts/mutate.sh` (Stryker, changed files only) feeds surviving mutants to the critic in `/build-review` and reports the score in CI.
  - Expected: surviving mutants on changed lines fall over time; turn on `--fail-under` in CI once routinely above 70%.
  - Observed:
  - Status: active

## H-13: Commits outside Claude Code skip every gate
- Seen: 2026-11, harness audit. Evidence: hooks run only in Claude sessions; humans, other tools and `--no-verify` bypass them.
- Attempt 2026-11-29: lefthook pre-commit/pre-push; Claude denied `--no-verify`, `-n`, `LEFTHOOK=0`; branch-protection ruleset documented.
  - Expected: nothing reaches main without the gates, whoever wrote it.
  - Observed:
  - Status: active
- Attempt 2026-11-29 (machine-wide): lefthook removed with the per-project layer, at the user's request (the harness must not install anything into projects).
  - Status: removed. Commits outside Claude are again unchecked unless a project sets up its own git hooks and CI.

## H-14: One model family as both author and critic
- Seen: 2026-11, harness audit. Evidence: executor and critic are both Claude, so shared blind spots pass review.
- Attempt 2026-11-29: optional Codex critic in `/build-review --panel` (read-only, findings verified by a Claude critic); optional `pr-review` pack runs the deep-reviewer on every PR.
  - Expected: Codex findings confirmed by the Claude critic at a useful rate; drop it if most are rejected or duplicates.
  - Observed:
  - Status: active
- Attempt 2026-11-29 (machine-wide): the pr-review pack was removed with the per-project layer; the Codex critic in /build-review --panel stays.
  - Status: revised

## H-15: The harness required setup in every project
- Seen: 2026-11-29, Martino. Evidence: expected the harness to improve AI development in any project without installing into it.
- Attempt 2026-11-29 (machine-wide): everything installs into ~/.claude; hooks use each project's own tools; lessons and state live in ~/.claude/ai-harness; settings are merged into user settings and recorded for clean removal.
  - Expected: opening any repo gives the gate, reviewer, loop and learning with zero project files; `git status` stays clean after a session.
  - Observed:
  - Status: active

## H-16: Rules adopted on judgement, without measuring them
- Seen: 2026-11-30, review of Harness² (arXiv:2610.14224). Evidence: /harness-tune proposed checks from clustered lessons with no test of what they'd catch or wrongly flag.
- Attempt 2026-11-30: `probe.mjs` replays a candidate line rule or command over recorded-case and near-miss examples and the last 100 commits; /harness-tune must probe, judge each hit, and put the numbers in the Expected line.
  - Expected: fewer promoted checks revised or removed for false positives; every new check entry carries probe numbers.
  - Observed:
  - Status: active

## H-17: The gate ran tests differently from the project
- Seen: 2026-11-30, a Medusa project. Evidence: the Stop gate called `jest --findRelatedTests` directly, without the `TEST_TYPE` and `NODE_OPTIONS` the project's scripts set, so integration tests needing a database were picked up and failed in setup; Claude correctly refused to edit the Jest config to get past it.
- Attempt 2026-11-30: related tests run through the package's `test:unit` or `test` script with its env and flags; scripts that aren't a single Jest/Vitest command are skipped, not guessed.
  - Expected: no gate failures caused by test setup rather than code; integration tests stay out of the gate wherever the project's fast script excludes them.
  - Observed:
  - Status: active

## H-18: The gate only understood JavaScript and TypeScript
- Seen: 2026-11-30, Martino. Evidence: asked for a harness that isn't stack-focused; tool detection, install guards, sandbox egress and most slop-check rules assumed a Node project.
- Attempt 2026-11-30: stack-neutral hooks plus adapters (node, python; supabase in its pack), each with a settings fragment the installer merges; slop-check rules split into universal and per-language via languages.mjs. Documented interface with a worked Go example.
  - Expected: adding a stack touches only an adapter, its settings fragment and languages.mjs, never the hooks; Node behaviour unchanged (same self-tests pass).
  - Observed:
  - Status: active

## H-19: The gate blamed Claude for problems it didn't cause
- Seen: 2026-12-01, a Supabase edge function. Evidence: the Stop gate blocked three times on 66 pre-existing `no-explicit-any` errors in a 2,000-line file Claude had edited and then restored to its committed version; Claude could do nothing about them.
- Attempt 2026-12-01: hold the line. A pre-edit hook records each file's lint errors and formatting, and each TypeScript program's type errors, before Claude's first edit; the gate counts only new problems (matched by rule, message and code, not line number), skips files restored to their baseline, never blocks twice on an unchanged result, and no longer auto-fixes or reformats unformatted files.
  - Expected: no gate failures on problems that predate Claude's change; new type errors at untouched call sites now caught; diffs in legacy files contain only Claude's intended changes.
  - Observed:
  - Status: active

## H-20: Nothing covered security, performance, observability or launch readiness in depth
- Seen: 2026-12-03, comparison with addyosmani/agent-skills. Evidence: the gate and the reviewer check correctness and simplicity; the standards state security and data rules as one-liners, with no workflow for how to apply them, no performance method, nothing on instrumentation, and no release decision.
- Attempt 2026-12-03: vendored seven Addy skills to the core (security-and-hardening, performance-optimization, observability-and-instrumentation, shipping-and-launch, deprecation-and-migration, ci-cd-and-automation, source-driven-development) and two to the React pack (accessibility-engineering, frontend-ui-engineering), plus four reviewer personas used as lenses by `/ship`. Each lens runs inside the read-only deep-reviewer, because the upstream personas have every tool. Rejected the overlapping skills (see docs/skills.md).
  - Expected: `/ship` and the reviews it runs raise security, test-gap, performance and accessibility findings that `/deep-review` alone missed. If after a month of use the lens reviewers mostly repeat the general reviewer, drop the lenses that add nothing.
  - Observed:
  - Status: active

## H-21: Multi-task work had no loop, so a plan meant one prompt per task
- Seen: 2026-12-03, Addy Osmani's loop engineering (`/build auto`, the autonomy ladder). Evidence: `/build-review` builds one task; a spec with several slices needed the user to start each one by hand, and nothing kept progress between sessions.
- Attempt 2026-12-03: `/build-plan` approves a plan of at most 10 tasks once, runs each through build-review's loop, commits per task, keeps state per branch in ~/.claude/ai-harness/lessons/<project>/plans/, pauses each risky task for sign-off, stops on anything unsettled, and ends with a whole-branch review. Autonomy only where the gate and a fresh critic can verify.
  - Expected: plans finish with one approval and a pause only at risky tasks or real blockers; no task committed without critic approval and a green gate; a blocked plan does nothing when re-run without an answer.
  - Observed:
  - Status: active

## H-22: Vendored skills could compete for the same request
- Seen: 2026-12-03, vetting Addy's 26 skills against the ones already installed. Evidence: several duplicated existing skills under different names (interview-me and grilling, test-driven-development and diagnosing-bugs, api-and-interface-design and codebase-design); with more collections, which skill runs becomes a coin toss.
- Attempt 2026-12-03: `scripts/skill-overlap.mjs` scores every pair of model-invocable skills by TF-IDF cosine of name plus description; test/run.sh fails above 0.20 unless the pair is allow-listed with a reason. Calibrated: the rejected Addy skills score 0.21 to 0.34 against what they duplicate; the kept set peaks at 0.19, apart from two allowed pairs.
  - Expected: a `vendor-skills.sh --latest` or a new collection that introduces a competing description fails the tests before install. Lexical only: a duplicate in different words still needs reading.
  - Observed:
  - Status: active
