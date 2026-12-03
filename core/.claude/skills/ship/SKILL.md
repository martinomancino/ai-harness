---
name: ship
description: Go/no-go check before a change goes to production. Runs the project's own checks, fans out fresh read-only reviewers with specialist lenses (security, tests, and for web UI performance and accessibility) in parallel, checks launch readiness, and returns GO or NO-GO with a rollback plan.
disable-model-invocation: true
argument-hint: "[what's shipping, e.g. 'the billing migration']"
allowed-tools: Bash(node @HARNESS@/scripts/slop-check.mjs *) Bash(bash @HARNESS@/scripts/lessons.sh *)
---

Decide whether the current change is ready for production: $ARGUMENTS

The change is everything on this branch and in the working tree compared with the merge-base of
`origin/main` (or `main`). You are the orchestrator: you don't review the code yourself, you run
the checks and the reviewers, verify launch readiness, and make the call. Never edit code, commit,
push or deploy.

## 1. The project's own checks

Run what the project's CI runs: read `.github/workflows/` (or the equivalent) and the package
scripts, then run the full test suite, typecheck, lint and build, and
`node @HARNESS@/scripts/slop-check.mjs --report`. Any failure is a Blocker.

## 2. Specialist reviewers, in parallel

Spawn these as fresh `deep-reviewer` subagents **in one message**, so they run in parallel and
can't see each other's findings. The lenses are reviewer personas from addyosmani/agent-skills,
installed in `@HARNESS@/personas/`; they run inside `deep-reviewer`, so every reviewer stays
read-only.

- **General**: a normal deep review of the change.
- **Security**: lens `security-auditor.md`.
- **Tests**: lens `test-engineer.md`.
- **Performance**, only if the change touches web UI (markup, styles, client components) and
  `web-performance-auditor.md` is installed.
- **Accessibility**, same condition, lens `accessibility-auditor.md`.

Tell each lens reviewer: "Read `@HARNESS@/personas/<lens>` and review the change only through that
lens: its checklist is your scope, and the other sections of your usual review are skipped. The
checklists it mentions are in `@HARNESS@/../skills/*/references/shared/`. Report in your usual
format: severities map Critical and High to Blockers, Medium to Should fix, Low to Nits."

Run only the General reviewer when the change touches 2 files or fewer, is under 50 changed lines,
and touches no auth, permissions, payments, data access, migrations, config or environment.

## 3. Launch readiness

Follow the `shipping-and-launch` skill and verify these yourself, by reading the change:
migrations (reversible, and safe to run against live traffic), new environment variables and
config, a feature flag or other way to turn the change off, monitoring and alerts for the new
paths (the `observability-and-instrumentation` skill), and docs or a changelog entry where users
will notice. Each gap is a finding with the same severities.

## 4. Decide

Merge the reports and drop duplicates, keeping the stronger severity. Verify any finding marked
"(unverified)" before it can block.

- **NO-GO** if a check failed, or there is any Blocker, unless the user explicitly accepts that
  specific risk. An accepted risk moves to "Acknowledged risks" with its mitigation.
- **GO** needs a rollback plan. If you can't write a concrete one, it's NO-GO.

## Output

```
## Ship decision: GO | NO-GO
One sentence why.

### Checks
test · typecheck · lint · build · slop-check: pass | fail (what failed)

### Blockers
- [lens] file:line: problem. Fix.

### Should fix before ship

### Acknowledged risks

### Rollback plan
- Trigger: the signals that mean roll back
- Procedure: exact steps, including data (migrations, backfills)
- Time to recover: target

### Reviewers run
General, Security, Tests (and why any lens was skipped)
```
