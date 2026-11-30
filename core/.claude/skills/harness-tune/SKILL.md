---
name: harness-tune
description: Turn recurring mistakes into harness changes. With no argument, harvests captured lessons (your corrections, staff-review findings, auto memory feedback, PR review comments) and promotes the recurring ones to checks. With an argument, investigates one problem or a model switch.
disable-model-invocation: true
argument-hint: "[nothing to harvest lessons | what went wrong | 'model changed to <name>']"
---

You maintain this repo's AI coding harness. Trigger: $ARGUMENTS

Read `.claude/harness-log.md` in full first. It records why each rule exists, what it was expected
to do, and what happened. Then read the rules (`.claude/rules/`, and `~/.claude/rules/standards.md` if
the harness is installed per machine), CLAUDE.md, `.claude/settings.json`, `.claude/hooks/`,
`.oxlintrc.json`, `.dependency-cruiser.cjs`, `scripts/slop-check.mjs`, and `scripts/db-check.sh` if present.

## 1. Gather evidence

If the trigger is empty or "harvest", collect lessons from every source that exists:

- `.claude/lessons/inbox.md`: prompts the capture hook flagged as corrections. Many are false
  positives ("don't worry about it"); drop those.
- `.claude/lessons/reviews.md`: every `/staff-review` result, with date and commit.
- Your auto memory: the `feedback` notes in this project's memory directory (its MEMORY.md index is
  already in your context; read the topic files it points to).
- PR review comments, if `gh` works and the repo has a GitHub remote: for the last 10 merged PRs,
  `gh pr list --state merged --limit 10 --json number,title` then
  `gh api repos/{owner}/{repo}/pulls/<n>/comments --jq '.[].body'` and
  `gh pr view <n> --json reviews --jq '.reviews[].body'`. Skip bots that only summarise.

Otherwise, the trigger names the problem: gather evidence for it from the same sources and `git log`.

## 2. Cluster and count

Group the lessons by root cause, stated as observed agent behaviour ("adds try/catch that returns
null", not "error handling"). For each cluster give: count, sources, dates, one or two quoted examples.
Match clusters to existing harness-log entries by meaning, not wording; reuse their IDs.

Promote a cluster only if it happened **at least twice**, or once with real damage (a bug shipped, data
or security at risk). One-offs stay in the inbox: one incident is an anecdote, and a rule written
from it over-fits. Say which clusters you're leaving and why.

## 3. Choose the strongest fix

For each promoted cluster pick the most deterministic fix that works, in this order:
type → lint rule → arch rule → test → slop-check heuristic → hook → one line of prose.
Prose goes in CLAUDE.md if it's specific to this repo, in `standards.md` only if it would hold in
every project (flag that change for the canonical harness repo; it affects every project).
If an existing prose line can now be replaced by a check, propose removing the line.
If an existing log entry already tried this fix and it failed, don't repeat it: say what's different.

## 4. Fill in outcomes

For active log entries with an empty "Observed", use the evidence: did the problem recur after the
change? Propose what to record. Say when evidence is missing. On a model change, go through every
active entry: does the problem still occur with the new model? Propose keep / revise / remove.
Removing a rule keeps its log entry.

## 5. Propose

Output, in this order: the clusters table, the proposed edits as a diff, and the new or updated
log entries, each with an Expected line (an observable effect and how to check it). Apply nothing
until the user approves.

After the user approves and the edits are applied:
- remove the promoted items from `.claude/lessons/inbox.md` and the promoted review sections from
  `.claude/lessons/reviews.md`; keep the one-offs;
- delete auto-memory feedback notes that are now enforced by a check or rule, so the same lesson isn't
  carried twice.

Keep CLAUDE.md under ~60 lines and standards.md under ~100; if either is over, propose what to merge or cut.
