# Skills

Three skills are this repo's own. The rest are third-party: chosen one by one to fill a gap the harness
doesn't cover, read before adoption, pinned to an exact commit in [`vendor.tsv`](../vendor.tsv), and
fetched from their authors at install time with their licence files.

"You" means you invoke it with `/name`. "Claude" means it loads when the task fits (you can also
invoke it).

## Included

### Own

| Skill | Trigger | What it does |
| --- | --- | --- |
| `staff-review` | you | Runs the read-only `staff-reviewer` subagent on the current change, with slop-check's output as leads. See [checks](checks.md#the-reviewer). |
| `build-review` | you | Executor/critic loop, tests first: the `executor` writes acceptance tests as expected failures, a critic checks them, the executor builds; then a fresh `staff-reviewer` critiques each round with slop-check and mutation results, and the executor fixes or disputes with evidence, up to 3 rounds. `--panel` adds critics (Codex too, if installed); `--no-tests-first` for refactors. See [how it works](how-it-works.md#the-executorcritic-loop). |
| `harness-tune` | you | With no argument, harvests captured lessons and promotes recurring ones ([how](learning.md)). Otherwise proposes changes from evidence: reads the harness log first, prefers the most deterministic fix (type → lint → arch → test → heuristic → hook → prose), probes each candidate check on recorded cases and recent commits, writes the measured effect into the log, and re-checks every rule after a model switch. Applies nothing until you approve. |

### Core: [mattpocock/skills](https://github.com/mattpocock/skills), MIT

| Skill | Trigger | Why it's here |
| --- | --- | --- |
| `grill-me` + `grilling` | you | The most expensive agent failure is building the wrong thing well. This interviews you in rounds over the unresolved decisions, gives a recommended answer for each, looks up facts itself, and stops only when nothing is left assumed. |
| `diagnosing-bugs` | Claude | Refuses to theorise until it has one fast, deterministic command that goes red on *this* bug. Then: minimise, 3–5 falsifiable hypotheses, one variable at a time, tagged debug logs removed at the end, a regression test at the right seam. |
| `improve-codebase-architecture` | you | Per-diff checks can't see slow decay. This surveys the codebase, weighted toward recently changed areas, for shallow modules and leaky seams, and presents candidates as an HTML report before grilling you on one. It proposes; you decide. |
| `codebase-design`, `domain-modeling` | Claude | Used by the above: deep-module vocabulary and the deletion test ("if deleting it makes complexity vanish, it was a pass-through"), and a lazily created `GLOSSARY.md` and ADRs. |
| `handoff` | you | Writes the session to a handoff document in the temp directory, so a fresh session continues without dragging the old context along. |

### Supabase pack: [supabase/agent-skills](https://github.com/supabase/agent-skills), MIT

| Skill | Trigger | Why it's here |
| --- | --- | --- |
| `supabase` | Claude | Official. A security checklist for Supabase-specific traps that fail silently: views bypassing RLS, UPDATE needing a SELECT policy, `user_metadata` in policies, `TO authenticated` without an ownership check, `SECURITY DEFINER` functions. Also the CLI and schema workflows, and checking current docs instead of trusting training data. |
| `supabase-postgres-best-practices` | Claude | Official. Rules across query performance, connections, RLS, schema, locking and data access, each with incorrect and correct SQL. Applies to any Postgres. |

The pack's own rule adds the hard limits: SQL against the local database only, RLS in the same
migration that creates a table, service-role key only server-side, policies tested as a second user.

### React pack: [vercel-labs/agent-skills](https://github.com/vercel-labs/agent-skills), MIT (declared per skill; no LICENSE file upstream, so a NOTICE says so) · [anthropics/skills](https://github.com/anthropics/skills), Apache-2.0

| Skill | Trigger | Why it's here |
| --- | --- | --- |
| `vercel-react-best-practices` | Claude | Performance rules prioritised by impact: waterfalls, re-renders, bundle size. In Vite single-page apps most server-side rules don't apply; the rest do. |
| `web-design-guidelines` | you | Accessibility and UX audit of the files you name, in `file:line` format. Its rules ship as a pinned, checksummed snapshot; nothing is fetched at review time. |
| `webapp-testing` | Claude | Drives the running app with Playwright so UI changes are checked in a browser, not assumed. Needs Python 3, `pip install playwright` and `playwright install chromium`. |

## Not included, and why

| Collection | Reason |
| --- | --- |
| Superpowers (obra) | A complete, mandatory workflow (brainstorm → worktree → detailed plan → subagent per task → TDD that deletes code written before tests). It competes with this harness's loop rather than filling a gap. |
| Addy Osmani's agent-skills | Excellent, but 24 skills covering the whole lifecycle. Same overlap problem. Its idea of fanning out to parallel specialist reviewers is worth borrowing if `/staff-review` starts missing security issues. |
| Karpathy guidelines | Think first, simplicity, surgical changes, goal-driven execution: all already in `standards.md`. |
| Matt Pocock's ticket flows (`triage`, `to-tickets`, `implement-spec`, `wayfinder`) | Built around team issue trackers. |
| Vercel composition patterns | Pushes compound-component abstractions into app code, against the simplicity rules. |
| Very large collections (hundreds of skills) | Unvetted, and every skill Claude can trigger is another chance for the wrong one to fire. |

## Updating

```bash
scripts/vendor-skills.sh --latest   # move every skill to its upstream HEAD and rewrite vendor.tsv
git diff vendor.tsv                 # which commits moved
diff -r <old> vendor/               # read what changed: these are instructions your agent follows
```

Keep what you trust (or revert `vendor.tsv` lines you don't), add a [harness-log](../harness-log.md)
entry, commit, and re-run `./install.sh`. Without `--latest`, the script restores exactly the pinned versions.
To add a skill, add a line to `vendor.tsv` (skill, destination `core` or `packs/<name>`, repo, path, commit).
