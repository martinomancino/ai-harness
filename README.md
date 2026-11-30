# ai-harness

A Claude Code setup that keeps AI-written code simple and correct by **checking** it, not by asking nicely.

Coding agents are fast and fluent. They also over-build: interfaces with one implementation, wrappers
that only forward calls, defensive null checks everywhere, tests that mock the code under test. And when
a check fails they'll sometimes make it pass by weakening it. Prompts reduce this. They don't stop it.

This harness turns as many rules as possible into checks that run on every edit and before the agent
is allowed to say "done". It adds a fresh-context reviewer for what tools can't judge, and a log of
why every rule exists, so the setup improves on evidence rather than vibes.

```mermaid
flowchart LR
    G["/grill-me<br/>settle the design"] --> P["/plan<br/>read-only plan"]
    P --> E["Claude edits"]
    E -- every edit --> H1["format + lint<br/>errors go back to Claude"]
    H1 --> E
    E -- "tries to finish" --> H2{"Stop gate<br/>types · lint · architecture<br/>slop-check · related tests"}
    H2 -- fail --> E
    H2 -- pass --> R["/staff-review<br/>fresh, skeptical reviewer"]
    R --> CI["CI runs the same gates"]
```

## What's in it

- **Standards** that hold in any stack: simplicity rules you can check (no abstraction before the third
  use; inline anything that only forwards; reach the real work in two hops), plus correctness, data,
  testing and LLM-feature rules. [`standards.md`](core/.claude/rules/standards.md)
- **Hooks.** After each edit the file is formatted and linted, and errors go straight back to the agent.
  Before it can finish, a gate runs typecheck, lint, architecture rules, slop-check and the related
  tests. A failure means it isn't done. [How it works](docs/how-it-works.md)
- **Checks that target AI habits.** TypeScript 7 strict mode, type-aware Oxlint with size and complexity
  limits, dependency-cruiser layering, Knip for dead code, and `slop-check`, a dependency-free diff
  scanner. It blocks disabled tests, unexplained suppressions, double casts and committed credentials, and
  flags single-use abstractions, barrel files, defensive noise and untested changes. [All checks](docs/checks.md)
- **Supply-chain and data safety.** Every package install asks first, pnpm refuses versions younger than
  7 days, sandboxed commands can only reach the npm registry, and CI pins every action to a commit and
  audits its own workflows. In Supabase repos, migrations are linted for locking and breaking changes, and
  the schema is checked for RLS and index problems before Claude can finish.
- **A reviewer that didn't write the code.** `/staff-review` runs a read-only subagent with fresh context,
  told to assume the change is over-built and to prove it either way.
