---
name: harness-tune
description: Propose evidence-backed changes to this repo's AI harness (CLAUDE.md, hooks, lint/arch thresholds, slop-check) using the harness log. Run after a recurring agent mistake, monthly, or after switching model.
disable-model-invocation: true
argument-hint: "[what went wrong, or 'model changed to <name>']"
---

You maintain this repo's AI coding harness. Trigger: $ARGUMENTS

Read `.claude/harness-log.md` in full first. It records why each rule exists, what it was expected
to do, and what happened. Then read the rules (`.claude/rules/`, and `~/.claude/rules/standards.md` if the harness is installed per machine), CLAUDE.md, `vendor.tsv` (if present), `.claude/settings.json`, `.claude/hooks/`,
`eslint.config.mjs`, `.dependency-cruiser.cjs`, and `scripts/slop-check.mjs`.

1. **Diagnose.** State the root cause of the trigger as observed behaviour. Check whether it matches an
   existing log entry; if so, reuse its ID and read every earlier attempt before proposing anything.
   Do not re-propose an attempt that already failed unless you say what's different now.
2. **Prefer enforcement over prose.** Choose the most deterministic fix that works, in this order:
   type → lint rule → arch rule → test → slop-check heuristic → hook → one line of prose.
   Prose goes in CLAUDE.md if it is specific to this repo, in `.claude/rules/standards.md` only if it
   would hold in every project. If a line of prose can now be replaced by a check, propose removing it.
3. **Fill in outcomes.** For active entries with an empty "Observed", look for evidence (recent
   `git log`, review findings the user gives you) and propose what to record. Say when evidence is missing.
4. **On a model change,** go through every active entry: does the problem still occur with the new
   model? Propose keep / revise / remove for each, with the reason. Removing a rule keeps its log entry.
5. **Predict.** For each proposed change, write the Expected line: an observable effect and how to check it.

Output the proposed edits as a diff plus the new or updated log entries. Do not apply anything until
the user approves. Keep CLAUDE.md under ~60 lines and standards.md under ~100; if either is over, propose what to merge or cut.
A change to standards.md affects every project: say so, and flag it for copying to the canonical harness.
