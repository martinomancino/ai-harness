# How it works

## What goes where

Everything installs into `~/.claude` (or `$CLAUDE_CONFIG_DIR`). Nothing is written into projects.

| Installed to | What | Loaded |
| --- | --- | --- |
| `~/.claude/rules/standards.md` | Universal standards | Every session, every project |
| `~/.claude/rules/supabase.md`, `react.md` | Pack rules | Only when Claude touches matching files (`*.sql`, `*.tsx`, ...) |
| `~/.claude/skills/`, `~/.claude/agents/` | The harness's skills and agents, and the vetted third-party skills | On demand |
| `~/.claude/settings.json` | Permissions, sandbox and hooks, **merged** into yours | Every session |
| `~/.claude/ai-harness/` | Hooks, [adapters](adapters.md), scripts, reviewer personas, captured lessons, `/build-plan` state, per-session state, install records | Run by the hooks and skills |

A project's own `CLAUDE.md`, if it has one, still loads and wins over the standards for that repo.
The harness log lives in the source repo and isn't installed; `/harness-tune` reads it from there
(`~/.claude/ai-harness/source` records the path).

### How the settings merge works

The installer adds its permission rules, sandbox settings and hooks to your `settings.json` and
records exactly what it added in `ai-harness/settings-added.json`. Values you already had are left
where they are and never recorded, so an update or `--uninstall` removes only the harness's own
values. Harness hooks are recognised by their path (`ai-harness/hooks/`), so yours are never touched.
The first install backs your file up to `settings.json.before-ai-harness`. An invalid `settings.json`
stops the install with nothing changed.

## The hooks

```mermaid
sequenceDiagram
    participant C as Claude
    participant B as pre-edit hook
    participant PE as post-edit hook
    participant SV as stop-verify hook
    C->>B: about to edit a file (first time this session)
    B->>B: record the file and the problems it already has
    C->>PE: the edit lands
    PE->>PE: format if it was formatted, then lint
    PE-->>C: problems the edit introduced (exit 2)
    C->>SV: tries to end the turn
    SV->>SV: files still changed: slop-check, then each adapter's new problems
    alt new problems
        SV-->>C: what's new (exit 2): keep working
    else none
        SV-->>C: done (stamp saved)
    end
```

Claude Code's exit-code contract decides whether a hook can block. Exit 2 blocks and sends stderr to
Claude. Any other non-zero code is a non-blocking error: you see a notice and Claude carries on. A
gate that exits 1 on failure therefore doesn't gate anything, a common mistake in published setups.
Both gate hooks exit 2 on failure, write the reason to stderr, and exit 0 otherwise.

**pre-edit** (`PreToolUse` on `Edit|Write|MultiEdit|NotebookEdit`) runs before Claude's first edit
to a file in a session and never blocks. It records the file's content hash and lets the file's
adapter record the baseline: the lint errors the file already has, whether it was formatted, and,
for the first TypeScript file in a program, that program's type errors. That typecheck is the one
cost of the baseline: the first edit in a TypeScript package each session waits for it.

**post-edit** (`PostToolUse`) records the file as edited, formats it with the project's formatter
(Prettier or Biome) only if it was already formatted or is new, so an unformatted legacy file never
turns into a whole-file reformat. It then lints the file and sends back only problems that weren't in
the baseline, while the change is still in Claude's context. It never applies lint fixes: Claude
fixes what it introduced, and nothing else in the file changes behind its back.

**stop-verify** (`Stop`, and `SubagentStop` for the executor) is the gate. It:

