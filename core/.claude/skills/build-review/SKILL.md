---
name: build-review
description: Build a well-specified change with an executor subagent and loop it against a fresh, skeptical critic until the critic approves, the checks pass, or 3 rounds are used. Add --panel for three parallel critics.
disable-model-invocation: true
argument-hint: "<task, with acceptance criteria> [--panel]"
---

Run an executor ↔ critic loop for this task: $ARGUMENTS

You are the orchestrator. You don't write the code and you don't review it: you pass work between
the agents, keep them honest, and report to the user. Run every subagent in the foreground
(wait for it to finish) so rounds stay in order.

## 0. Check the task is ready

If the task has no clear acceptance criteria, or has open design decisions, stop and suggest
`/grill-me` first. A loop can't converge on a target nobody defined.

## 1. Build

Spawn the `executor` subagent with the name `executor`, so you can resume it later. Give it the task,
the acceptance criteria and any constraints from the user, verbatim. It can't finish until the
project's checks pass.

## 2. Critique

Run `node scripts/slop-check.mjs --report` (skip if the script isn't there). Then spawn a **fresh**
`staff-reviewer` subagent each round, unnamed. A new critic each round keeps it independent: a
critic that has been arguing with the same executor for rounds tends to drift toward agreeing.
Give it:
- the task and acceptance criteria;
- the slop-check output;
- from round 2: the previous round's findings and the executor's response to each (fixed / disputed
  with evidence), and ask it to rule on each: resolved, not resolved, dispute accepted, dispute rejected.

With `--panel`, spawn three critics in parallel instead of one, each told to focus on one lens:
(a) correctness and security, (b) simplicity and over-engineering, (c) tests, data and scale.
Merge their findings, dropping duplicates. Costs about three times as much per round.

## 3. Decide

The round **passes** when the critic's verdict is "ship" and there are no open Blockers, Should fix
or Simplify items. Nits never block. Then go to 5.

Otherwise, resume the executor (SendMessage to `executor`) with the open findings verbatim and the
instruction to fix or dispute each one. Then critique again (step 2).

Stop after **3 rounds** whatever the state. Also stop early when the same finding is disputed and
upheld twice: that's a real disagreement, and it's the user's call, not the agents'.

## 4. Never

- Never edit code yourself or soften a finding before passing it on.
- Never count agreement between the two agents as proof of quality on its own: the checks have to pass too.
- Never commit, push or open a PR.

## 5. Report

**Result:** approved in N rounds | stopped after 3 rounds | stopped on a disagreement

| Round | Verdict | Blockers | Should fix | Simplify | Disputes |
| --- | --- | --- | --- | --- | --- |

Then: files changed; anything still open, with both sides' arguments for each disagreement; and the
last critic's Nits. Suggest `/simplify` only if Simplify items were left open.
