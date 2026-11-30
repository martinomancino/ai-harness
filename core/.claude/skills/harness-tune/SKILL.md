---
name: harness-tune
description: Turn recurring mistakes into harness changes. With no argument, harvests captured lessons (your corrections, staff-review findings, auto memory feedback, PR review comments) and promotes the recurring ones to checks. With an argument, investigates one problem or a model switch.
disable-model-invocation: true
argument-hint: "[nothing to harvest lessons | what went wrong | 'model changed to <name>']"
---

You maintain the user's AI coding harness. Trigger: $ARGUMENTS

The harness is installed in `~/.claude` (its hooks and scripts in `@HARNESS@`) from a source
repository: `cat @HARNESS@/source` prints its path. **Treat the installed copy as a build output.** Every harness change goes into the source
repository, then the user re-runs its `install.sh`; an edit made directly in `@HARNESS@` is lost on the
next install. If the source path is missing or doesn't exist, say so and propose the edits as a diff
against the installed files for the user to copy into their source.

Read the source's `harness-log.md` in full first. It records why each rule exists, what
it was expected to do, and what happened. Then read the source's `core/.claude/rules/`,
`core/.claude/ai-harness/hooks/`, `core/.claude/settings.json` and
`core/.claude/ai-harness/scripts/slop-check.mjs`, and the
current project's CLAUDE.md and lint configuration, if it has them.

## 1. Gather evidence

If the trigger is empty or "harvest", collect lessons from every source that exists. `bash
@HARNESS@/scripts/lessons.sh path` prints this project's lessons folder:

- `inbox.md` there: prompts the capture hook flagged as corrections. Many are false positives
  ("don't worry about it"); drop those.
- `reviews.md` there: every staff-review result, with date and commit.
- Your auto memory: the `feedback` notes in this project's memory directory (its MEMORY.md index is
  already in your context; read the topic files it points to).
- PR review comments, if `gh` works and the repo has a GitHub remote: for the last 10 merged PRs,
  `gh pr list --state merged --limit 10 --json number,title` then
  `gh api repos/{owner}/{repo}/pulls/<n>/comments --jq '.[].body'` and
  `gh pr view <n> --json reviews --jq '.reviews[].body'`. Skip bots that only summarise.
- Other projects: `ls @HARNESS@/lessons/` lists every project with lessons (each folder's
  `project` file holds its path). A mistake seen in two projects is stronger evidence for a harness
  rule than two in one; check them when a cluster could be universal.

Otherwise, the trigger names the problem: gather evidence for it from the same sources and `git log`.

## 2. Cluster and count

Group the lessons by root cause, stated as observed agent behaviour ("adds try/catch that returns
null", not "error handling"). For each cluster give: count, sources, dates, one or two quoted examples.
Match clusters to existing harness-log entries by meaning, not wording; reuse their IDs.

Promote a cluster only if it happened **at least twice**, or once with real damage (a bug shipped, data
or security at risk). One-offs stay in the inbox: one incident is an anecdote, and a rule written
from it over-fits. Say which clusters you're leaving and why.

## 3. Choose the strongest fix, in the right place

Decide first whether the lesson is about **this project** or **every project**:

- **This project** (its domain, its layout, its libraries): fix it in the project, as an ordinary
  change the user reviews: a type, a rule in the project's own lint config, a test, or a line in its
  CLAUDE.md. The harness doesn't install anything into projects, so this is the project's own code.
- **Every project:** fix it in the harness source: a slop-check heuristic, a hook, or a line in
  `standards.md`. These affect every repo on the machine, so the bar is higher.

Within either, pick the most deterministic fix that works:
type → lint rule → test → slop-check heuristic → hook → one line of prose.
If an existing prose line can now be replaced by a check, propose removing the line.
If an existing log entry already tried this fix and it failed, don't repeat it: say what's different.

## 4. Fill in outcomes

For active log entries with an empty "Observed", use the evidence: did the problem recur after the
change? Propose what to record. Say when evidence is missing. On a model change, go through every
active entry: does the problem still occur with the new model? Propose keep / revise / remove.
Removing a rule keeps its log entry.

## 5. Propose

Output, in this order: the clusters table, the proposed edits as a diff (marked project or harness),
and the new or updated log entries, each with an Expected line (an observable effect and how to
check it). Apply nothing until the user approves.

After the user approves and the edits are applied:
- for harness changes, remind the user to re-run `install.sh` from the source and commit there;
- remove the promoted items from `inbox.md` and the promoted review sections from `reviews.md`;
  keep the one-offs;
- delete auto-memory feedback notes that are now enforced by a check or rule, so the same lesson isn't
  carried twice.

Keep each CLAUDE.md under ~60 lines and standards.md under ~100; if either is over, propose what to merge or cut.