1. takes the files Claude edited in this session that still differ from their baseline (a file put
   back exactly as it was is no longer Claude's change) and exits if there are none, so a question, a
   review or a plan costs nothing;
2. exits if those files are byte-identical to the last state that passed;
3. runs the checks below, counting only problems that weren't there before Claude's first edit;
4. on failure, exits 2 with the last 40 lines of each failing step and an instruction not to weaken
   the checks;
5. never blocks twice on the same result: if nothing changed since Claude was told, it reports to you
   (exit 1) instead of blocking again, and after three failed retries it stops blocking altogether.

Three more hooks never block. They only capture lessons for [learning](learning.md):
`capture-lesson.sh` (`UserPromptSubmit`) saves prompts that read like corrections,
`capture-review.sh` (`SubagentStop`) saves every deep-review result, and `lessons-reminder.sh`
(`SessionStart`) tells Claude when five or more are waiting for the current project.

The hooks are written for bash 3.2 (macOS's default shell), avoid GNU-only flags, and need `jq`.

## The gate

The hooks themselves know no language. They run slop-check, which is dependency-free and works on
any repo, and hand each edited file to the [adapter](adapters.md) for its stack. Each adapter uses
the project's own tools with the project's own config:

| Check | From | Scope |
| --- | --- | --- |
| slop-check | the core, in every git repo | the changed files' uncommitted added lines |
| typecheck | Node adapter: the project's `tsc` and nearest `tsconfig.json` | whole program: **new errors anywhere** count, including in files Claude didn't touch |
| lint | Node adapter: Oxlint (type-aware with `oxlint-tsgolint`), else ESLint, else Biome. Python adapter: ruff, when configured | **new errors** in the changed files |
| tests | Node adapter: Vitest or Jest, run [like the project's own test script](#tests-run-the-projects-way) | tests that import the edited files |
| migrations | Supabase pack's adapter: Squawk and Supabase's advisors | edited migrations |

The Node adapter uses a tool only when the project **declares** it (in a `package.json` from the
file's folder up to the repo root) and it's **installed** (`node_modules/.bin`). It runs the tool
from the folder that declares it, so in a monorepo each package is checked with its own tools. A
stack without an adapter gets slop-check, the standards and the reviewer;
[adding an adapter](adapters.md#adding-a-stack) is one file.

### Holding the line

The gate holds Claude to one rule: **leave no new problems**. It never asks Claude to fix problems
that were there before, the same "hold the line" approach code-quality tools such as Trunk use. It
compares the state before Claude's first edit with the state now:

- **Only Claude's changes.** The file list comes from the edit hooks, per session, not from
  `git diff`, and a file restored to its baseline drops out. Your own uncommitted work is never
  checked, and Claude is never told to fix it.
- **Only new problems.** A problem counts if it wasn't in the baseline. Problems are matched by rule,
  message and the code on their line, not by line number, so code moving up or down doesn't make old
  problems look new. A line Claude rewrites is its own: an old error on a line it changed counts
  again, which is the right incentive.
- **New anywhere, for types.** The typecheck runs on the whole program, because a type error can
  surface far from its cause: change a function's signature and the error appears at its callers.
  A new error counts wherever it is, including in files Claude didn't touch. A config-level error
  with no file location always fails.
- **No baseline, older rules.** If the pre-edit hook didn't run (a file changed by a shell command, an
  older install), lint counts every error in the changed file and typecheck counts errors located in
  the changed files.

### Tests run the project's way

How a project runs its tests can decide which tests run and whether they can run at all. Medusa, for
example, sets `TEST_TYPE` and `NODE_OPTIONS` in its scripts, and its Jest config picks unit or
integration tests from `TEST_TYPE`. So the gate runs related tests through the package's own
`test:unit` script, else its `test` script, keeping that script's environment variables and flags and
adding the related-test options (`--findRelatedTests` for Jest; `vitest related --run` for Vitest).
A project whose fast script runs only unit tests gets only unit tests in the gate; integration tests
that need a database stay with that project's own integration command and CI.

When the script is more than a single Jest or Vitest command (`turbo run test`, several commands
chained), the gate skips the tests rather than guess. With no test script, it calls the runner directly.

State (the edited-files list, the last passing stamp, retry counts) lives in
`~/.claude/ai-harness/state/` and is pruned after a week.

## The executor/critic loop

`/build-review <task>` runs a loop between two agents, with the main session as orchestrator:

```mermaid
sequenceDiagram
    participant O as Orchestrator (main session)
    participant E as executor
    participant G as stop-verify
    participant C as critic (fresh deep-reviewer)
    O->>E: phase: tests (criteria AC1…ACn)
    E-->>O: acceptance tests as test.fails + stubs
    O->>C: are these tests the right spec?
    C-->>O: findings (fixed by E, up to 2 rounds)
    O->>E: phase: build
    E->>G: tries to finish
    G-->>E: fails → keep working
    G->>O: passes → report
    loop up to 3 rounds
        O->>C: change + slop-check + surviving mutants + previous findings and responses
        C-->>O: verdict + findings, rulings on disputes
        alt ship, no open Blocker / Should fix / Simplify
            O->>O: done
        else findings open
            O->>E: findings (resumed, keeps its context)
            E-->>O: fixed / disputed with evidence
        end
    end
```

Design choices:

- **Tests are agreed before the code exists.** In the first phase the executor writes only the
  acceptance tests, each marked `test.fails` (Vitest passes a test marked that way only if it fails),
  with stubs that throw. The gates stay green, and a test that can't fail, such as one with no real
  assertion, turns the gate red. A critic checks the tests against the criteria before any
  implementation can shape them. In the build phase the executor turns them into plain tests without
  changing what they assert; slop-check flags any `.fails` left behind and the loop won't pass with one.
  Skip it with `--no-tests-first` for refactors, where the existing tests are the spec.
- **Mutation results go to the critic.** Each round runs the harness's `mutate.sh` on the changed files.
  A surviving mutant ("change `>=` to `>` on line 13 and every test still passes") is a concrete,
  checkable gap, so the critic raises it as Should fix unless it can show the mutant changes no behaviour.
- **The executor is gated, not trusted.** Its frontmatter registers `stop-verify.sh` as a `Stop` hook,
  which Claude Code turns into `SubagentStop` for that agent, so it can't report back until the files
  it edited pass the gate. It has no `Agent` tool, so it can't delegate.
- **The executor is resumed; the critic is not.** The executor keeps its context across rounds so it
  remembers what it built. The critic is a fresh `deep-reviewer` every round, given the previous findings
  and the executor's responses: a critic that has been arguing with the same executor for rounds tends
  to drift toward agreeing.
- **The executor may disagree.** Each finding comes back as fixed or disputed with evidence. The next
  critic rules on each one. A finding disputed and upheld twice stops the loop: that's your call.
- **Agreement isn't enough.** The loop ends approved only when the critic says ship *and* the checks pass.
  Nits never block. Three rounds is the hard cap.
- **`--panel`** runs three critics in parallel, one per lens (correctness and security, simplicity,
  tests and scale), and merges their findings. It costs about three times as much per round.
- **A critic from another model family.** With `--panel`, if the `codex` CLI is installed and signed in,
  the orchestrator also runs `codex exec --sandbox read-only` on the change. Two Claude agents share
  blind spots; a different model doesn't share all of them. Its findings are claims, checked against
  the code by a Claude critic before they count. It sends the diff to OpenAI, so every run asks you
  first; Codex needs its network, so `codex exec` runs outside Claude Code's sandbox, under Codex's own
  read-only sandbox. The [Codex plugin for Claude Code](https://github.com/openai/codex-plugin-cc) gives
  you the same reviews by hand (`/codex:review`, `/codex:adversarial-review`).
- Every critic's output is captured by the `SubagentStop` lesson hook, so findings that recur across
  loops feed [`/harness-tune`](learning.md) like any other review.
- Mutation testing needs Stryker in the project; without it the loop says so and carries on.

Why subagents and not [agent teams](https://code.claude.com/docs/en/agent-teams): teams are
experimental, cost more tokens, and are documented as a poorer fit for sequential work on the same
files, which is exactly what a build-then-critique loop is.

## Running a plan: `/build-plan`

`/build-review` builds one task. `/build-plan` runs a whole plan as a loop, the pattern Addy Osmani
calls [loop engineering](https://addyosmani.com/blog/loop-engineering/): define the work once,
let the loop prompt the agent, and let the loop decide when a task is done, not the agent's own
judgement. Its rule is to give a loop only as much autonomy as you can cheaply verify. That is why
the loop runs on the harness: each task has an oracle the agent can't argue with (the gate), and a
checker that didn't write the code (a fresh critic).

```mermaid
flowchart TD
    S["spec"] --> P["plan: up to 10 tasks,<br/>criteria, risky flags"]
    P --> A{"you approve once"}
    A --> T{"next task risky?"}
    T -- yes --> Y{"your sign-off"}
    Y -- no --> B["blocked: stop"]
    Y -- yes --> L
    T -- no --> L["build-review loop<br/>tests first · executor · gate · fresh critic · 3 rounds"]
    L -- approved --> C["commit T&lt;n&gt;, tick state"]
    C --> T
    L -- not settled --> B
    C -- all done --> F["fresh review of the whole branch"]
```

- **One approval, then risky tasks pause again.** You approve the task list once. A task flagged as
  risky (authentication or permissions, secrets, payments, destructive migrations or deletions, a
  public contract, deploys, anything `git revert` can't undo) still waits for your sign-off when the
  loop reaches it. Those are the decisions where a wrong answer is expensive and only a person catches it.
- **State lives on disk, outside the repo.** `lessons.sh plan` gives each branch its own state file in
  `~/.claude/ai-harness/lessons/<project>/plans/`. The model forgets between runs; the file doesn't.
  `/build-plan resume` continues from the first unticked task. It's safe inside `/loop`: a blocked
  or finished plan stops without doing anything.
- **A commit per task.** Only the files that task changed, through the project's own commit hooks.
  `git revert` undoes one task without touching the others.
- **It stops rather than pushes through.** Three rounds without approval, a disagreement only you can
  settle, an ambiguous criterion or a task that needs work outside its description: the task is
  marked blocked, with both sides of any disagreement, and the loop ends. Later tasks depend on it.
- **Short loops.** At most 10 tasks per plan; a bigger spec becomes several plans. Long loops hide
  mistakes, and you can't review what you can't keep up with.
- **A last look at the whole.** Per-task critics never see how the tasks fit together, so a fresh
  reviewer reads the whole branch at the end.
- It never pushes, opens a PR or merges. The merge, and reading what the loop wrote, stays with you.

## Release check: `/ship`

`/deep-review` asks whether a change is well built. `/ship` asks whether it's ready for production.

1. **The project's own checks**: what its CI runs (tests, typecheck, lint, build), plus slop-check.
   Any failure is a Blocker.
2. **Specialist reviewers in parallel**, each a fresh read-only `deep-reviewer` that can't see the
   others' findings: a general review, a security lens and a tests lens, plus performance and
   accessibility lenses when the change touches web UI and the React pack is installed. The lenses
   are Addy Osmani's reviewer personas ([why they're not installed as agents](skills.md#reviewer-personas)).
   A small, low-risk change gets only the general review.
3. **Launch readiness**, through the `shipping-and-launch` skill: reversible migrations, config,
   a way to turn the change off, monitoring for the new paths, and docs.
4. **The decision.** NO-GO on a failed check or any Blocker, unless you explicitly accept that risk.
   GO requires a concrete rollback plan.

Every reviewer's findings are captured like any other review, so recurring security or test gaps
reach `/harness-tune` too.

## Permissions and the security model

The harness's rules are merged into your user settings, so they apply in every project. The core's
rules are stack-neutral; each adapter adds the rules for its stack.

- **Core.** Allow: the harness's own scripts and read-only `gh` commands. Ask: `git push` in any form,
  `git remote`, editing CI workflows, Dependabot or git-hook configs, editing the installed harness,
  every Codex run. Deny: reading `.env` files (except `.env.example`), force push, `git reset --hard`,
  `git clean`, skipping a project's git hooks (`--no-verify`, `-n`, `LEFTHOOK=0`).
- **Node adapter.** Ask: every install or one-off package run (`pnpm add/i/install/update/dlx`, `npx`,
  `npm`, `yarn`, `bun`) and edits to `package.json`, tsconfig and lint, test and formatter configs.
  Allow: `pnpm typecheck/lint/test` and `pnpm exec` of the usual tools. Egress: the npm registry.
- **Python adapter.** Ask: `pip`, `uv add`/`uv pip`, `uvx`, `poetry add`, `pipx`, and edits to
  `pyproject.toml` and `ruff.toml`. Egress: PyPI.
- **Supabase pack.** Ask: `supabase db push/reset`, SQL against a linked remote database,
  `migration repair`, edits to `.squawk.toml`.

Deny rules match the command text, so `/bin/rm` or `bash -c '...'` gets past them; Claude Code's own
docs say they aren't a security boundary. The real boundary is the **sandbox**, which the harness
enables: OS-level filesystem and network isolation for every Bash command and the processes it
starts. Network egress is limited to the installed adapters' package registries (npm and PyPI), so a
sandboxed command can't push code or send data anywhere else, and reads of `~/.ssh`, `~/.aws` and
`~/.config/gh` (and `~/.supabase` with that pack) are blocked.
Content-scoped ask rules still prompt for sandboxed commands, so auto-approval doesn't bypass them.
Supabase, Docker and `codex exec` run outside the sandbox because they need Docker or their own network.

Because the sandbox is on in every project, a stack without an adapter (cargo, go) will see its
package downloads blocked inside the sandbox; Claude asks to run those outside it. An adapter's
settings fragment is the place to allow its registry.

For Node, the installer also sets pnpm's **global** `minimumReleaseAge` to 7 days (if you haven't set
one), so pnpm refuses any package version published in the last week, in every project.
`--uninstall` removes it.

## Limits

- Edits made through shell commands (`sed -i`, a codegen script) aren't seen by the edit hooks, so the
  gate doesn't check them. The reviewer and your own CI still do.
- Related tests have no baseline: a test that was already failing before Claude's change and is
  related to a file it edits still blocks. Rare, but if it happens, tell Claude it's pre-existing.
- The baseline for a TypeScript program is one full typecheck at the first edit in that package each
  session; on a large program that first edit waits for it.
- The gate is only as strong as each project's tools. A repo with no typecheck, linter or tests gets
  slop-check, the standards and the reviewer, nothing more.
- Node adapter: typecheck covers projects with a `tsconfig.json` that includes the edited file. Solution-style
  tsconfigs (`references` with `files: []`) typecheck nothing with `-p`; give the package its own
  tsconfig or rely on the project's CI.
- Mutation testing is Stryker, so JavaScript and TypeScript only, and runs at the repo root, not per
  package in a monorepo.
- The Python adapter is lint-only (ruff): no type checker or related tests yet.
- The harness checks Claude's work, not everyone's. Commits made outside Claude, by you or anyone
  else, are only checked by whatever git hooks and CI the project has itself.
- Claude Code on the web and other cloud sessions have no `~/.claude`, so the harness isn't there.
- slop-check is heuristic. Its errors are narrow and reliable; its warnings are prompts to look.
- The Codex critic depends on the `codex` CLI's flags and sign-in; it's skipped when `codex` isn't installed.
- `/build-plan` and `/ship` are orchestration written as instructions. What they rely on is
  mechanical (the gate, read-only reviewers, the commit hooks), but the order of steps, the pause
  before a risky task and the 10-task cap are followed, not enforced.
- The skill overlap check is lexical: it catches shared vocabulary, not two skills that do the same
  job in different words.
- Hook, sandbox and skill behaviour depends on Claude Code versions; the self-test covers the scripts,
  not a live session.
