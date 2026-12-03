# Checks

The harness brings one check of its own, slop-check, and runs each project's own tools for the rest,
through an [adapter](adapters.md) per stack: its typecheck, its linter with its config, its test
runner. [The gate](how-it-works.md#the-gate) says exactly when each one runs. This page covers what
the harness itself decides.

## slop-check ([`slop-check.mjs`](../core/.claude/ai-harness/scripts/slop-check.mjs))

A dependency-free script that reads the diff against the merge-base with `main` (including untracked
files) and looks for what linters can't see, because it's about the change rather than the code.

Some rules hold in any language; others catch one language's habits. Which files count as source
and as tests, per language, is in [`languages.mjs`](../core/.claude/ai-harness/scripts/languages.mjs)
(JavaScript/TypeScript and Python today; [adding a language](adapters.md#adding-a-stack)).

**Errors** block the Stop gate. They're narrow enough to have no legitimate use in a diff:

| Pattern | Applies to |
| --- | --- |
| a known credential format: Anthropic, OpenAI, Stripe/Paddle live, AWS, GitHub, Slack, Supabase secret keys, private keys, and JWTs whose payload says `service_role` (the public anon key passes). The value is never printed | **any** file: code, docs, config, SQL |
| a `.env` file in the change (other than `.env.example`) | any |
| focused test: `it.only(`, `describe.only(` | JS/TS tests |
| disabled test: `.skip(`, `.todo(`, `xit(` | JS/TS tests |
| disabled test: `@pytest.mark.skip`, `pytest.skip(` (`skipif` passes: it states a condition) | Python tests |
| `eslint-disable` / `oxlint-disable` without `-- reason`, or for a whole file | JS/TS |
| blanket `# noqa` or `# type: ignore` without a rule or error code | Python |
| double cast: `as unknown as` | TS source |

**Warnings** go to the reviewer. Each is a prompt to look, not a verdict:

| Signal | Threshold | Applies to |
| --- | --- | --- |
| Pattern-named abstraction (`*Manager`, `*Factory`, `*Helper`, `*Util`, `*Wrapper`, `*Impl`, `*Strategy`, `*Builder`, `*Adapter`, `Abstract*`, `Base*`) | any | any language |
| TODO without an issue link | any | any language |
| Source changed with no test changes | more than 20 lines of source | any language |
| Diff size | more than 400 non-test lines, or more than 15 files | any language |
| New tiny source file | under 15 non-blank lines | any language |
| Test file deleted | any | any language |
| Lint, type, test or formatter config, CI workflow or `.claude/` file changed | any | any file |
| Commented-out code | any | JS/TS, Python |
| try/catch or try/except blocks added | more than 3 in a file | JS/TS, Python |
| Expected-failure test left in (`test.fails`, `pytest.mark.xfail`) | any | JS/TS, Python |
| New class; `I`-prefixed interface; new barrel file | any | JS/TS |
| Type assertions added | more than 3 in a file | TS |
| Defensive `?.` / `?? []` / `\|\| {}` | more than 8 in a file | JS/TS |
| `vi.mock`/`jest.mock` of our own modules; snapshot assertions | any | JS/TS tests |
| New dependency in package.json | any | Node projects |

Real output on a change an agent might plausibly write:

```text
slop-check vs main (a1b2c3d4): 3 files, +26/-0
ERRORS
  src/services/storyManager.test.ts:6  focused test (.only) — remove it
  src/services/storyManager.ts:10  lint suppression without `-- reason`
  src/services/storyManager.ts:11  double cast (as unknown as) — fix the types
WARNINGS
  src/services/index.ts  new barrel file — import from the real module
  src/services/storyManager.test.ts:4  mocks our own module — test through the real code, mock only process boundaries
  src/services/storyManager.test.ts:7  snapshot assertion — assert the behaviour that matters instead
  src/services/storyManager.ts:3  I-prefixed interface — usually a one-implementation abstraction
  src/services/storyManager.ts:7  TODO without an issue link
  src/services/storyManager.ts:8  new class — functions + plain data unless this owns state with a lifecycle
  src/services/storyManager.ts:8  pattern-name abstraction — is there more than one implementation today?
  src/services/storyManager.ts  new 11-line file — if it has one caller, keep it next to the caller
```

Modes: `--quiet` prints errors only (the Stop gate), `--report` prints everything and always exits 0
(`/deep-review`), `--base <ref>` sets the comparison point, and file paths limit it to those files
(the gate passes the files Claude edited). Run it yourself from a repo root with
`node ~/.claude/ai-harness/scripts/slop-check.mjs`.

A line containing `slop-check: allow-secret` turns a credential error into a warning, for obviously
fake test values. The marker is in the diff, so the reviewer sees it.

## Typecheck, lint and tests

These are the project's, run on the files Claude edited. For the Node adapter:

- **Typecheck:** the project's `tsc --noEmit -p tsconfig.json` from the nearest `tsconfig.json`,
  counting only errors that weren't there before Claude's first edit, wherever they are. TypeScript
  7's `tsc` works the same way.
- **Lint:** the project's Oxlint, ESLint or Biome, with the project's config, counting only errors
  that weren't in the file before Claude's first edit. They go back to Claude straight after the
  edit, and block it from finishing if they're still there. No automatic fixes: Claude fixes what it
  introduced, and nothing else in the file changes.
- **Tests:** the tests related to the edited files, run through the project's own `test:unit` or `test`
  script with its environment and flags ([details](how-it-works.md#tests-run-the-projects-way)).
  Vitest runs with `--allowOnly=false`, so a focused test can't make a suite look green.

**Coverage percentage is deliberately not a gate.** It rewards tests that execute code without
checking anything. What the harness uses instead:

- slop-check's "source changed with no test changes"
- the standards: test through the public interface, real database for data access, mock only process
  boundaries, every test must fail if the code were wrong
- the reviewer's instruction to name a concrete bug the tests would miss
- mutation testing on the changed code, below

## Mutation testing

[`mutate.sh`](../core/.claude/ai-harness/scripts/mutate.sh).

A green suite says the code ran; it doesn't say the tests would notice if it were wrong. Mutation
testing checks that directly: [Stryker](https://stryker-mutator.io) makes small changes to the source
(`>=` to `>`, `true` to `false`, a body emptied) and runs the tests that cover each one. A mutant the
tests don't kill is a bug they would miss. It's the check most resistant to tests written to pass,
which is the test-quality failure AI agents are most prone to.

`mutate.sh` keeps it fast and focused by mutating only the source files changed against the base
branch (`--base <ref>`, or files as arguments), using per-test coverage so each mutant runs only the
tests that reach it. It uses the project's Stryker: the project needs `@stryker-mutator/core` and the
runner for its tests (`@stryker-mutator/vitest-runner` or `jest-runner`). With no `stryker.config.*`
in the project it passes its settings on the command line and deletes its report afterwards, so it
leaves nothing behind; with one, the project's config wins. It prints the score and every surviving
mutant with its line:

```text
Mutation score on changed code: 10% (1/10 mutants killed)
Bugs these tests would miss:
  src/services/stories.ts:13  not covered by any test: EqualityOperator → age > 18   | return age >= 18;
  src/services/stories.ts:4  survived: ConditionalExpression → true   | if (isAdmin) return …
```

It's report-only by default: in `/build-review` the survivors go to the critic as findings.
`--fail-under <score>` makes it fail below a score, for a project's own CI if you want that. It's not
in the Stop gate: on a large change it takes minutes, and an equivalent mutant (one that changes no
behaviour) needs judgement, which the critic supplies.
Skips cleanly, with a note, when the project has no Stryker or no source file changed.

## Database (Supabase pack: [`db-check.sh`](../packs/supabase/.claude/ai-harness/scripts/db-check.sh))

When Claude edits a file under `supabase/migrations/`, the gate runs two checks:

- **[Squawk](https://squawkhq.com)** lints the migration for operations that lock tables or break
  running clients: index creation without `CONCURRENTLY`, column renames, adding `NOT NULL` without a
  default, missing `lock_timeout`/`statement_timeout`. It uses the project's squawk or a global one
  (`npm i -g squawk-cli`), and the project's `.squawk.toml` if it has one; without a config it skips
  `prefer-robust-stmts`. No squawk installed: skipped with a note.
- **`supabase db advisors`**, if the local stack is running (`supabase start`): Supabase's own
  security and performance lints on the resulting schema (RLS disabled, unindexed foreign keys,
  `SECURITY DEFINER` problems), failing on errors. Skipped with a note when the stack isn't up.

## Supply chain

- **Cooldown:** the installer sets pnpm's global `minimumReleaseAge` to 10080 minutes, so pnpm
  refuses any package version younger than 7 days in every project. Most malicious releases are
  caught and pulled within that window. Tested: pnpm refuses a two-day-old `vite` and resolves an
  unpinned `oxlint` to the newest version older than a week.
- **Installs ask first:** every install form (`pnpm add/i/install/dlx`, `npx`, `npm`, `yarn`, `bun`) is an
  `ask` rule. Content-scoped ask rules still prompt when sandboxed commands are otherwise auto-approved,
  so a hallucinated package name can't be installed without you seeing it.
- **New dependencies** in package.json are a slop-check warning that the reviewer has to look at.

## Probing a new check

Before `/harness-tune` proposes a new check, `probe.mjs` measures it on recorded examples and the last
100 commits, so you see what it catches and what it would wrongly flag. See
[How it learns](learning.md#probe-measure-a-rule-before-adopting-it).

## The reviewer

`/deep-review` covers what no check can, in this order: correctness, simplicity (for every new
function, file, type or parameter: what breaks if it's inlined or deleted?), test quality, scale and
data, and gate tampering. It's read-only, starts from a fresh context with slop-check's output as
leads, reads its own earlier reviews of the project, and reports a verdict (ship / ship after fixes /
rethink) with at most 15 findings, each with `file:line` and a concrete fix.
[`deep-reviewer.md`](../core/.claude/agents/deep-reviewer.md)

The same reviewer runs `/ship`'s specialist reviews. Each one gets a lens, a reviewer persona from
addyosmani/agent-skills (security, tests, web performance, accessibility), and reviews only through
that persona's checklist, still read-only and in the same output format.
[Release check](how-it-works.md#release-check-ship)
