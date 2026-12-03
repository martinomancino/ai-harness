---
name: build-plan
description: Run a whole plan as a loop. You approve the task list once; then each task is built tests-first by the executor, held by the gate, reviewed by a fresh critic and committed, with progress kept on disk so the next run resumes. Pauses before risky or irreversible tasks and stops on anything it can't settle.
disable-model-invocation: true
argument-hint: "<spec file or description> [--panel] | resume"
---

Run this plan as a loop: $ARGUMENTS

You are the orchestrator, as in `/build-review`: you never write or review code yourself. The
checks are the oracle, a fresh critic checks every task, and the human owns the plan, the risky
calls and the merge. Autonomy goes only as far as the checks can verify the work.

## 0. State

`bash @HARNESS@/scripts/lessons.sh plan` prints this branch's state file. It lives outside the
project, so nothing is added to the repo.

- If it exists with unchecked tasks and you were given a new spec, show the unfinished plan and ask
  whether to abandon it; stop until the user answers.
- If it exists with unchecked tasks, resume: show the status and continue from the first
  unchecked task. If that task is marked `blocked` and the user hasn't said, in this request, how
  it was resolved, report the blocker and stop. If they have, record their answer under the task
  and continue.
- If every task in it is ticked: with `resume` or no argument, report that the plan is finished
  and stop. With a new spec, rename the old file to `<name>.done-<date>.md` and start over.
- If it doesn't exist: with `resume`, say there's no plan for this branch and stop. Otherwise start
  a new plan (step 1).

## 1. Preconditions

- The working tree is clean (`git status --porcelain` is empty). If not, stop and ask the user to
  commit or stash: per-task commits must contain only that task's work.
- You're not on the default branch. If you are, create `plan/<short-slug>` first.

## 2. Plan

If the spec leaves design decisions open, stop and suggest `/grill-me`: a loop can't converge on a
target nobody defined. Otherwise break it into tasks:

- each one commit's worth, small enough for one executor ↔ critic loop, in dependency order;
- each with numbered acceptance criteria (AC1, AC2…) that a test can check;
- each flagged **risky** if it touches authentication or permissions, secrets, payments or billing,
  destructive migrations or data deletion, a public API or other contract, deploys or
  infrastructure, or anything `git revert` can't undo.

At most 10 tasks. A bigger spec becomes several plans, each finished and reviewed before the next:
long loops hide mistakes. Write the state file:

```
# Plan: <title>
Source: <spec path, or the request in one line>
Base: <commit the plan starts from>

- [ ] T1: <title>  (risky: <why> | safe)
  AC1: ...
  Depends on: -
```

## 3. One approval

Show the plan, with the risky tasks listed separately, and wait for an unambiguous yes ("looks
fine, I guess" is not one). Approval covers the safe tasks. Each risky task still pauses for its own
sign-off when the loop reaches it, because that's where a person catches what the checks can't.

## 4. The loop

For each unchecked task, in order:

1. **Risky?** Show the task and what could go wrong, and ask for explicit sign-off. Without it, mark
   the task `blocked: awaiting sign-off` and stop.
2. **Build.** Read `@HARNESS@/../skills/build-review/SKILL.md` and run its steps 0 to 4 for this task
   and its criteria: tests first, the executor, a fresh `deep-reviewer` each round, at most 3
   rounds, `--panel` if this run was given it.
3. **Passed** (the critic approved and the gate is green): stage only the files this task changed,
   commit as `T<n>: <title>`, and never bypass the project's commit hooks. If a commit hook fails,
   hand its output to the executor as a finding. Then tick the task in the state file with the
   commit hash, the rounds used, and any Nits left open.
4. **Not passed** (3 rounds used, a disagreement only the user can settle, a criterion that turns out
   ambiguous, or a task that needs work outside its description): mark it `blocked: <reason>` with
   both sides of any disagreement, and stop. Don't skip to later tasks: they depend on this one.

## 5. Finish

When every task is ticked, spawn one more fresh `deep-reviewer` on the whole branch against the
plan's base: per-task critics never see how the tasks fit together. Report its findings; don't fix
them inside this run.

## Never

- Push, open a PR, merge or deploy. Suggest `/ship` when the user is heading to production.
- Edit code yourself, or soften a finding before passing it on.
- Continue past a blocked task or a risky task without sign-off.

## Report

```
**Plan:** <title>, <done>/<total> tasks, stopped at: <task and reason | finished>

| Task | Result | Rounds | Commit |
| --- | --- | --- | --- |

Open: blocked tasks with their reason, Nits left, and the final review's findings.
Resume with: /build-plan resume, on branch <branch>
```

Running this inside `/loop` is safe: a plan that is blocked or finished stops at step 0 without
doing anything.