- **An executor/critic loop, tests first.** `/build-review <task>` has an executor write the acceptance
  tests as expected failures, a critic check them against the criteria, then the executor build the
  change (it can't finish until the checks pass). A fresh critic each round, armed with mutation-testing
  results, reviews until it approves, 3 rounds run out, or they reach a disagreement only you can settle.
  `--panel` adds critics, including Codex from a different model family when it's installed.
  [How](docs/how-it-works.md#the-executorcritic-loop)
- **Mutation testing on changed code.** Stryker plants small bugs in the lines you changed and lists
  each one no test caught, so "tests pass" also means "tests would notice". [Checks](docs/checks.md#mutation-testing)
- **The same bar outside Claude.** Git hooks (lefthook) run the fast checks on every commit and the slow
  ones on push, whoever commits; Claude can't skip them with `--no-verify`. An optional pack runs the
  same reviewer on every pull request in GitHub Actions. [PR review](docs/how-it-works.md#pr-review)
- **A harness log.** Every rule records the problem it targets, what it was expected to do and what
  happened. `/harness-tune` reads it before changing anything, which matters most after a model switch.
- **Learning from mistakes.** Hooks capture your corrections and every review's findings. `/harness-tune`
  clusters them with auto memory and PR comments, and promotes anything seen twice into a check, so the
  third time can't happen. [How it learns](docs/learning.md)
- **Curated third-party skills**, fetched from their authors at pinned commits: Matt Pocock's grilling,
  debugging and architecture skills, Supabase's official Postgres skills, Vercel's React skills and
  Anthropic's browser testing. [Which and why](docs/skills.md)

## Quick start

Needs Claude Code, git, Node 18+ and `jq`.

```bash
git clone https://github.com/<you>/ai-harness.git && cd ai-harness

# Once per machine: skills, reviewer and standards into ~/.claude, for every project
./install.sh --user supabase react

# Once per project: hooks, settings, lint/architecture configs, CI
./install.sh ~/code/my-app --lean supabase react
```

Then in the project: install the dev dependencies the installer prints, fill in `CLAUDE.md`, and run
`pnpm verify` until it's green on your existing code before relying on the hooks.

Packs are optional: `supabase` for Supabase/Postgres repos, `react` for React UIs. Drop `--lean` for a
repo you also use from Claude Code on the web, so it carries its own copy of the skills. Re-run the
same commands to update. Full details in [Customizing](docs/customizing.md).

## Daily use

| When | Do |
| --- | --- |
| The task is fuzzy | `/grill-me`: one round of questions at a time, each with a recommended answer |
| Before a non-trivial change | `/plan <task>` (Claude Code's plan mode: edits are blocked by the tool) |
| A well-specified change you want built and reviewed hands-off | `/build-review <task + acceptance criteria>`; `--panel` for more critics, `--no-tests-first` for pure refactors |
| Something's broken | "debug this": no theories until a command reproduces the bug |
| Before pushing | `/staff-review`, then `/simplify` to apply cleanups |
| UI change | `/web-design-guidelines <files>`; `webapp-testing` checks it in a browser |
| Session getting long | `/handoff`, then start fresh |
| Monthly | `/improve-codebase-architecture`, then `/harness-tune "monthly"` |
| Claude says lessons are waiting (5+) | `/harness-tune`: recurring corrections and review findings become checks |
| The agent repeats a mistake, or you switch model | `/harness-tune "<what happened>"` |

## Documentation

- [Philosophy](docs/philosophy.md): the principles and the reasoning behind them
- [How it works](docs/how-it-works.md): instruction layers, the hooks, install modes, the security model
- [Checks](docs/checks.md): every gate, its threshold, and why it exists
- [How it learns](docs/learning.md): from corrections and reviews to checks
- [Skills](docs/skills.md): what's included, what isn't, and how they're kept up to date
- [Customizing](docs/customizing.md): adapting to a stack, writing packs, tuning thresholds

## Repository layout

```text
install.sh                    --user: into ~/.claude · <project> [--lean]: into a repo
vendor.tsv                    third-party skills: repo, path, pinned commit
scripts/vendor-skills.sh      fetches them (install.sh runs it when needed)
core/                         installed everywhere
  .claude/rules/standards.md    universal standards
  .claude/hooks/                post-edit, stop-verify, and lesson capture
  .claude/agents/               staff-reviewer (critic), executor
  .claude/skills/               staff-review, build-review, harness-tune
  .claude/settings.json         permissions, sandbox, hooks
  .claude/harness-log.md        seed entries for each project's log
  CLAUDE.md                     per-project template
  .oxlintrc.json, .dependency-cruiser.cjs, knip.json, tsconfig.base.json
  scripts/slop-check.mjs        the diff scanner
  scripts/mutate.sh, stryker.config.json   mutation testing on changed files
  lefthook.yml                  git hooks for commits made outside Claude
  .github/workflows/verify.yml  CI template: gates, secret scan, workflow audit
  .github/dependabot.yml        pinned actions and dependencies, 7-day cooldown
packs/supabase                rules, migration lint + advisors (db-check.sh, .squawk.toml, CI workflow)
packs/react                   path-scoped rules for React UIs
packs/pr-review               Claude reviews every PR in GitHub Actions (claude-code-action)
test/                         self-test: installer, slop-check and the real hooks on a fixture
```

## Status and limits

The installer, slop-check and hooks have an automated test suite: `test/run.sh --gates` runs the real
tools on a fixture project, and CI runs it on Linux and on macOS's bash 3.2. The Betterleaks scan and the
Supabase advisors need Docker or a running Supabase stack, and the PR review needs a Claude token and
the GitHub App, so those are first exercised on your first PR.
The tooling is JS/TS. The
standards and skills aren't tied to a language, and the hooks only call package.json script names, so
other stacks need their own scripts behind those names. Bash deny rules are speed bumps; the sandbox is
the real boundary. More in [How it works](docs/how-it-works.md#limits).

## Credits

- The harness log follows *Self-Improvement Memory Enables Continual Recursive Self-Improvement*
  (Yu et al., [arXiv:2611.18856](https://arxiv.org/abs/2611.18856)): carrying a harness across models
  works better with a record of why each change was made and what it did.
- Third-party skills belong to their authors and keep their licences:
  [Matt Pocock](https://github.com/mattpocock/skills) (MIT),
  [Supabase](https://github.com/supabase/agent-skills) (MIT),
  [Vercel Labs](https://github.com/vercel-labs/agent-skills) (MIT),
  [Anthropic](https://github.com/anthropics/skills) (Apache-2.0).
  They are fetched from those repos at install time, not redistributed here.

## License

MIT. See [LICENSE](LICENSE). Covers this repo's own files, not the third-party skills it fetches.
