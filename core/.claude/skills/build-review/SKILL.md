---
name: build-review
description: Build a well-specified change with an executor subagent, tests first, and loop it against a fresh, skeptical critic until the critic approves, the checks pass, or 3 rounds are used. --panel adds parallel critics (and Codex when it's installed); --no-tests-first skips the test phase for pure refactors.
disable-model-invocation: true
argument-hint: "<task, with acceptance criteria> [--panel] [--no-tests-first]"
---

Run an executor ↔ critic loop for this task: $ARGUMENTS

You are the orchestrator. You don't write the code and you don't review it: you pass work between
the agents, keep them honest, and report to the user. Run every subagent in the foreground
(wait for it to finish) so rounds stay in order.

## 0. Check the task is ready

If the task has no clear acceptance criteria, or has open design decisions, stop and suggest
`/grill-me` first. A loop can't converge on a target nobody defined. Number the criteria (AC1, AC2…)
so tests and findings can point at them.

## 1. Tests first

Skip this step only with `--no-tests-first`, or when the task changes no behaviour (a pure refactor:
the existing tests are the spec). Otherwise the tests are agreed before any code exists, so the
implementation can't quietly shape them.

1. Spawn the `executor` subagent with the name `executor`, so you can resume it later. Give it the
   task and criteria verbatim and tell it: **phase: tests**. It writes the acceptance tests only,
   each marked as an expected failure (`test.fails`), plus the smallest stubs the tests need to
   compile (`throw new Error("not implemented")`). The gates pass, and a test that wouldn't actually
   fail shows up as a failure.
2. Spawn a fresh `staff-reviewer` and ask it to review **the tests only** against the criteria:
   is every criterion covered; does each test go through the public interface and assert behaviour
   the user would notice; would a plausible wrong implementation pass it; are edge cases and error
   paths there? Same output format, same severities.
3. If it has Blockers or Should fix items, resume the executor (SendMessage to `executor`) with them,
   then review the tests again. At most 2 rounds; then carry open items into step 2 as findings.

## 2. Build

Resume the executor (or spawn it now, named `executor`, if you skipped step 1) with **phase: build**:
implement the change, and turn every `test.fails` from step 1 into a plain `test` without changing
what it asserts. It can't finish until the project's checks pass.

## 3. Critique

Collect the deterministic signals first:
- `node @HARNESS@/scripts/slop-check.mjs --report`, from the repository root;
- `bash @HARNESS@/scripts/mutate.sh`: it plants small bugs in the changed source files and lists the
  ones no test caught. It skips itself when the project has no Stryker; say so in the report. A surviving mutant is a Should fix ("add a test
  that fails when line N changes like this") unless the critic shows it's equivalent, meaning no
  behaviour changes.

Then spawn a **fresh** `staff-reviewer` subagent each round, unnamed. A new critic each round keeps
it independent: a critic that has been arguing with the same executor for rounds tends to drift
toward agreeing. Give it:
- the task and criteria;
- the slop-check and mutation output;
- from round 2: the previous round's findings and the executor's response to each (fixed / disputed
  with evidence), and ask it to rule on each: resolved, not resolved, dispute accepted, dispute rejected.

With `--panel`, spawn three critics in parallel instead of one, each told to focus on one lens:
(a) correctness and security, (b) simplicity and over-engineering, (c) tests, data and scale.
If `command -v codex` succeeds, also run a critic from a different model family, which catches
blind spots a Claude critic shares with a Claude executor:

    codex exec --sandbox read-only --ephemeral "Review the uncommitted changes in this repo against <base ref> for this task: <task and criteria>. Report Blockers, Should fix, Simplify and Nits, each with file:line, the problem and a concrete fix. Do not modify anything."

This sends the diff to OpenAI and asks the user to approve each run. Treat its findings as claims:
pass them to a Claude critic in the same round to confirm or reject each against the code, and drop
the rejected ones. Merge all findings, dropping duplicates. A panel costs about three to four times
as much per round.

## 4. Decide

The round **passes** when the critic's verdict is "ship", there are no open Blockers, Should fix
or Simplify items, and no `test.fails` is left in the change. Nits never block. Then go to 6.

Otherwise, resume the executor (SendMessage to `executor`) with the open findings verbatim and the
instruction to fix or dispute each one. Then critique again (step 3).

Stop after **3 rounds** whatever the state. Also stop early when the same finding is disputed and
upheld twice: that's a real disagreement, and it's the user's call, not the agents'.

## 5. Never

- Never edit code yourself or soften a finding before passing it on.
- Never count agreement between the two agents as proof of quality on its own: the checks have to pass too.
- Never commit, push or open a PR.

## 6. Report

**Result:** approved in N rounds | stopped after 3 rounds | stopped on a disagreement

| Round | Verdict | Blockers | Should fix | Simplify | Disputes | Mutation score |
| --- | --- | --- | --- | --- | --- | --- |

Then: criteria → tests (which test covers each AC); files changed; anything still open, with both
sides' arguments for each disagreement; and the last critic's Nits. Suggest `/simplify` only if
Simplify items were left open.
