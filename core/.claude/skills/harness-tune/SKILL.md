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

Within either, pick the most deterministic fix that works, and that survives the probe in step 4:
type → lint rule → test → slop-check heuristic → hook → one line of prose.
If an existing prose line can now be replaced by a check, propose removing the line.
If an existing log entry already tried this fix and it failed, don't repeat it: say what's different.

## 4. Probe each candidate check before proposing it

A rule that sounds right can miss the real cases or fire on correct code. Measure every proposed
check on this repository before the user sees it:

1. **Write examples.** For each recorded instance in the cluster, a minimal `bad` file reproducing
   the mistake (from the finding or correction). Then one to three `good` files: correct code that
   looks similar, the near-misses a careless rule would catch. Put them in a temporary folder.
2. **Run the probe** from the repository root:
   - a line rule: `node @HARNESS@/scripts/probe.mjs --pattern '<regex>' --bad <f>... --good <f>...`
     (add `--scope test` for rules about tests);
   - anything else: `--command '<cmd>'`, run in a scratch checkout of each recent commit with
     `$PROBE_FILES` and `$PROBE_BASE` set. The command flags a commit by exiting non-zero (invert a
     search: `! grep -n '<pattern>' $PROBE_FILES`). For example, the project linter with only the candidate
     rule: `pnpm exec oxlint -A all -D <rule> $PROBE_FILES`; or an edited copy of slop-check:
     `node /tmp/slop-check.mjs --quiet --base "$PROBE_BASE" $PROBE_FILES`.
3. **Judge every history hit it lists:** a real instance of the mistake, or a false positive? Read
   the code at that commit (`git show <sha>:<path>`) when the line alone doesn't say.
4. **Decide:**
   - a missed `bad` example or a flagged `good` one: fix the rule and probe again;
   - more than about a third of the judged hits are false positives: it isn't a reliable check.
     Narrow it, make it a warning, or fall back to a reviewer instruction;
   - it fires on a large share of commits: it will be noise; say so.
5. **Carry the numbers forward** into the proposal and the log entry's Expected line, for example:
   "catches 3/3 recorded cases and 0/2 near-misses; on the last 100 commits it flagged 6 lines:
   5 real, 1 false positive."

Say when the probe is weak: fewer than about 20 commits in scope, or a fix that can't be probed
(prose, a type). When the change is approved, the examples become tests: for slop-check, add them to
the harness's `test/run.sh`; for a project lint rule, wherever the project keeps lint fixtures, if it does.

## 5. Fill in outcomes

For active log entries with an empty "Observed", use the evidence: did the problem recur after the
change? Propose what to record. Say when evidence is missing. On a model change, go through every
active entry: does the problem still occur with the new model? Propose keep / revise / remove.
Removing a rule keeps its log entry.

## 6. Propose

Output, in this order: the clusters table, the probe results for each proposed check, the proposed
edits as a diff (marked project or harness), and the new or updated log entries, each with an
Expected line (the probe's numbers, and how to check the effect later). Apply nothing until the user approves.

After the user approves and the edits are applied:
- for harness changes, remind the user to re-run `install.sh` from the source and commit there;
- remove the promoted items from `inbox.md` and the promoted review sections from `reviews.md`;
  keep the one-offs;
- delete auto-memory feedback notes that are now enforced by a check or rule, so the same lesson isn't
  carried twice.

Keep each CLAUDE.md under ~60 lines and standards.md under ~100; if either is over, propose what to merge or cut.
