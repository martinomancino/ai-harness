# ai-harness

One Claude Code setup for every project: simple, solid code, checked by tools rather than promises.
This repo is the canonical copy. `install.sh` puts it on your machine and into projects; re-running it
updates them.

## Install

**Once per machine.** Skills, the reviewer agent and the standards go into `~/.claude`, so they work in
every project you open with Claude Code on this machine:

```bash
./install.sh --user supabase react
```

**Once per project.** Enforcement has to live in the repo, because it runs the repo's own tools:
hooks, settings, lint/architecture/dead-code configs, CI, slop-check, and the pack rules:

```bash
./install.sh ~/code/fiaby --lean supabase react
./install.sh ~/code/dentalflow --lean supabase
./install.sh ~/code/nursery-sync --lean
```

Drop `--lean` for a repo you also use from Claude Code on the web: cloud sessions don't read
`~/.claude` from your machine, so that repo needs its own copy of the skills, agent and standards.
(If both are installed, the machine's skills win on name clashes, and the standards load twice.)

Packs: `supabase` (Supabase/Postgres repos), `react` (repos with a React UI). Installing a pack's skills
machine-wide is safe: they only trigger on matching work. The pack *rules* stay per project, because
their file filters (`*.sql`, `*.tsx`) are only documented for project rules. Needs `jq` and Node 18+.

## Layout

```text
install.sh                  --user: into ~/.claude; <project> [--lean]: into a repo
vendor.tsv                  third-party skills: source repo, path, pinned commit
scripts/vendor-skills.sh    re-fetches them at the pinned commit, or --latest to update
core/                       goes into every project
  CLAUDE.md                     per-project template: purpose, commands, layout, gotchas
  .claude/rules/standards.md    universal engineering standards, loaded every session
  .claude/settings.json         permissions, sandbox, hooks
  .claude/hooks/                post-edit (format + lint) and stop-verify (the gate)
  .claude/agents/               staff-reviewer: read-only, skeptical, fresh context
  .claude/skills/               own: staff-review, harness-tune; vendored: see below
  .claude/harness-log.md        why each rule exists and whether it worked
  eslint.config.mjs, .dependency-cruiser.cjs, knip.json, tsconfig.base.json
  scripts/slop-check.mjs        diff heuristics linters miss
  .github/workflows/verify.yml  the same gates in CI
packs/supabase/             rules (loads on SQL/db files) + 2 Supabase skills
packs/react/                rules (loads on .tsx/.jsx) + 3 UI skills
```

**What the installer overwrites.** Files the harness owns (standards, hooks, reviewer agent, the skill
folders it ships, slop-check, tsconfig.base, pack rules) are always replaced, and anything it stopped
shipping is removed, tracked in `ai-harness.manifest`. Per-project files (CLAUDE.md, settings.json,
harness-log, ESLint/dependency-cruiser/Knip configs, CI) are only created when missing. Your own
skills, agents, rules and `~/.claude/settings.json` are never touched. Nothing is committed: check
`git diff` in the project.

## First install in a project

1. `./install.sh <project> --lean [packs]`, then add the dev dependencies it prints.
2. Fill in `CLAUDE.md`. Set real folder paths in `.dependency-cruiser.cjs` and the entry file in `knip.json`.
   In `tsconfig.json`: `"extends": "./tsconfig.base.json"`.
3. Run `pnpm verify`. Fix or baseline what it finds **before** relying on the hooks, or every session
   will start by failing on old code.
4. Commit.

The hooks and CI call these package.json scripts (the installer adds any that are missing):
`typecheck`, `lint`, `format`, `format:check`, `test`, `test:related`, `arch`, `deadcode`, `slop`, `verify`.
Swap what's behind a script freely; the harness only cares about the names.

## The loop

| When | Do |
| --- | --- |
| The task is fuzzy or has several ways to go | `/grill-me` until every decision is settled |
| Before a non-trivial change | `/plan <task>` (built-in plan mode: edits are blocked by the tool) |
| While Claude works | hooks format + lint every edit; the Stop hook runs typecheck, lint, arch, slop-check, related tests before Claude can finish |
| Something's broken | say "debug this": `diagnosing-bugs` builds a failing loop before any theory |
| Before pushing | `/staff-review`; built-in `/simplify` to apply cleanups; `/code-review high` for risky changes |
| UI change (React pack) | `/web-design-guidelines <files>`; `webapp-testing` checks it in a real browser |
| Session getting long | `/handoff <what's next>`, then start fresh |
| Monthly | `/improve-codebase-architecture`, then `/harness-tune "monthly"` |
| Agent repeats a mistake, or you switch model | `/harness-tune "<what happened>"` |

## Skills

Own skills live in `core/.claude/skills/`. The others are copied verbatim from upstream at the commit in
`vendor.tsv`, with their licence file alongside. You trigger the ones marked *you*; Claude
triggers the rest when the task fits.

| Skill | Source | Trigger | Why it's here |
| --- | --- | --- | --- |
| staff-review | own | you | Fresh-context, read-only review: correctness, over-engineering, test quality, scale, gate tampering |
| harness-tune | own | you | Changes the harness from evidence in `harness-log.md`, preferring checks over prose |
| grill-me + grilling | mattpocock/skills | you | Interviews you round by round, with a recommended answer for each question, until no decision is left assumed. Fixes "it built the wrong thing" |
| diagnosing-bugs | mattpocock/skills | Claude | Refuses to theorise until there's a fast command that goes red on the bug; then 3–5 falsifiable hypotheses, tagged debug logs, regression test, cleanup |
| improve-codebase-architecture | mattpocock/skills | you | Repo-wide survey of shallow modules and leaky seams, as an HTML report, focused on recent hot spots. Catches the decay per-diff checks can't see |
| codebase-design, domain-modeling | mattpocock/skills | Claude | Used by the above: deep-module vocabulary and the deletion test; keeps `GLOSSARY.md` and ADRs (created only when needed) |
| handoff | mattpocock/skills | you | Writes a handoff doc to the temp dir so a fresh session continues without the old context |
| supabase | supabase/agent-skills | Claude | Official. Security checklist for RLS traps (views bypassing RLS, UPDATE needing SELECT, `user_metadata` in policies, SECURITY DEFINER), CLI and schema workflow, checks docs before trusting memory |
| supabase-postgres-best-practices | supabase/agent-skills | Claude | Official. Indexing, connections, RLS performance, locking, pagination, N+1, each with wrong/right SQL |
| vercel-react-best-practices | vercel-labs/agent-skills | Claude | 70 React performance rules by impact. In Vite SPAs (Lovable) the server-side rules mostly don't apply; rendering, data fetching and bundle rules do |
| web-design-guidelines | vercel-labs/agent-skills | you | Accessibility/UX audit in `file:line` format. Rules bundled as a checksummed snapshot; no network fetch |
| webapp-testing | anthropics/skills | Claude | Drives the app with Playwright to verify UI changes. Needs Python 3 and `pip install playwright && playwright install chromium` |

Deliberately not included: Superpowers and Addy Osmani's agent-skills (full workflows that compete with
this one), Karpathy guidelines (already covered by `standards.md`), Matt Pocock's ticket and
issue-tracker flows (built for teams), Vercel composition patterns (pushes compound-component
abstractions into app code).

