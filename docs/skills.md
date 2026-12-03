# Skills

Five skills are this repo's own. The rest are third-party: chosen one by one to fill a gap the harness
doesn't cover, read before adoption, pinned to an exact commit in [`vendor.tsv`](../vendor.tsv), and
fetched from their authors at install time with their licence files. A test keeps them from
[competing with each other](#keeping-skills-from-competing).

"You" means you invoke it with `/name`. "Claude" means it loads when the task fits (you can also
invoke it).

## Included

### Own

| Skill | Trigger | What it does |
| --- | --- | --- |
| `deep-review` | you | Runs the read-only `deep-reviewer` subagent on the current change, with slop-check's output as leads. See [checks](checks.md#the-reviewer). |
| `build-review` | you | Executor/critic loop, tests first: the `executor` writes acceptance tests as expected failures, a critic checks them, the executor builds; then a fresh `deep-reviewer` critiques each round with slop-check and mutation results, and the executor fixes or disputes with evidence, up to 3 rounds. `--panel` adds critics (Codex too, if installed); `--no-tests-first` for refactors. See [how it works](how-it-works.md#the-executorcritic-loop). |
| `build-plan` | you | The same loop over a whole plan. You approve the task list once; each task then goes through `build-review`'s loop and is committed, with progress kept outside the repo so the next run resumes. Risky tasks (auth, secrets, payments, destructive migrations, contracts, deploys) pause for your sign-off, and anything the loop can't settle stops it. See [how it works](how-it-works.md#running-a-plan-build-plan). |
| `ship` | you | Go/no-go before production: the project's own checks, then fresh read-only reviewers in parallel with specialist lenses (security, tests, and for web UI performance and accessibility), then launch readiness. Returns GO or NO-GO with a mandatory rollback plan. See [how it works](how-it-works.md#release-check-ship). |
| `harness-tune` | you | With no argument, harvests captured lessons and promotes recurring ones ([how](learning.md)). Otherwise proposes changes from evidence: reads the harness log first, prefers the most deterministic fix (type → lint → arch → test → heuristic → hook → prose), probes each candidate check on recorded cases and recent commits, writes the measured effect into the log, and re-checks every rule after a model switch. Applies nothing until you approve. |

### Core: [mattpocock/skills](https://github.com/mattpocock/skills), MIT

| Skill | Trigger | Why it's here |
| --- | --- | --- |
| `grill-me` + `grilling` | you | The most expensive agent failure is building the wrong thing well. This interviews you in rounds over the unresolved decisions, gives a recommended answer for each, looks up facts itself, and stops only when nothing is left assumed. |
| `diagnosing-bugs` | Claude | Refuses to theorise until it has one fast, deterministic command that goes red on *this* bug. Then: minimise, 3–5 falsifiable hypotheses, one variable at a time, tagged debug logs removed at the end, a regression test at the right seam. |
| `improve-codebase-architecture` | you | Per-diff checks can't see slow decay. This surveys the codebase, weighted toward recently changed areas, for shallow modules and leaky seams, and presents candidates as an HTML report before grilling you on one. It proposes; you decide. |
| `codebase-design`, `domain-modeling` | Claude | Used by the above: deep-module vocabulary and the deletion test ("if deleting it makes complexity vanish, it was a pass-through"), and a lazily created `GLOSSARY.md` and ADRs. |
| `handoff` | you | Writes the session to a handoff document in the temp directory, so a fresh session continues without dragging the old context along. |

### Core: [addyosmani/agent-skills](https://github.com/addyosmani/agent-skills), MIT

The parts of the delivery lifecycle the harness didn't cover. The gate checks that code is correct
and simple. These cover what it can't see: whether it's safe, fast, observable, and ready to ship.

| Skill | Trigger | Why it's here |
| --- | --- | --- |
| `security-and-hardening` | Claude | A workflow per attack surface (input, auth, data, uploads, SSRF, secrets, dependencies, LLM output), each linked to worked code in its references. The standards say *what* (validate, authorise); this says *how*, with the traps. |
| `performance-optimization` | Claude | Measure first, then fix the one thing the profile shows: N+1 queries, unbounded fetches, indexes checked with `EXPLAIN ANALYZE`, pool exhaustion, caching with correct keys, Core Web Vitals. Stack-wide, where the React pack's skill is React-only. |
| `observability-and-instrumentation` | Claude | Structured logs, metrics and traces for new code paths, and alerts on symptoms users feel. A gate can prove code works before merge; this is how you know it still works after. |
| `shipping-and-launch` | Claude | Pre-launch checklist, feature flags, staged rollout and a rollback plan. `/ship` runs it. |
| `deprecation-and-migration` | Claude | Removing or replacing a system without breaking its users: find every consumer, migrate, then delete. The everyday work in an existing codebase. |
| `ci-cd-and-automation` | Claude | Setting up the pipeline that makes the project's checks block a merge, for everyone and not only for Claude. |
| `source-driven-development` | Claude | Checks a framework-specific decision against the current official docs instead of training data, and cites them. |

Its `npx` commands (Lighthouse, bundle analysers) ask before they run, like any `npx` call under the
harness.

### Supabase pack: [supabase/agent-skills](https://github.com/supabase/agent-skills), MIT

| Skill | Trigger | Why it's here |
| --- | --- | --- |
| `supabase` | Claude | Official. A security checklist for Supabase-specific traps that fail silently: views bypassing RLS, UPDATE needing a SELECT policy, `user_metadata` in policies, `TO authenticated` without an ownership check, `SECURITY DEFINER` functions. Also the CLI and schema workflows, and checking current docs instead of trusting training data. |
| `supabase-postgres-best-practices` | Claude | Official. Rules across query performance, connections, RLS, schema, locking and data access, each with incorrect and correct SQL. Applies to any Postgres. |

The pack's own rule adds the hard limits: SQL against the local database only, RLS in the same
migration that creates a table, service-role key only server-side, policies tested as a second user.

### React pack: [vercel-labs/agent-skills](https://github.com/vercel-labs/agent-skills), MIT (declared per skill; no LICENSE file upstream, so a NOTICE says so) · [anthropics/skills](https://github.com/anthropics/skills), Apache-2.0 · [addyosmani/agent-skills](https://github.com/addyosmani/agent-skills), MIT

| Skill | Trigger | Why it's here |
| --- | --- | --- |
| `vercel-react-best-practices` | Claude | Performance rules prioritised by impact: waterfalls, re-renders, bundle size. In Vite single-page apps most server-side rules don't apply; the rest do. |
| `web-design-guidelines` | you | Accessibility and UX audit of the files you name, in `file:line` format. Its rules ship as a pinned, checksummed snapshot; nothing is fetched at review time. |
| `webapp-testing` | Claude | Drives the running app with Playwright so UI changes are checked in a browser, not assumed. Needs Python 3, `pip install playwright` and `playwright install chromium`. |
| `frontend-ui-engineering` | Claude | Building UI: component structure, states (loading, empty, error), responsive layout and accessibility from the start. The other two React skills review; this one builds. |
| `accessibility-engineering` | Claude | A WCAG 2.2 AA audit and remediation workflow. Its script runs axe-core and pa11y at pinned versions through `npx`, which asks first. |

## Reviewer personas

`/ship` reviews a change through specialist lenses. The lenses are Addy Osmani's reviewer personas,
fetched like the skills into `~/.claude/ai-harness/personas/`: `security-auditor` and `test-engineer`
in the core, `web-performance-auditor` and `accessibility-auditor` with the React pack. They are not
installed as agents. Upstream they have every tool, including Edit and Write; here each one runs as
the read-only `deep-reviewer` told to review through that persona's checklist, so no reviewer can
change the code it reviews.

## Not included, and why

| Collection | Reason |
| --- | --- |
| Superpowers (obra) | A complete, mandatory workflow (brainstorm → worktree → detailed plan → subagent per task → TDD that deletes code written before tests). It competes with this harness's loop rather than filling a gap. |
| The rest of Addy Osmani's agent-skills | Each overlaps a skill above, and [the overlap check](#keeping-skills-from-competing) scores them as competing: `test-driven-development` and `debugging-and-error-recovery` (`/build-review`, `diagnosing-bugs`), `interview-me` (`grill-me`), `api-and-interface-design` (`codebase-design`), `code-review-and-quality` (`/deep-review`), `browser-testing-with-devtools` (`webapp-testing`). The planning skills (`spec-driven-development`, `planning-and-task-breakdown`, `incremental-implementation`, `doubt-driven-development`) are covered by `/grill-me`, plan mode, `/build-plan` and the critic. `documentation-and-adrs` competes with `domain-modeling` for ADRs, `git-workflow-and-versioning` loads on every code change, and `context-engineering` is what this harness already is. `constraint-driven-development` asks you to wire checks into a post-edit hook; the gate is that hook. |
| Karpathy guidelines | Think first, simplicity, surgical changes, goal-driven execution: all already in `standards.md`. |
| Matt Pocock's ticket flows (`triage`, `to-tickets`, `implement-spec`, `wayfinder`) | Built around team issue trackers. |
| Vercel composition patterns | Pushes compound-component abstractions into app code, against the simplicity rules. |
| Very large collections (hundreds of skills) | Unvetted, and every skill Claude can trigger is another chance for the wrong one to fire. |

## Keeping skills from competing

Claude picks a skill by matching your request against every skill's name and description. If two
descriptions use the same words, which one runs is a coin toss, and every collection added makes
that likelier. [`scripts/skill-overlap.mjs`](../scripts/skill-overlap.mjs) scores every pair of
skills Claude can load on its own by the TF-IDF cosine similarity of their descriptions. It's the
lexical check addyosmani/agent-skills runs in CI. `test/run.sh` installs everything and fails above
0.20, except for pairs listed with a reason in
[`skill-overlap.allow`](../scripts/skill-overlap.allow).

The limit was set on evidence. Every Addy skill rejected above for overlap scores between 0.21 and 0.34
against the skill it duplicates. The kept ones score at most 0.19, apart from two allowed pairs: the
two Supabase skills (a designed pair) and the two performance skills (stack-wide versus React).
Similar words don't always mean a real collision, and different words can still cover the same job,
so treat a failure as a prompt to read both skills, not as a verdict. Run it on your own install with
`node scripts/skill-overlap.mjs`.

## Updating

```bash
scripts/vendor-skills.sh --latest   # move every skill to its upstream HEAD and rewrite vendor.tsv
git diff vendor.tsv                 # which commits moved
diff -r <old> vendor/               # read what changed: these are instructions your agent follows
```

Keep what you trust (or revert `vendor.tsv` lines you don't), add a [harness-log](../harness-log.md)
entry, commit, and re-run `./install.sh`. Without `--latest`, the script restores exactly the pinned versions.
To add a skill, add a line to `vendor.tsv` (skill, destination `core` or `packs/<name>`, repo, path, commit).
A path ending in `.md` is a reviewer persona rather than a skill folder. An upstream description change can
trip the overlap check; read both skills before allow-listing the pair.
