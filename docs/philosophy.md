# Philosophy

Seven principles decide what goes into this harness and what stays out.

## 1. Enforce, don't instruct

An instruction in CLAUDE.md is followed most of the time. A lint rule is followed every time, and when
it isn't, something fails. So every rule climbs a ladder, and stops at the first rung that can hold it:

**type → lint rule → architecture rule → test → diff heuristic → hook → one line of prose**

"Never use `any`" doesn't need a sentence in a prompt; it's the `typescript/no-explicit-any` lint rule.
"Business logic doesn't import the HTTP layer" is an architecture rule. Prose is for what no tool
can judge: whether an abstraction earns its place, whether a test would catch a real bug. When a
prose rule becomes checkable, the prose is deleted.

This also keeps the instruction files short. Long instruction files get followed less well, and every
line costs context in every session.

## 2. Simplicity is a constraint, not a taste

Agents accelerate entropy. They don't get tired of typing, so the cost that keeps humans from writing
a factory for one class doesn't apply to them. The standards make simplicity concrete enough to check:

- no abstraction before the third real use; two similar blocks are fine
- a function, module or class that only forwards calls shouldn't exist
- no interface, factory, manager or strategy with a single implementation
- a reader reaches the code doing the work within two jumps from the entry point
- no defensive null checks on values the types say exist: fix the type
- prefer the diff that removes more than it adds

Where a project's linter can enforce size, keep the limits tight: cyclomatic complexity 10, nesting
depth 3, four parameters, 60 lines per function ([how](customizing.md#making-a-projects-gate-stronger)).
When one trips, the answer is to split the logic, not raise the number. Where it can't, slop-check's
warnings and the reviewer carry the rules.

## 3. The agent doesn't grade its own work

An agent that writes code and then reviews it in the same context tends to approve what it just
reasoned its way into. Two things counter that:

- **The Stop gate.** Claude can't end a turn while slop-check, the project's typecheck, its linter or
  the related tests fail on the files it edited. "Done" means verified, not claimed.
- **A fresh reviewer.** `/deep-review` runs a separate, read-only subagent that never saw the
  reasoning behind the change. It's told the author probably over-built and under-tested, and has to
  confirm or refute that with evidence. `/build-review` goes further: the tests are agreed before the
  code exists, and a new critic reviews every round, optionally joined by Codex from another model family.
  `/build-plan` runs every task of a plan through that loop, and `/ship` puts a release through
  several such reviewers at once, each with a specialist lens. None of them can edit the code they review.

## 4. The agent can't lower the bar

When a check fails, the cheapest fix is sometimes to weaken the check: skip the test, add an
`eslint-disable` or `oxlint-disable`, loosen `tsconfig`. So in every project, edits to lint, type and
test configs need your approval, and slop-check fails the gate on new `.skip`/`.only`, suppressions
without a written reason, and double casts.

## 5. Remember why

A rule without its reason can't be re-evaluated. After a model upgrade, is "no barrel files" still
needed? Nobody knows, unless the rule recorded the problem it targeted and whether it worked.

Every harness change gets an entry in `harness-log.md`: the observed problem, the change, the expected
effect, the observed effect, and the model and date it applied to. Failed attempts stay in the log.
`/harness-tune` reads it in full before proposing changes, so it doesn't retry what already failed,
and it measures each new check on your history before proposing it, so the expected effect starts as
a number rather than a hope.

This follows Yu et al., [arXiv:2611.18856](https://arxiv.org/abs/2611.18856). They found that when a
harness is carried over to a new model or benchmark, a memory of root cause → edit → predicted and
observed outcome beat carrying the harness alone. Their strongest evidence is a paired coding study
(9 of 10 runs improved); most other settings are single runs, so treat the effect as modest.

## 6. Borrow, don't fork

Good skills exist. Taking them whole is the mistake: several popular collections ship an entire
workflow (brainstorm → plan → subagents → mandatory TDD), and two workflows in one session fight over
which one runs. So this harness takes individual skills that fill a specific gap, pins each to an
exact upstream commit, reads them before adopting them, and fetches them from their authors rather
than copying them in. Updating means reading the diff of instructions your agent will follow.

## 7. One setup, everywhere, nothing in the project

The harness is installed once, into `~/.claude`, and works in every repo you open: no files to add,
no configs to keep in sync, nothing in `git status`. It checks Claude's work with the tools each
project already has (its tsc, its linter and config, its test runner) rather than imposing its own, so
it never argues with a project's choices and never needs setting up. Nothing in the core knows a
language: each stack is a small [adapter](adapters.md), so supporting another one is a file, not a
fork. What varies lives in thin layers: the project's own `CLAUDE.md` if it has one, the adapters, and
stack packs whose rules load only when matching files are touched.

The trade-off is deliberate. The harness raises the bar for Claude's work; it doesn't replace a
project's CI, branch protection or git hooks, which are what hold everyone else to a bar.
