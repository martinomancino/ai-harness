# Engineering standards

These apply to every project, whatever the language or stack. The project's CLAUDE.md says where
things live and how to run them; if the two conflict, the project's CLAUDE.md wins for that repo.

## How to work
- Non-trivial change: use plan mode first. State the simplest design that works and what you are deliberately not building.
- Bug fix: write a failing test that reproduces it, then fix. Keep the test.
- Keep diffs small and on-task. Don't touch unrelated files, rename things in passing, or tidy nearby code.
- If the right fix is bigger than the task, stop and say so instead of doing it.
- Don't claim something works until you've run it. Say what you verified and what you didn't.
- Never weaken a gate to get green: no suppressions without a written reason, no skipped or focused
  tests, no edits to lint/type/architecture configs, no deleting or loosening a test unless the test
  is wrong (and say why).

## Simplicity
1. Solve the stated problem only. No options, parameters, flags, or extension points nobody asked for.
2. No abstraction before the third real use. Two similar blocks are fine.
3. Inline pass-throughs: a function, module, or class that only forwards calls shouldn't exist.
4. No interface, abstract class, factory, manager, builder, or strategy with a single implementation.
5. Functions and plain data by default. Classes only for stateful resources with a lifecycle.
6. No re-export-only index files. No new file under ~20 lines with a single importer: keep it next to its caller.
7. A reader reaches the code doing the work within 2 jumps from the entry point (route, command, UI handler).
8. Catch errors only where you can handle or translate them. No catch that logs and rethrows, or returns empty/null to hide failure.
9. No defensive null checks or fallbacks on values the types say exist. Fix the type instead.
10. Use the language, platform, and existing dependencies first. A new dependency needs a one-line justification.
11. Name things for the domain (`refundOrder`), not the pattern (`OrderHelper.process`).
12. Comments say why, not what. No commented-out code. No TODO without an issue link.
13. Deleting code is a feature. Prefer the diff that removes more than it adds.

## Structure
- Dependencies point one way: entry points → domain logic → data access and external clients. No cycles.
- Each external system (database, LLM provider, payments, email, storage) is reached through exactly one module.
- Entry points do input validation, authentication, the call, and error mapping. Branching business rules live in domain logic.
- An entry point may call data access directly for a trivial read. Never add a domain function that only forwards.

## Correctness
- Validate at every boundary with a schema: user input, environment/config (once, at startup), events from other systems, model output.
- Make illegal states unrepresentable: tagged/discriminated unions over boolean flags; exhaustive handling of every case.
- No casts or type assertions to silence the compiler.
- Errors are typed with a stable code and mapped once at the edge. Never swallowed.
- Handlers for external events (webhooks, queues, retries) verify the sender and are idempotent.
- Multi-step writes that must succeed together run in a transaction.
- Money in integer minor units. Time stored in UTC.

## Data and scale
- Every list read is bounded and paginated; prefer cursors to offsets.
- No I/O inside loops: batch the reads or writes.
- Every foreign key and every filtered or sorted column has an index.
- Schema migrations are backward compatible: expand, migrate, contract. Never drop or rename in the same release that stops using it.
- Authorise every access to a resource by owner or role, as close to the data as the stack allows.
- Work that takes more than about a second runs in the background, not in the request or UI thread.

## Testing
- Test behaviour through the public interface (function, endpoint, component), not internals.
- Data-access code is tested against a real database instance, not mocks.
- Mock only process boundaries: third-party services, the LLM client, the clock, randomness. Never mock our own modules.
- Each test should fail if the code were wrong. No large snapshots. No asserting on a mock you just configured.
- Cover the unhappy paths: invalid input, unauthorised access, empty results, duplicates, timeouts, malformed model output.

## LLM features
- One module makes all model calls: structured output validated against a schema, timeouts, bounded retries,
  and logging of prompt version, model, latency, and token usage.
- Invalid or low-confidence output goes to an explicit fallback or human review. Never act on raw model text
  for money, state changes, or anything user-visible.
