# How the harness learns

The model doesn't change. What changes is the harness around it. "Learning" here means one thing:
**a mistake that happens twice becomes a check, so it can't happen a third time.**

```mermaid
flowchart LR
    subgraph capture["Capture (automatic)"]
        C1["Your corrections<br/>UserPromptSubmit hook"]
        C2["/staff-review findings<br/>SubagentStop hook"]
        C3["Claude Code auto memory<br/>feedback notes"]
        C4["PR review comments<br/>via gh"]
    end
    capture --> T["/harness-tune<br/>cluster by root cause, count"]
    T -- "seen twice, or once with real damage" --> F["strongest fix:<br/>type → lint → arch → test<br/>→ slop-check → hook → prose"]
    T -- one-off --> K["stays in the inbox"]
    F --> L["harness-log entry<br/>expected effect"]
    L -. next harvest checks it worked .-> T
```

## Capture

| Source | How it's captured | Where it goes |
| --- | --- | --- |
| Corrections you type ("don't…", "stop…", "I told you…", "why did you…", "too complex") | `capture-lesson.sh` on every prompt. Broad pattern: a false positive costs one line of triage, a missed correction costs a repeat | `.claude/lessons/inbox.md` |
| `/staff-review` results | `capture-review.sh` when the `staff-reviewer` subagent finishes, with date and commit. The reviewer itself stays read-only | `.claude/lessons/reviews.md` |
| Things you ask Claude to remember | Claude Code's own [auto memory](https://code.claude.com/docs/en/memory), on by default | `~/.claude/projects/<project>/memory/` |
| Human or bot review comments on GitHub PRs | read by `/harness-tune` with `gh` at harvest time | not stored |

`.claude/lessons/` is gitignored by the installer: raw prompts can contain pasted secrets or private
notes. What gets committed is the result of promotion (the new check and its log entry), not the raw material.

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
5. proposes a diff plus log entries with an expected effect, and applies nothing until you approve.

After you approve, it clears the promoted items from the inbox and deletes auto-memory notes that are
now enforced, so the same lesson isn't carried twice: once as a check and once as prose.

## Why not just rely on auto memory?

Claude Code's auto memory is good at capturing, and the harness reads it. On its own it falls short
for this purpose:

- it's **prose**, loaded as context, so it's followed most of the time rather than every time;
- it's **machine-local**: not shared across machines, with cloud sessions, or between projects;
- it's **not loaded into subagents**, so the reviewer never sees it;
- it **grows**: only the first 200 lines of its index load each session, and older lessons fall off.

The harness keeps auto memory as one input and moves anything that recurs to a rung that can't fall off.

## Lessons that apply everywhere

If a cluster is stack-neutral (say, the agent keeps writing pass-through services), `/harness-tune`
flags the fix for the canonical harness repo: `standards.md`, slop-check or the Oxlint template. Make
the change there and re-install, and every project gets it, not just the one where it was noticed.

## Limits

- The correction pattern is English and keyword-based. Corrections phrased politely enough ("could we
  go back to the simpler version?") can slip through; ask Claude to remember them, or add the phrase.
- Clustering and the twice-seen threshold are judgement calls made by the model during harvest. That's
  why harvest only proposes and you approve.
- A promoted check is only as good as its expected-effect line. The next harvest checks it against
  new evidence; entries that didn't work get revised, not quietly kept.
