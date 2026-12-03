# Customizing

## Packs and updating

```bash
./install.sh supabase react    # the packs you want; leaving one out removes it
git pull && ./install.sh supabase react    # update: same command, same packs
```

- **supabase:** migration rules that load when Claude touches `*.sql` or Supabase folders, Supabase's
  official Postgres skills, and the migration check in the gate.
- **react:** a rule that loads for `*.tsx`/`*.jsx` (verify UI changes in a browser, derive values
  instead of syncing state with effects, reuse the design system), Vercel's React skills and
  Anthropic's browser-testing skill.

Packs are rules and skills only; none of them writes into projects.

## Writing a pack

A pack is a folder under `packs/` that mirrors `~/.claude`:

```text
packs/<name>/.claude/rules/<name>.md              path-scoped rule (paths: frontmatter)
packs/<name>/.claude/ai-harness/scripts/...       optional script the gate or a skill calls
```

Plus, optionally, lines in `vendor.tsv` with destination `packs/<name>` for third-party skills, or for
reviewer personas (a path ending in `.md`): those go to `ai-harness/personas/`, where `/ship` uses them
as lenses. A new skill must pass the [overlap check](skills.md#keeping-skills-from-competing).
Keep the rule to hard limits, a handful of lines: the skills carry the detail. Path-scoped rules only
load when Claude touches matching files, so they cost nothing elsewhere.

## Changing a threshold or rule

Don't do it mid-feature. Run `/harness-tune "<what's wrong>"`: it reads the harness log, checks whether
the problem was tried before, proposes the most deterministic fix, writes the expected effect, and
waits for your approval.

Harness changes go in this repo, then `./install.sh` again. `~/.claude` is a build output: an edit made
there directly is overwritten on the next install, and editing the installed harness asks first for
that reason. slop-check's thresholds are at the top of
[`slop-check.mjs`](../core/.claude/ai-harness/scripts/slop-check.mjs).

Per-project exceptions go in that project's `CLAUDE.md`, which wins over the standards.

## The harness log

Every change gets an entry in [`harness-log.md`](../harness-log.md), in this format:

```markdown
## H-5: <the problem, as observed behaviour>
- Seen: <date>, <model>, <repo>. Evidence: <PR / review finding / session>
- Attempt <date>: <what changed, which files>
  - Expected: <observable effect, and how you'll check it>
  - Observed: <filled in later>
  - Status: active | revised | removed
```

Never delete an entry, even when its rule is removed: the record of what failed is the point.

## Adding a stack

The gate supports a stack through an adapter: one Bash file saying which files it owns and which of
the project's tools to run on them. [Adapters](adapters.md) has the interface and a worked Go example.

## Making a project's gate stronger

The gate uses what a project has, so the way to raise the bar for one repo is to give it better tools.
These are ordinary project changes, made when you want them, not something the harness installs.
For a TypeScript project:

- **A strict `tsconfig`:** `strict`, `noUncheckedIndexedAccess`, `noImplicitOverride`,
  `noUnusedLocals`, `noUnusedParameters`, `verbatimModuleSyntax`. In an existing codebase, turn them
  on one at a time; the gate only counts errors in files Claude edits, so new code meets the bar while
  old errors wait.
- **A linter with size limits:** Oxlint type-aware (`oxlint` + `oxlint-tsgolint`) with `complexity`,
  `max-depth`, `max-params`, `max-lines-per-function`, `no-floating-promises` and `no-explicit-any`
  turns several simplicity rules into checks.
- **Tests:** Vitest or Jest, so the gate can run related tests.
- **Mutation testing:** `@stryker-mutator/core` and the runner for your tests, so `/build-review`
  can tell the critic which bugs the tests would miss.

For a Python project, a `ruff.toml` (or `[tool.ruff]` in `pyproject.toml`) with ruff installed turns on
the Python adapter; its rules (`C901` for complexity, `PLR0913` for parameter count) carry the same limits.

## Holding everyone to the bar, not just Claude

The harness checks Claude's work. Commits made outside Claude, by you or by anyone else, are only
held to a bar by the project's own git hooks and CI. For repos that matter (production, customer
data, money), consider adding them to the project:

- **CI** running the same typecheck, lint and tests on every PR, plus a secret scan;
- **branch protection** on `main`: require PRs and that CI passes;
- **GitHub secret scanning push protection**, where your plan offers it;
- **Dependabot** with a cooldown for dependency updates.

## Turning off lesson capture

Remove the `UserPromptSubmit`, `SubagentStop` and `SessionStart` entries that point at
`ai-harness/hooks/` from `~/.claude/settings.json`. Nothing else depends on them. The next install puts
them back, so for a lasting change remove them from `core/.claude/settings.json` in this repo.

## Uninstalling

```bash
./install.sh --uninstall
```

It removes every file it installed (listed in `~/.claude/ai-harness/manifest`), takes its permissions,
sandbox settings and hooks out of `settings.json` (recorded in `settings-added.json`; your own values
stay), and removes pnpm's cooldown if it set it. Your captured lessons stay in
`~/.claude/ai-harness/lessons/` until you delete them.

## Testing changes to the harness

```bash
test/run.sh           # installer, settings merge, lesson capture, slop-check (seconds)
test/run.sh --gates   # also installs the fixture's dev dependencies and runs the real gate
```

CI runs `--gates` on Linux and on macOS with the system bash 3.2, plus ShellCheck and Oxlint on the
harness's own scripts (the repo's [`.oxlintrc.json`](../.oxlintrc.json) uses the standards' limits).

## Smoke test in Claude Code

The test suite drives the hooks with the same input Claude Code sends; this checks them inside a real
session. After installing, open Claude Code in a repo with an adapter's tools (a TypeScript repo with a
linter and tests is the fullest check), and:

1. Ask Claude to add a function with `console.log` (or anything your linter rejects). The edit hook
   should send the lint error straight back, and Claude should fix it before finishing.
2. Ask Claude to change a function so a related test fails, and to stop there. It shouldn't be able
   to: the Stop gate blocks with the failing test until it's fixed.
3. Type a correction such as "don't add try/catch here", then run
   `bash ~/.claude/ai-harness/scripts/lessons.sh path` and check `inbox.md` in that folder.
4. Run `/deep-review` on the change, then check that `reviews.md` in the same folder has the result.

If step 1 or 2 doesn't block, check `/hooks` in Claude Code lists the harness's hooks, and that `jq`
is on the PATH Claude Code sees.
