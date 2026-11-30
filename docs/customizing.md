# Customizing

## Setting up a project

1. `./install.sh <project> --lean [packs]` (or without `--lean` for repos used from the web).
2. Add the dev dependencies it prints:
   ```bash
   pnpm add -D oxlint oxlint-tsgolint prettier knip dependency-cruiser vitest @types/node \
     @typescript/native@npm:typescript@^7 typescript@npm:@typescript/typescript6@^6 \
     @stryker-mutator/core @stryker-mutator/vitest-runner lefthook
   pnpm add -D squawk-cli   # Supabase pack only
   pnpm pkg set scripts.prepare="lefthook install" && pnpm exec lefthook install   # git hooks
   ```
   Re-running the installer later adds the `prepare` script for you once lefthook is a dependency.
   `tsc` is TypeScript 7; tools that need the compiler API get TypeScript 6 (see [checks](checks.md#typescript-tsconfigbasejson)).
   The 7-day cooldown is already active, so pnpm picks the newest version of each that's at least a week old.
3. Fill in `CLAUDE.md`: what the product is, what must never break, how to run it, which folders map to
   entry points, domain logic, data access and external clients. Delete empty sections.
4. In `.dependency-cruiser.cjs`, change the folder paths to the project's real ones. Keep the shape:
   few layers, one direction, one module per external system.
5. Set the entry file in `knip.json`. Make `tsconfig.json` extend `tsconfig.base.json` and set `"types"` (e.g. `["node"]`).
6. Run `pnpm verify` and get it green on the existing code **before** relying on the hooks. Otherwise
   every session starts by failing on code nobody touched. Fix what's quick, and baseline the rest
   with an explicit ignore you can remove later.

The hooks and CI only call these `package.json` scripts, which the installer adds if missing:
`typecheck`, `lint`, `format`, `format:check`, `test`, `test:related`, `arch`, `deadcode`, `slop`,
`mutate`, `verify`. What's behind each name is yours to change.

## Other stacks

The standards, skills, reviewer and harness log are language-neutral. The checks aren't: Oxlint,
Knip, dependency-cruiser and slop-check's patterns are JS/TS. For another stack, keep the script names
and put that stack's tools behind them (`typecheck` → `mypy`, `lint` → `ruff`, `arch` →
`import-linter`, and so on). The Stop hook only looks at TypeScript files today; widen the extension
pattern near the top of `stop-verify.sh` to match.

## Frontends

Keep Oxlint and Knip, and enable Oxlint's `react` plugin in `.oxlintrc.json` (it includes the hooks rules).
Rewrite the dependency-cruiser layers for the UI, e.g. components can't import the database client and
only `src/data/` can. Install the
`react` pack: its rule asks Claude to check UI changes in a browser before calling them done.

## Writing a pack

A pack is a folder under `packs/` that mirrors a project's layout:

```text
packs/<name>/.claude/rules/<name>.md     path-scoped rule (paths: frontmatter)
```

Plus, optionally, lines in `vendor.tsv` with destination `packs/<name>` for third-party skills.
Keep the rule to hard limits, a handful of lines: the skills carry the detail. Path-scoped rules only
load when Claude touches matching files, so they cost nothing elsewhere.

## Changing a threshold or rule

Don't do it mid-feature. Run `/harness-tune "<what's wrong>"`: it reads the harness log, checks whether
the problem was tried before, proposes the most deterministic fix, writes the expected effect, and
waits for your approval. Changes to `standards.md` affect every project, so make them in this repo and
re-install everywhere rather than editing one project's copy (the installer would overwrite it).

Per-project exceptions go in that project's `CLAUDE.md`, which wins over the standards.

## The harness log

Each project's `.claude/harness-log.md` starts with seed entries for the problems the harness was built
around. Add an entry whenever you change a rule:

```markdown
## H-5: <the problem, as observed behaviour>
- Seen: <date>, <model>, <repo>. Evidence: <PR / review finding>
- Attempt <date>: <what changed, in which files>
  - Expected: <observable effect, and how you'll check it>
  - Observed: <filled in later>
  - Status: active | revised | removed
```

Never delete an entry, even when its rule goes: the record of what didn't work is the point. After
switching model, run `/harness-tune "model changed to <name>"` to re-check each active entry.

## Security settings to turn on in GitHub

The harness can't change repository settings. For each repo, turn on:

- **Branch protection** on `main`: require PRs and the `gates` and `zizmor (workflow security)` checks.
  This is what makes the bar unskippable: git hooks can be bypassed locally, CI on a protected branch
  can't. With the GitHub CLI, as a ruleset:
  ```bash
  gh api -X POST "repos/{owner}/{repo}/rulesets" --input - <<'JSON'
  {
    "name": "main", "target": "branch", "enforcement": "active",
    "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
    "rules": [
      { "type": "deletion" },
      { "type": "non_fast_forward" },
      { "type": "pull_request", "parameters": {
          "required_approving_review_count": 0, "dismiss_stale_reviews_on_push": true,
          "require_code_owner_review": false, "require_last_push_approval": false,
          "required_review_thread_resolution": true } },
      { "type": "required_status_checks", "parameters": {
          "strict_required_status_checks_policy": true,
          "required_status_checks": [ { "context": "gates" }, { "context": "zizmor (workflow security)" } ] } }
    ]
  }
  JSON
  ```
  `required_review_thread_resolution` means every inline comment, including the PR reviewer's, has to
  be resolved before merging. Zero required approvals suits a solo repo; raise it for a team. Private
  repos need a paid GitHub plan for rulesets.
- **Secret scanning push protection**, where your plan offers it: it rejects pushes containing known
  secrets on GitHub's side, which no local hook can guarantee.
- **Dependabot alerts** (security updates aren't subject to the cooldown).

## Turning off lesson capture

Remove the `UserPromptSubmit`, `SubagentStop` and `SessionStart` entries from the project's
`.claude/settings.json`. Nothing else depends on them.

## Uninstalling

Every file the installer owns is listed in `ai-harness.manifest` (`~/.claude/ai-harness.manifest` for
the machine, `.claude/ai-harness.manifest` in a project). Delete those paths and the manifest. In
projects, also remove the per-project files if you don't want them (`CLAUDE.md`, `.claude/settings.json`,
`.claude/harness-log.md`, the lint and architecture configs, `stryker.config.json`, `lefthook.yml`,
`.github/workflows/verify.yml`). Run `pnpm exec lefthook uninstall` first to remove the git hooks.

## Testing changes to the harness

```bash
test/run.sh           # installer and slop-check (seconds, no network beyond skill fetching)
test/run.sh --gates   # also installs the fixture's dev dependencies and runs the real hooks
```

CI runs `--gates` on Linux and on macOS with the system bash 3.2.
