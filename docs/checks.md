# Checks

Every rule here is enforced by a tool. Where a rule can only be judged by reading the code, it's in
the [standards](../core/.claude/rules/standards.md) and the reviewer's checklist instead.

## TypeScript ([`tsconfig.base.json`](../core/tsconfig.base.json))

`strict`, `noUncheckedIndexedAccess`, `noImplicitOverride`, `noImplicitReturns`,
`noFallthroughCasesInSwitch`, `noUnusedLocals`, `noUnusedParameters`, `useUnknownInCatchVariables`,
`verbatimModuleSyntax`. Projects extend it: `{ "extends": "./tsconfig.base.json" }`.

`noUncheckedIndexedAccess` matters most for agent code: it makes `array[i]` possibly `undefined`, which
stops the "it worked on the example" class of bugs.

`tsc` is **TypeScript 7**, the native compiler (roughly 10x faster, which keeps the Stop gate fast).
TypeScript 7.0 has no programmatic API yet, and dependency-cruiser refuses to run without one, so
projects install both, side by side, as the TypeScript team recommends:

```json
"@typescript/native": "npm:typescript@^7",
"typescript": "npm:@typescript/typescript6@^6"
```

The `tsc` binary is 7; anything that imports `typescript` gets 6. Drop the alias once your tools
support TypeScript 7. Since TypeScript 6, `@types` packages are no longer loaded automatically: set
`"types"` (e.g. `["node"]`) in the project's `tsconfig.json`.

## Lint: Oxlint, type-aware ([`.oxlintrc.json`](../core/.oxlintrc.json))

Oxlint with `--type-aware` runs typescript-eslint's type-aware rules on the TypeScript 7 checker, in a
fraction of ESLint's time (ESLint 9 reached end of life in August 2026, and typescript-eslint doesn't
support TypeScript 7 yet). All `correctness` rules are on, plus:

| Rule | Setting | Why |
| --- | --- | --- |
| `complexity` | 10 | the main mechanical brake on over-complicated functions |
| `max-depth` | 3 | nesting is where edge cases hide |
| `max-params` | 4 | more usually means a missing type or a function doing two jobs |
| `max-lines-per-function` | 60 | split before it becomes a file inside a function |
| `max-lines` | 300 per file (600 for tests) | |
| `max-nested-callbacks` | 3 | |
| `no-await-in-loop` | error | the usual shape of an N+1 query |
| `no-unnecessary-condition` | error | flags checks the types prove can't fail: defensive noise, mechanically |
| `consistent-type-assertions` | no `{} as T` | object-literal casts lie to the compiler |
| `no-unsafe-*`, `no-explicit-any` | error | `any` can't leak in, or flow out |
| `ban-ts-comment` | `@ts-expect-error` only with a description | |
| `switch-exhaustiveness-check` | error | new union members must be handled everywhere |
| `no-floating-promises`, `no-misused-promises`, `await-thenable`, `require-await` | error | silent async failures |
| `only-throw-error`, `prefer-promise-reject-errors`, `no-useless-catch` | error | errors stay typed and visible |
| `no-console` | error | logging goes through the project's logger |
| `--report-unused-disable-directives` | on | stale suppressions don't pile up |

Test files relax the length and nesting limits and allow non-null assertions. Oxlint honours both
`// oxlint-disable-next-line` and `// eslint-disable-next-line` comments; slop-check requires a
`-- reason` on either.

## Architecture ([`.dependency-cruiser.cjs`](../core/.dependency-cruiser.cjs))

The template assumes `src/routes → src/services → src/db`, with `src/lib` as a leaf. Rename the folders
per project; keep the shape.

| Rule | Forbids |
| --- | --- |
| `no-circular` | any import cycle |
| `nothing-imports-routes` | importing the entry layer from anywhere but the server entry |
| `services-below-routes` | domain logic importing the entry layer |
| `db-only-uses-lib` | data access importing domain logic or routes |
| `lib-is-a-leaf` | helpers importing anything else from `src/` |
| `only-db-touches-the-database` | `@supabase/supabase-js`, `pg`, `postgres` outside `src/db/` |
| `only-the-gateway-calls-llms` | LLM SDKs (`@anthropic-ai/sdk`, `openai`, `ai`, `@ai-sdk/*`) outside `src/lib/llm.ts` |
| `no-test-code-in-src` | production code importing tests or Vitest |

