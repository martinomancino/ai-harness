# ai-harness [WIP]

[![test](https://github.com/martinomancino/ai-harness/actions/workflows/test.yml/badge.svg)](https://github.com/martinomancino/ai-harness/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A Claude Code setup that keeps AI-written code simple and correct by **checking** it, not by asking nicely.

Coding agents are fast and fluent. They also over-build: interfaces with one implementation, wrappers
that only forward calls, defensive null checks everywhere, tests that mock the code under test. And when
a check fails they'll sometimes make it pass by weakening it. Prompts reduce this. They don't stop it.

This harness turns as many rules as possible into checks that run on every edit and before the agent
is allowed to say "done". It adds a fresh-context reviewer for what tools can't judge, and a log of
why every rule exists, so the setup improves on evidence rather than vibes.

It's installed **once per machine, into `~/.claude`**, and works in every repo you open. Nothing is
added to your projects: the checks use each project's own tools, through a small adapter per stack.
Node/TypeScript and Python are included; another stack is [one file](docs/adapters.md#adding-a-stack).

```mermaid
flowchart LR
    G["/grill-me<br/>settle the design"] --> P["/plan<br/>read-only plan"]
    P --> E["Claude edits"]
    E -- every edit --> H1["format + lint<br/>errors go back to Claude"]
    H1 --> E
    E -- "tries to finish" --> H2{"Stop gate, on files Claude edited<br/>slop-check · types · lint · related tests"}
    H2 -- fail --> E
    H2 -- pass --> R["/deep-review<br/>fresh, skeptical reviewer"]
    R --> S["/ship<br/>specialist reviewers, GO or NO-GO"]
    R -. "corrections and findings" .-> L["/harness-tune<br/>recurring mistakes become checks"]
```

## What's in it

- **Standards** that hold in any stack: simplicity rules you can check (no abstraction before the third
  use; inline anything that only forwards; reach the real work in two hops), plus correctness, data,
  testing and LLM-feature rules. [`standards.md`](core/.claude/rules/standards.md)
- **A gate Claude can't talk its way past, that only judges Claude's changes.** It records what each
  file looked like before Claude's first edit, then holds the line: Claude can't finish while its
  changes add lint or type errors (anywhere in the program, for types) or break related tests. Errors
  that were already there never count, a file put back as it was drops out, and an unformatted legacy
  file is never reformatted wholesale. [How it works](docs/how-it-works.md#holding-the-line)
- **A stack-neutral core with adapters.** The hooks know no language; each stack is an adapter that
  says which files it owns and which of the project's tools to run on them. Node/TypeScript (tsc,
  Oxlint/ESLint/Biome, Prettier, Vitest/Jest) and Python (ruff) are included, with a documented
  interface for adding more. [Adapters](docs/adapters.md)
- **slop-check**, a dependency-free scanner for AI habits linters miss. It blocks disabled tests,
  unexplained suppressions, double casts and committed credentials, and flags single-use abstractions,
  barrel files, defensive noise and untested changes. [All checks](docs/checks.md)
- **Supply-chain safety, machine-wide.** Every package install asks first, pnpm refuses versions
  younger than 7 days, sandboxed commands can only reach the npm registry, and `.env` files can't be read.
- **A reviewer that didn't write the code.** `/deep-review` runs a read-only subagent with fresh context,
  told to assume the change is over-built and to prove it either way.
- **An executor/critic loop, tests first.** `/build-review <task>` has an executor write the acceptance
  tests as expected failures, a critic check them against the criteria, then the executor build the
  change. A fresh critic each round, armed with mutation-testing results, reviews until it approves,
  3 rounds run out, or they reach a disagreement only you can settle. `--panel` adds critics,
  including Codex from a different model family when it's installed.
  [How](docs/how-it-works.md#the-executorcritic-loop)
- **Whole plans as a loop.** `/build-plan <spec>`: approve the task list once, and each task runs
  through that loop and is committed, with progress on disk so the next run resumes. Risky tasks
  (auth, payments, destructive migrations) wait for your sign-off, and anything the loop can't settle
  stops it rather than being pushed through. [How](docs/how-it-works.md#running-a-plan-build-plan)
- **A release check.** `/ship` runs the project's checks, then read-only reviewers in parallel with
  security, test, performance and accessibility lenses, checks rollout and monitoring, and returns
  GO or NO-GO with a rollback plan. [How](docs/how-it-works.md#release-check-ship)
- **Learning from mistakes.** Hooks capture your corrections and every review's findings, per project.
  `/harness-tune` clusters them with auto memory and PR comments and promotes anything seen twice into
  a check, in the project or in the harness, after probing it on the recorded cases and your last 100
  commits to measure what it catches and what it would wrongly flag. [How it learns](docs/learning.md)
- **A harness log.** Every rule records the problem it targets, what it was expected to do and what
  happened. `/harness-tune` reads it before changing anything, which matters most after a model switch.
- **Curated third-party skills**, fetched from their authors at pinned commits: Matt Pocock's grilling,
  debugging and architecture skills; Addy Osmani's security, performance, observability, launch and
  accessibility skills and reviewer personas; Supabase's official Postgres skills; Vercel's React skills;
  and Anthropic's browser testing. A test checks that no two skills compete for the same requests.
  [Which and why](docs/skills.md)

## Requirements

**To install** (the installer checks these first and tells you how to install anything missing):

| Tool | Why | macOS | Debian/Ubuntu |
| --- | --- | --- | --- |
| git | fetching skills, finding the project, slop-check | `xcode-select --install` | `apt install git` |
| Node 18+ | slop-check, the probe and the settings merge | `brew install node` | `apt install nodejs` |
| jq | the hooks read Claude Code's JSON input | `brew install jq` | `apt install jq` |
| perl | the installer | ships with macOS | ships with Debian/Ubuntu |

Nothing is needed in your projects: the adapters use whatever each one already has.

**Optional**, each switching on one feature:

| Tool | Feature | If missing |
| --- | --- | --- |
| pnpm | the global 7-day cooldown on new package versions | skipped, with a note |
| Stryker in a project (`@stryker-mutator/core` + its runner) | mutation results in `/build-review` | the loop says so and carries on |
| `squawk-cli` (project or global) | migration linting (Supabase pack) | skipped, with a note |
| Supabase CLI + Docker, stack running | Supabase's schema advisors (Supabase pack) | skipped, with a note |
| `codex` CLI, signed in | the cross-model critic in `/build-review --panel` | that critic is skipped |
| Python 3 + Playwright | the `webapp-testing` skill (React pack) | that skill can't run |

## Quick start

```bash
git clone https://github.com/martinomancino/ai-harness.git ~/code/ai-harness
cd ~/code/ai-harness
./install.sh supabase react    # packs are optional; re-run any time to update
```

Restart Claude Code. That's all: open any project and the harness is there. Your existing
`~/.claude/settings.json` is merged, not replaced, and backed up first.

To update, `git pull` and run `./install.sh` again with the same packs. Leaving a pack out removes it.
`./install.sh --uninstall` takes out exactly what it added and keeps your captured lessons.

The gate is as strong as the project's tools. In a TypeScript repo with tsc, a linter and tests, every
edit Claude makes is typechecked, linted and tested. In a stack without an adapter, or a repo without
tools, Claude is held to slop-check, the standards and the reviewer. [What runs where](docs/how-it-works.md#the-gate)

## Daily use

| When | Do |
| --- | --- |
| The task is fuzzy | `/grill-me`: one round of questions at a time, each with a recommended answer |
| Before a non-trivial change | `/plan <task>` (Claude Code's plan mode: edits are blocked by the tool) |
| A well-specified change you want built and reviewed hands-off | `/build-review <task + acceptance criteria>`; `--panel` for more critics, `--no-tests-first` for pure refactors |
| Something's broken | "debug this": no theories until a command reproduces the bug |
| A multi-slice feature with a settled spec | `/build-plan "<spec>"`: approve the tasks once, come back to commits; `/build-plan resume` after a blocker |
| Before pushing | `/deep-review`, then `/simplify` to apply cleanups |
| Before it reaches production | `/ship`: GO or NO-GO, with a rollback plan |
| UI change | `/web-design-guidelines <files>`; `webapp-testing` checks it in a browser |
| Session getting long | `/handoff`, then start fresh |
| Monthly | `/improve-codebase-architecture`, then `/harness-tune "monthly"` |
| Claude says lessons are waiting (5+) | `/harness-tune`: recurring corrections and review findings become checks |
| The agent repeats a mistake, or you switch model | `/harness-tune "<what happened>"` |

[Workflows](docs/workflows.md) walks through a new project, an existing one, a feature and a bug fix.

## Documentation

- [Philosophy](docs/philosophy.md): the principles and the reasoning behind them
- [Workflows](docs/workflows.md): how to use it day to day
- [How it works](docs/how-it-works.md): what's installed where, the hooks and gate, the loop, the security model
- [Adapters](docs/adapters.md): how the gate supports a stack, and how to add one
- [Checks](docs/checks.md): every check, its threshold, and why it exists
- [How it learns](docs/learning.md): from corrections and reviews to checks
- [Skills](docs/skills.md): what's included, what isn't, and how they're kept up to date
- [Customizing](docs/customizing.md): packs, changing rules, making a project's gate stronger, uninstalling

## Repository layout

```text
install.sh                      install, update, --uninstall (into ~/.claude)
harness-log.md                  why each rule exists and whether it worked
vendor.tsv                      third-party skills and reviewer personas: repo, path, pinned commit
scripts/vendor-skills.sh        fetches them (install.sh runs it when needed)
scripts/skill-overlap.mjs       fails the tests if two skills compete for the same requests
core/.claude/                   mirrors ~/.claude
  rules/standards.md              universal standards
  agents/                         deep-reviewer (critic), executor
  skills/                         deep-review, build-review, build-plan, ship, harness-tune
  settings.json                   permissions, sandbox and hooks, merged into yours
  ai-harness/hooks/               post-edit, stop-verify, lesson capture (stack-neutral)
  ai-harness/adapters/            node, python: which tools to run per stack, plus their settings
  ai-harness/scripts/             slop-check, mutation testing, rule probe, lessons
packs/supabase/.claude/         migration rules and an adapter for migrations (Squawk + Supabase advisors)
packs/react/.claude/            path-scoped rules for React UIs
test/                           self-test: installer and real hooks on a fixture project
.oxlintrc.json                  the harness's own lint limits, checked in CI
```

## Status and limits

The installer, settings merge, slop-check and hooks have an automated test suite: `test/run.sh --gates`
runs the real hooks against a fixture project with its own tools, and CI runs it on Linux and on
macOS's bash 3.2. The harness also holds itself to its own rules: CI runs ShellCheck on every script
and Oxlint with the standards' limits (complexity 10, nesting depth 3, 60-line functions) on its
Node scripts. A [two-minute smoke test](docs/customizing.md#smoke-test-in-claude-code) checks the
hooks in a live Claude Code session. The included adapters cover Node/TypeScript fully and Python
for linting; other stacks get slop-check, the standards and the reviewer until they have an adapter.
Edits Claude makes
through shell commands (`sed`, scripts) aren't tracked by the gate. Bash deny rules are speed bumps;
the sandbox is the real boundary. More in [How it works](docs/how-it-works.md#limits).

## Credits

- The harness log follows *Self-Improvement Memory Enables Continual Recursive Self-Improvement*
  (Yu et al., [arXiv:2611.18856](https://arxiv.org/abs/2611.18856)): carrying a harness across models
  works better with a record of why each change was made and what it did.
- `/build-plan` applies Addy Osmani's [loop engineering](https://addyosmani.com/blog/loop-engineering/):
  autonomy only as far as the checks can verify, a checker separate from the maker, state on disk, and
  a person at the expensive decisions.
- Probing a candidate rule before adopting it comes from Harness² (Xu et al.,
  [arXiv:2610.14224](https://arxiv.org/abs/2610.14224)), applied here to your own git history, with
  you approving the result.
- Third-party skills belong to their authors and keep their licences:
  [Matt Pocock](https://github.com/mattpocock/skills) (MIT),
  [Addy Osmani](https://github.com/addyosmani/agent-skills) (MIT),
  [Supabase](https://github.com/supabase/agent-skills) (MIT),
  [Vercel Labs](https://github.com/vercel-labs/agent-skills) (MIT as declared in each skill; the repo
  has no LICENSE file, so a NOTICE recording that travels with the copy),
  [Anthropic](https://github.com/anthropics/skills) (Apache-2.0).
  They are fetched from those repos at install time, not redistributed here.

## License

MIT. See [LICENSE](LICENSE). Covers this repo's own files, not the third-party skills it fetches.
