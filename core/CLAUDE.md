# <Project name>

<!-- Engineering standards load automatically from .claude/rules/standards.md. This file is only what's
     specific to this repo. Keep it short; delete any section that has nothing in it. -->

<!-- 2–3 lines: what the product does, who uses it, what must never break. -->

## Commands
- `pnpm typecheck` · `pnpm lint` · `pnpm test` · `pnpm test:related <files>`
- `pnpm arch` · `pnpm deadcode` · `pnpm slop` · `pnpm verify` (everything CI runs)
<!-- Add: how to start the app, the local database, seed data. Mark anything destructive. -->

## Layout
<!-- Map the standards' layers to real folders, e.g.:
- Entry points: `src/routes/`
- Domain logic: `src/services/<domain>.ts`
- Data access: `src/db/` (the only code that talks to the database)
- External clients: `src/lib/llm.ts`, `src/lib/payments.ts`
Enforced by `.dependency-cruiser.cjs`; keep the two in sync. -->

## Stack notes
<!-- Only what differs from the defaults or what the agent keeps getting wrong for this stack,
e.g. "Authorisation is enforced with Postgres RLS: every new table needs policies in its migration." -->

## Gotchas
<!-- Repo-specific traps, one line each. Add a line only when it can't be a lint rule, type, or test,
and log why in .claude/harness-log.md. -->
