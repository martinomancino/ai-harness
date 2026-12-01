# Workflows

The harness is already there in every repo once it's installed. What changes from task to task is how
much process you put around Claude. Match it to the cost of getting it wrong: most changes need
nothing but a normal session, because the gate holds the bar either way.

## Starting a new project

1. **Settle what you're building first.** `/grill-me` on the product until the open questions are
   answered. Put the answers in a short `CLAUDE.md`: what it is, what must never break, how to run it,
   which folders hold entry points, domain logic, data access and external clients.
2. **Give it the tools the gate uses** (see [making a project's gate stronger](customizing.md#making-a-projects-gate-stronger)):
   a strict tsconfig, a linter, a test runner. Add them on day one, when they cost nothing: everything
   Claude writes from then on is typechecked, linted and tested before it can finish.
3. **First feature: a thin vertical slice.** One route, one service function, one table, one test,
   end to end. It proves the layering and the tooling before code piles up.

## Working in an existing project

Nothing to set up: open it and work. Things worth knowing:

- **Existing problems don't block Claude.** The gate holds the line: Claude must not add lint or
  type errors, but it's never asked to fix ones that were already there, even in a file it edits.
  Lines it rewrites are its own, so legacy code improves exactly where work happens, without a
  cleanup project first and without unrelated changes in the diff.
- **Cleanups are their own task.** If you want a legacy file cleaned up, ask for that explicitly, as a
  separate change.
- **Add a CLAUDE.md** if the repo has none: ask Claude to draft one from the code, then correct it.
  It can infer the layout; only you know what must never break.
- **Get a map once.** `/improve-codebase-architecture` lists the rough areas. Don't act on all of it;
  treat it as where to go carefully.

## Adding a feature

| Size | Do |
| --- | --- |
| Small and clear ("add a `createdAt` sort to the stories list") | Ask in a normal session. The gate and the standards (which require the test) do the rest. |
| Medium: a real feature with rules in it | `/grill-me` until you have numbered acceptance criteria, then `/build-review "<task>. AC1: … AC2: …"` |
| Large or uncertain | `/grill-me`, then `/plan` to split it into slices that each ship on their own; one `/build-review` per slice |

Reviewing what `/build-review` produced, in this order:

1. **The criteria-to-tests table.** Are these the right tests? The cheapest place to catch a
   misunderstanding: the tests were agreed before the code existed.
2. **Open disagreements**, with both agents' arguments.
3. **The diff.**

Use `--panel` for slices where a mistake is expensive (auth, payments, migrations): it costs three
to four times as much per round. Before pushing anything that didn't come through `/build-review`,
run `/deep-review`.

## Fixing a bug

1. **Reproduce before theorising.** Say "debug this": the diagnosing-bugs skill forbids theories until
   a command reproduces the bug. Most of the time agents waste on bugs goes into fixing the wrong thing.
2. **Make the reproduction a test.**
   - Trivial fix: in a normal session, a failing test first, then the fix. The standards require it.
   - Anything else: `/build-review "Fix <bug>. AC1: <the reproduction> returns <expected>"`. The
     tests-first phase writes the reproduction as a `test.fails`, the critic confirms it captures the
     bug before the code changes, and mutation testing shows whether the fix's lines are really tested.
3. **If it's a kind of bug, say so:** "this should never happen again, we always forget X". The
   capture hook keeps it; once it has come up twice, `/harness-tune` turns it into a check.

## Habits

- **Correct Claude in words** rather than silently fixing its code. Corrections are what the harness
  learns from.
- **`/harness-tune`** when Claude says lessons are waiting, and monthly with
  `/improve-codebase-architecture`.
- **`/handoff`** when a session gets long, then start fresh: quality drops well before the context fills.
- **Don't edit lint, type or test configs to get green.** The edit asks first for that reason. If a
  rule is wrong, change it deliberately, through `/harness-tune`.