### Updating vendored skills

```bash
scripts/vendor-skills.sh --latest    # moves every skill to upstream HEAD, rewrites vendor.tsv
git diff                             # read what changed: skills are instructions your agent will follow
```

Keep what you trust, add a harness-log entry, commit, then re-run `./install.sh --user` and the
project installs.
`scripts/vendor-skills.sh` with no flag restores the pinned versions.

## What enforces what

| Concern | Mechanism |
| --- | --- |
| Type safety, no `any`, no `@ts-ignore`, no lying casts | `tsc` strict flags + `typescript-eslint` strictTypeChecked |
| Floating promises, non-exhaustive switches | ESLint (type-aware) |
| Over-complicated functions | ESLint: complexity 10, depth 3, params 4, 60 lines/function, 300 lines/file |
| N+1 queries | ESLint `no-await-in-loop` + reviewer + Postgres skill |
| Layering, cycles, one DB layer, one LLM gateway | dependency-cruiser |
| Dead code, unused exports and deps left behind | Knip |
| `.only`, `.skip`, reasonless `eslint-disable`, double casts | slop-check errors (block the Stop hook and CI) |
| Single-use abstractions, barrels, tiny files, classes, pattern names, defensive `?.`, try/catch sprawl, mocking own modules, snapshots, untested changes, new deps, big diffs | slop-check warnings (to the reviewer and the CI summary) |
| Agent weakening the gates | `ask` permission on config edits + slop-check warning + harness-log check |
| Simplicity judgement, test quality, scalability, security | `/staff-review` |
| Secrets and destructive commands | sandbox (the real boundary) + deny/ask rules (speed bumps) |

Coverage percentage is deliberately not a gate: it rewards tests that run code without checking it.
"Source changed with no test changes" and the reviewer's "name a bug these tests would miss" do more.
For a periodic deep check, run Stryker mutation testing on the domain logic.

Thresholds are tight on purpose. When one trips, split the logic; don't raise the number. If a limit
is wrong for a repo, change it through `/harness-tune` with a log entry, not mid-feature.

## Instructions: three layers

| File | Scope |
| --- | --- |
| `standards.md` (`~/.claude/rules/`, or the project's `.claude/rules/`) | Every project, any stack. Change it here, then re-install |
| `.claude/rules/supabase.md`, `react.md` | Projects with that pack; load only when matching files are touched |
| `CLAUDE.md` | This repo only. Wins over the standards when they conflict |

## The harness log

From arXiv 2611.18856 (Yu et al., "Self-Improvement Memory"): carrying a harness to a new model or
codebase works better with a record of *why* each change was made and what it did, failures
included, than with the harness alone. `harness-log.md` is that record: one entry per problem, every
attempt with its expected and observed effect. It isn't loaded every session; `/harness-tune` reads
it in full. slop-check warns when harness files change without a log entry.

## Known limits

- The tooling (ESLint, Knip, dependency-cruiser, slop-check) is JS/TS. The standards and skills aren't.
- Deny rules match command text; `/bin/rm` or `bash -c` gets past them. The sandbox is the real boundary.
  If `pnpm install` can't write to its store inside the sandbox, run installs yourself.
- slop-check is heuristic. Only its errors block; warnings are prompts to look.
- The Stop hook covers changed files; repo-wide breakage is caught by CI.
- The scripts and configs are tested. Hook, sandbox and skill behaviour inside a live Claude Code
  session should be checked once on your machine.
