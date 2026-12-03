# How the harness learns

The model doesn't change. What changes is the harness around it. "Learning" here means one thing:
**a mistake that happens twice becomes a check, so it can't happen a third time.**

```mermaid
flowchart LR
    subgraph capture["Capture (automatic)"]
        C1["Your corrections<br/>UserPromptSubmit hook"]
        C2["review findings<br/>SubagentStop hook"]
        C3["Claude Code auto memory<br/>feedback notes"]
        C4["PR review comments<br/>via gh"]
    end
    capture --> T["/harness-tune<br/>cluster by root cause, count"]
    T -- "seen twice, or once with real damage" --> F["strongest fix:<br/>type → lint → arch → test<br/>→ slop-check → hook → prose"]
    T -- one-off --> K["stays in the inbox"]
    F --> P["probe on history:<br/>recorded cases, near-misses,<br/>last 100 commits"]
    P -- "misses or false alarms" --> F
    P --> L["harness-log entry<br/>expected effect, with the numbers"]
    L -. next harvest checks it worked .-> T
```

## Capture

| Source | How it's captured | Where it goes |
| --- | --- | --- |
| Corrections you type ("don't…", "stop…", "I told you…", "why did you…", "too complex") | `capture-lesson.sh` on every prompt. Broad pattern: a false positive costs one line of triage, a missed correction costs a repeat | `inbox.md` |
| Review results from `/deep-review`, `/build-review` and `/build-plan` critics, and `/ship`'s specialist reviewers | `capture-review.sh` whenever a `deep-reviewer` subagent finishes, with date and commit. The reviewer itself stays read-only | `reviews.md` |
| Things you ask Claude to remember | Claude Code's own [auto memory](https://code.claude.com/docs/en/memory), on by default | `~/.claude/projects/<project>/memory/` |
| Human or bot review comments on GitHub PRs | read by `/harness-tune` with `gh` at harvest time | not stored |

Lessons are kept per project but outside it, in `~/.claude/ai-harness/lessons/<project>-<hash>/`
(`bash ~/.claude/ai-harness/scripts/lessons.sh path` prints the folder for the current repo). Raw
prompts can contain pasted secrets or private notes, so they never sit in a repo. What gets committed
is the result of promotion (a check and its log entry), not the raw material.

The reviewer reads its own past reviews before each run and marks findings it has reported before as
**(recurring)**, which makes them easy to spot at harvest time.

When five or more lessons are waiting, a `SessionStart` hook tells Claude, which mentions once that
`/harness-tune` is due. It's silent otherwise.

## Promote

Run `/harness-tune` with no argument. It:

1. gathers every source above;
2. clusters lessons by root cause, stated as behaviour ("adds try/catch that returns null"), and
   counts them, matching existing harness-log entries by meaning;
3. promotes clusters seen **at least twice**, or once with real damage (a shipped bug, data or
   security at risk). One-offs stay in the inbox: a rule written from one incident over-fits;
4. picks the most deterministic fix, using the same ladder as every other rule, and refuses to repeat
   a fix the log says already failed;
5. **probes** each proposed check on the repository before showing it to you (below);
6. proposes a diff plus log entries with an expected effect, and applies nothing until you approve.

After you approve, it clears the promoted items from the inbox and deletes auto-memory notes that are
now enforced, so the same lesson isn't carried twice: once as a check and once as prose.

## Probe: measure a rule before adopting it

A rule written from two incidents can still miss the real cases or fire on correct code, and you'd
only find out after it's been annoying you for a week. So `/harness-tune` measures each candidate
check first, with [`probe.mjs`](../core/.claude/ai-harness/scripts/probe.mjs):

- **Recorded cases.** It writes a minimal example of each instance in the cluster (`--bad`) and one to
  three near-misses: correct code that looks similar (`--good`). The rule must flag every bad example
  and none of the good ones.
- **History.** It replays the rule over the last 100 commits and lists every place it would have
  fired. A line rule (`--pattern`) is checked on added lines; anything else (`--command`), such as
  the project's linter with only the candidate rule or an edited copy of slop-check, runs in a
  scratch checkout of each commit and flags it by exiting non-zero, as linters do. The working tree
  is never touched.
- **Judgement.** Claude reads each history hit and calls it a real instance or a false positive.

```text
probe: /\?\? \[\]/ on source files
examples: 3/3 bad flagged, 0/2 good flagged
history: 87 commits touching source files (4120 added lines); flagged 6 lines in 5 commits (6%)
Judge each: a real instance of the mistake, or a false positive?
  9f2c41aa  src/services/orders.ts:41  return order.items ?? [];
  ...
```

A rule that misses a recorded case or flags a near-miss gets fixed and probed again. One where more
than about a third of the judged hits are false positives becomes a warning, gets narrowed, or goes
back to being a reviewer instruction. The numbers go into the harness-log entry ("catches 3/3
recorded cases, 0/2 near-misses; 6 history hits, 5 real"), so the next harvest has a baseline to
check the rule against, and the examples become test cases once the rule is approved.

The idea of probing candidate harness edits before composing them comes from Harness²
([arXiv:2610.14224](https://arxiv.org/abs/2610.14224)), which does it without ground truth and
without a human. Here the ground truth is your own history and the call stays yours.

## Why not just rely on auto memory?

Claude Code's auto memory is good at capturing, and the harness reads it. On its own it falls short
for this purpose:

- it's **prose**, loaded as context, so it's followed most of the time rather than every time;
- it's **per project**, so a mistake you correct in five repos is five separate notes;
- it's **not loaded into subagents**, so the reviewer never sees it;
- it **grows**: only the first 200 lines of its index load each session, and older lessons fall off.

The harness keeps auto memory as one input and moves anything that recurs to a rung that can't fall off.

## Lessons that apply everywhere

`/harness-tune` decides where each fix belongs:

- **This project** (its domain, layout or libraries): a type, a rule in the project's own lint config,
  a test, or a line in its CLAUDE.md. An ordinary change to the project's code, reviewed by you.
- **Every project** (say, the agent keeps writing pass-through services): `standards.md`, slop-check
  or a hook, in the harness source repo (`~/.claude/ai-harness/source` records where it is). Make the
  change there and re-run `install.sh`, and every project gets it.

Because lessons from all projects sit side by side, harvest can also notice a mistake recurring
across repos, which is the strongest case for a harness-wide rule.

## Limits

- The correction pattern is English and keyword-based. Corrections phrased politely enough ("could we
  go back to the simpler version?") can slip through; ask Claude to remember them, or add the phrase.
- Clustering and the twice-seen threshold are judgement calls made by the model during harvest. That's
  why harvest only proposes and you approve.
- The probe is only as good as the history: in a young repo with a few dozen commits, its history
  numbers say little, and `/harness-tune` says so. The recorded-case and near-miss examples still hold.
- A promoted check is only as good as its expected-effect line. The next harvest checks it against
  new evidence; entries that didn't work get revised, not quietly kept.