The last three turn "one module per external system" into something CI can fail on. With exactly one
LLM gateway, validation, retries and logging of model, prompt version and tokens can't be skipped by
a new call site.

## Dead code ([`knip.json`](../core/knip.json))

Unused files, exports and dependencies. Agents leave behind helpers they wrote and then stopped
using, and exports "for later". Knip fails on both.

## slop-check ([`scripts/slop-check.mjs`](../core/scripts/slop-check.mjs))

A dependency-free script that reads the diff against the merge-base with `main` (including untracked
files) and looks for what linters can't see, because it's about the change rather than the code.

**Errors** block the Stop hook and CI. They're narrow enough to have no legitimate use in a diff:

| Pattern | Message |
| --- | --- |
| `it.only(`, `describe.only(` | focused test |
| `.skip(`, `.todo(`, `xit(` | test disabled: fix the code or the test instead |
| `eslint-disable` / `oxlint-disable` without `-- reason` | suppression without a written reason |
| `/* eslint-disable */`, `/* oxlint-disable */` | blanket suppression for a whole file |
| a known credential format, in **any** file (code, docs, config, SQL) | Anthropic, OpenAI, Stripe/Paddle live, AWS, GitHub, Slack, Supabase secret keys, private keys, and JWTs whose payload says `service_role` (the public anon key passes). The value is never printed |
| a `.env` file in the change (other than `.env.example`) | |
| `as unknown as` in source | double cast: fix the types |

**Warnings** go to the reviewer and the CI summary. Each is a prompt to look, not a verdict:

| Signal | Threshold |
| --- | --- |
| New class | any (functions + plain data unless it owns state with a lifecycle) |
| Pattern-named abstraction (`*Manager`, `*Factory`, `*Helper`, `*Util`, `*Wrapper`, `*Impl`, `*Strategy`, `*Builder`, `*Adapter`, `Abstract*`, `Base*`) | any |
| `I`-prefixed interface | any |
| New barrel file (re-exports only) | any |
| New tiny source file | under 15 non-blank lines |
| Type assertions added | more than 3 in a file |
| Defensive `?.` / `?? []` / `\|\| {}` | more than 8 in a file |
| try/catch blocks added | more than 3 in a file |
| `vi.mock`/`jest.mock` of our own modules | any |
| Snapshot assertions | any |
| TODO without an issue link; commented-out code | any |
| Source changed with no test changes | more than 20 lines of source |
| Diff size | more than 400 non-test lines, or more than 15 files |
| New dependency in package.json | any |
| Test file deleted | any |
| Gate config or harness file changed | any; plus a warning if `harness-log.md` wasn't updated with it |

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

