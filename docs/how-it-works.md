# How it works

## Instruction layers

Claude Code loads instructions from several places. The harness uses three, from general to specific:

| File | Scope | Loaded |
| --- | --- | --- |
| `standards.md` (`~/.claude/rules/` or the project's `.claude/rules/`) | Every project, any stack | Every session |
| `.claude/rules/supabase.md`, `react.md` | Projects with that pack | Only when Claude touches matching files (`*.sql`, `*.tsx`, ...) |
| `CLAUDE.md` | One repo: purpose, commands, folder layout, gotchas | Every session; wins over the standards on conflict |

`harness-log.md` and the raw lessons in `.claude/lessons/` are deliberately **not** loaded. They're
read by `/harness-tune` and by you.

## The hooks

```mermaid
sequenceDiagram
    participant C as Claude
    participant PE as post-edit hook
    participant SV as stop-verify hook
    C->>PE: Edit / Write a .ts file
    PE->>PE: prettier, oxlint --fix on that file
    PE-->>C: remaining lint errors (exit 2)
    C->>SV: tries to end the turn
    SV->>SV: slop-check · typecheck · lint · architecture · related tests · db-check
    alt something fails
        SV-->>C: failures (exit 2): keep working
    else all pass
        SV-->>C: done (stamp saved)
    end
```

Claude Code's exit-code contract decides whether a hook can block. Exit 2 blocks and sends stderr to
Claude. Any other non-zero code is a non-blocking error: you see a notice and Claude carries on. A
gate that exits 1 on failure therefore doesn't gate anything, a common mistake in published setups.
Both hooks here exit 2 on failure, write the reason to stderr, and exit 0 otherwise.

**post-edit** (`PostToolUse` on `Edit|Write`) formats the edited TypeScript file and runs
`oxlint --fix` (type-aware) on it. Whatever can't be auto-fixed goes back to Claude immediately, while the
change is still in its context.

**stop-verify** (`Stop`) is the gate. It:

1. lists changed files (tracked changes and new untracked files) and exits if there are none;
2. hashes the working tree and exits if it's identical to the last state that passed, so asking a
   question after a green run costs nothing;
3. runs what the change touches: `slop-check --quiet` (including secrets) for any change; `pnpm
   typecheck`, Oxlint on the changed files, `pnpm arch` and `vitest related` (with `--allowOnly=false`)
   when TypeScript changed; and `scripts/db-check.sh` when SQL changed, if the Supabase pack is installed;
4. on failure, exits 2 with the last 40 lines of each failing step and an instruction not to weaken
   the checks;
5. after three consecutive failed retries, gives up with exit 1, which you see and Claude doesn't, so
   it can never loop forever.

Three more hooks never block. They only capture lessons for [learning](learning.md):
`capture-lesson.sh` (`UserPromptSubmit`) saves prompts that read like corrections,
`capture-review.sh` (`SubagentStop`) saves every `/staff-review` result, and `lessons-reminder.sh`
(`SessionStart`) tells Claude when five or more are waiting.

The hooks are written for bash 3.2 (macOS's default shell) and avoid GNU-only flags.

## The executor/critic loop

`/build-review <task>` runs a loop between two agents, with the main session as orchestrator:

```mermaid
sequenceDiagram
    participant O as Orchestrator (main session)
    participant E as executor
    participant G as stop-verify
    participant C as critic (fresh staff-reviewer)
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
- **Mutation results go to the critic.** Each round runs `scripts/mutate.sh` on the changed files.
  A surviving mutant ("change `>=` to `>` on line 13 and every test still passes") is a concrete,
  checkable gap, so the critic raises it as Should fix unless it can show the mutant changes no behaviour.
- **The executor is gated, not trusted.** Its frontmatter registers `stop-verify.sh` as a `Stop` hook,
  which Claude Code turns into `SubagentStop` for that agent, so it can't report back until typecheck,
  lint, architecture, slop-check and related tests pass. It has no `Agent` tool, so it can't delegate.
- **The executor is resumed; the critic is not.** The executor keeps its context across rounds so it
  remembers what it built. The critic is a fresh `staff-reviewer` every round, given the previous findings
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

Why subagents and not [agent teams](https://code.claude.com/docs/en/agent-teams): teams are
experimental, cost more tokens, and are documented as a poorer fit for sequential work on the same
files, which is exactly what a build-then-critique loop is.

## Permissions and the security model

`settings.json` pre-approves the harness's own commands, asks before risky ones and denies a few
destructive ones:

- **allow:** `pnpm typecheck/lint/test/arch/deadcode/slop/verify/format`, `pnpm exec oxlint/tsc/vitest`,
  `gh pr view/diff`
- **ask:** editing any gate config (Oxlint, tsconfig, Knip, dependency-cruiser, Vitest, Squawk,
  package.json, `pnpm-workspace.yaml`, `.npmrc`, Dependabot, CI, slop-check); every package install or
  one-off package run (`pnpm add/i/install/update/dlx`, `npx`, `npm`, `yarn`, `bun`); `git push` in any
  form and `git remote`; `supabase db push/reset`, SQL against a linked remote database, `railway up`
- **deny:** reading `.env` files (except `.env.example`), force push, `git reset --hard`, `git clean`

Deny rules match the command text, so `/bin/rm` or `bash -c '...'` gets past them; Claude Code's own
docs say they aren't a security boundary. The real boundary is the **sandbox**, which is enabled:
OS-level filesystem and network isolation for every Bash command and the processes it starts. Network
egress is limited to the npm registry, so a sandboxed command can't push code or send data anywhere
else, and reads of `~/.ssh`, `~/.aws`, `~/.config/gh` and `~/.supabase` are blocked. Content-scoped ask
rules still prompt for sandboxed commands, so auto-approval doesn't bypass them. Supabase and Docker
commands run outside the sandbox because they need Docker.

## Install modes

| Command | Puts | Use for |
| --- | --- | --- |
| `./install.sh --user [packs]` | skills, reviewer agent, `standards.md` into `~/.claude` | once per machine |
| `./install.sh <project> --lean [packs]` | hooks, settings, configs, CI, slop-check, pack rules | projects on that machine |
| `./install.sh <project> [packs]` | everything above, into the project | repos also used from Claude Code on the web, which doesn't read `~/.claude` |

Enforcement always lives in the project, because it runs the project's own tools and should travel
with the code to CI and to other machines.

**What the installer owns.** Shared files (standards, hooks, reviewer, the skills it ships, slop-check,
`tsconfig.base.json`, pack rules) are overwritten on every run. Anything it stopped shipping is
removed, tracked in `ai-harness.manifest`. The installer also adds `.claude/lessons/` to the project's `.gitignore`, and a 7-day package
cooldown to `pnpm-workspace.yaml` (creating it, or appending the setting if it's missing). Per-project files (`CLAUDE.md`, `settings.json`,
`harness-log.md`, Oxlint/dependency-cruiser/Knip/Squawk configs, CI workflows, Dependabot) are created only if missing, and the
installer tells you when yours differ from the harness version. Your own skills, agents and rules are
never touched, and nothing is committed.

**Third-party skills** aren't stored in this repo. `vendor.tsv` lists each one's repo, path and commit;
`scripts/vendor-skills.sh` fetches them into a gitignored `vendor/` folder, and `install.sh` runs it
whenever `vendor.tsv` has changed since the last fetch.

**Precedence.** If a skill exists both in `~/.claude/skills` and in a project, the personal one wins.
For subagents, the project one wins. If `standards.md` is installed in both places it loads twice,
which is why the installer warns you and suggests `--lean`.

## Git hooks

Claude's hooks only see Claude. `lefthook.yml` puts the same bar on every commit, whoever makes it:

- **pre-commit** (fast, staged files): slop-check, Oxlint, Prettier, and a Betterleaks scan of the
  staged changes if `betterleaks` is installed;
- **pre-push**: typecheck, architecture, the full test suite, and the migration check when migrations changed.

The installer adds `"prepare": "lefthook install"` once lefthook is a dev dependency, so every clone
installs the hooks on `pnpm install`. Claude is denied `git commit --no-verify`, `-n`, `git push
--no-verify` and `LEFTHOOK=0`, and asked before touching `core.hooksPath`. You can still skip them
yourself; CI and branch protection are what make the bar unskippable
([settings](customizing.md#security-settings-to-turn-on-in-github)).

## PR review

The `pr-review` pack adds `.github/workflows/claude-review.yml`, which runs
[claude-code-action](https://github.com/anthropics/claude-code-action) on every non-draft pull request
from a branch of the same repo. It uses the repo's own `staff-reviewer` agent and standards, so the PR
gets the review you'd get locally, posted as inline comments on Blockers and Should fix items plus one
summary comment. It never edits, pushes or approves.

- **Auth:** a `CLAUDE_CODE_OAUTH_TOKEN` secret from `claude setup-token` (uses your subscription), or
  swap in an `ANTHROPIC_API_KEY`. Install the [Claude GitHub App](https://github.com/apps/claude) on the repo.
- **Least privilege:** the job gets read-only contents, pull requests and issues, plus `id-token: write`,
  which the action exchanges for the GitHub App's token to post comments. The tool allowlist covers git
  reads, slop-check, `gh pr comment/diff/view` and the inline-comment tool; `--max-turns 40` caps a run.
- **Skipped:** drafts, fork PRs (GitHub withholds secrets from them) and Dependabot.
- **With `--lean`:** CI has no `~/.claude`, so installing this pack keeps `staff-reviewer.md` and
  `standards.md` in the repo even in lean mode. Locally that means the standards load twice
  (once from `~/.claude`), a small token cost.

On Team and Enterprise plans, Anthropic's managed [Code Review](https://code.claude.com/docs/en/code-review)
does this without a workflow file; the pack is for when you want your own reviewer and standards.

## CI

`core/.github/workflows/verify.yml` runs the same gates on the whole repo for every pull request:
typecheck, lint, format check, architecture, dead code, tests, and slop-check against the PR's base
branch. slop-check's warnings go to the job summary; its errors fail the job. Mutation testing on the
PR's changed files reports its score to the job summary (add `--fail-under` once the score is routinely
high). A commented step starts a local Supabase for integration tests.

## Limits

- The tooling (Oxlint, Knip, dependency-cruiser, slop-check) is JS/TS-specific.
- The Betterleaks CI step, the Supabase advisors and the PR review can't run in the self-test (they
  need Docker images, a local Supabase stack, and a Claude token with the GitHub App); check them on
  the first PR. The PR review's summary comment relies on `gh` using the action's token, which is
  untested here: if it doesn't appear, the findings are still in the run log.
- The Codex critic depends on the `codex` CLI's flags and sign-in; it's skipped when `codex` isn't installed.
- slop-check is heuristic. Its errors are narrow and reliable; its warnings are prompts to look.
- The Stop hook checks what changed. Repo-wide breakage it can't see is caught by CI.
- If `pnpm install` can't write to its store inside the sandbox, run installs yourself (they need
  approval anyway).
- Hook, sandbox and skill behaviour depends on Claude Code versions; the self-test covers the scripts,
  not a live session.