Modes: `--quiet` prints errors only (the Stop hook), `--report` prints everything and always exits 0
(`/staff-review`), `--base <ref>` sets the comparison point (CI uses the PR's base branch).

A line containing `slop-check: allow-secret` turns a credential error into a warning, for obviously
fake test values. The marker is in the diff, so the reviewer sees it.

## Database (Supabase pack: [`scripts/db-check.sh`](../packs/supabase/scripts/db-check.sh))

Runs in the Stop gate whenever `.sql` files change, as `pnpm db:check`, and in the pack's CI workflow.

- **Squawk** lints changed migrations for operations that lock tables or break running clients:
  index creation without `CONCURRENTLY`, missing `lock_timeout`/`statement_timeout`, renamed columns,
  new required columns without defaults, `int` where `bigint` belongs, and more.
  [`.squawk.toml`](../packs/supabase/.squawk.toml) turns off only `prefer-robust-stmts`.
- **`supabase db advisors`** checks the resulting schema for security and performance problems, such as
  RLS disabled on an exposed table or an unindexed foreign key. It needs the local stack, so the gate
  runs it when `supabase start` is up and skips it with a note otherwise; CI always runs it, on a fresh
  database built from the migrations.

## Supply chain

- **Cooldown:** the installer sets `minimumReleaseAge: 10080` in `pnpm-workspace.yaml`, so pnpm refuses
  any package version younger than 7 days. Most malicious releases are caught and pulled within that
  window. Dependabot uses the same 7-day cooldown.
- **Installs ask first:** every install form (`pnpm add/i/install/dlx`, `npx`, `npm`, `yarn`, `bun`) is an
  `ask` rule. Content-scoped ask rules still prompt when sandboxed commands are otherwise auto-approved,
  so a hallucinated package name can't be installed without you seeing it.
- **New dependencies** in package.json are a slop-check warning that the reviewer has to look at.

## CI ([`verify.yml`](../core/.github/workflows/verify.yml))

The same gates on the whole repo, plus two things only CI can do well:

- a **Betterleaks** scan of the PR's commits, which catches secrets that slop-check's patterns don't know;
- a **zizmor** job that audits the workflows themselves (template injection, credentials left in
  checkouts, over-broad permissions, unpinned actions).

Every action is pinned to a commit SHA, permissions default to none, checkouts don't persist the token,
and PR inputs reach scripts through environment variables, never `${{ }}` interpolation. Dependabot
keeps the pins current, with the cooldown.

## Tests

`vitest related` runs only the tests affected by the changed files, so the gate stays fast;
CI runs the full suite. The gate also passes `--allowOnly=false`, so a focused test can't make a
suite look green.

**Coverage percentage is deliberately not a gate.** It rewards tests that execute code without
checking anything. What the harness uses instead:

- slop-check's "source changed with no test changes"
- the standards: test through the public interface, real database for data access, mock only process
  boundaries, every test must fail if the code were wrong
- the reviewer's instruction to name a concrete bug the tests would miss

- mutation testing on the changed code, below

## Mutation testing

[`scripts/mutate.sh`](../core/scripts/mutate.sh) and [`stryker.config.json`](../core/stryker.config.json).

A green suite says the code ran; it doesn't say the tests would notice if it were wrong. Mutation
testing checks that directly: [Stryker](https://stryker-mutator.io) makes small changes to the source
(`>=` to `>`, `true` to `false`, a body emptied) and runs the tests that cover each one. A mutant the
tests don't kill is a bug they would miss. It's the check most resistant to tests written to pass,
which is the test-quality failure AI agents are most prone to.

`scripts/mutate.sh` keeps it fast and focused by mutating only the source files changed against the
base branch (`--base <ref>`, or files as arguments), using per-test coverage so each mutant runs only
the tests that reach it. It prints the score and every surviving mutant with its line:

```text
Mutation score on changed code: 10% (1/10 mutants killed)
Bugs these tests would miss:
  src/services/stories.ts:13  not covered by any test: EqualityOperator → age > 18   | return age >= 18;
  src/services/stories.ts:4  survived: ConditionalExpression → true   | if (isAdmin) return …
```

It's report-only by default: in CI the score goes to the job summary, and in `/build-review` the
survivors go to the critic as findings. `--fail-under <score>` makes it a gate; add it in CI once the
score on new code is routinely high. It's not in the Stop hook: on a large change it takes minutes,
and an equivalent mutant (one that changes no behaviour) needs judgement, which the critic supplies.
Skips cleanly when Stryker isn't installed or no source file changed.

## Git hooks ([`lefthook.yml`](../core/lefthook.yml))

The same checks for commits that don't go through Claude: slop-check, Oxlint and Prettier on staged
files at commit; typecheck, architecture, the full tests and the migration check at push. Claude is
denied `--no-verify`. Details in [How it works](how-it-works.md#git-hooks).

## The reviewer

`/staff-review` covers what no check can, in this order: correctness, simplicity (for every new
function, file, type or parameter: what breaks if it's inlined or deleted?), test quality, scale and
data, and gate tampering. It's read-only, starts from a fresh context with slop-check's output as
leads, and reports a verdict (ship / ship after fixes / rethink) with at most 15 findings, each with
`file:line` and a concrete fix. [`staff-reviewer.md`](../core/.claude/agents/staff-reviewer.md)
