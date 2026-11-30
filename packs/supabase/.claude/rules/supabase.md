---
paths:
  - "supabase/**"
  - "**/db/**"
  - "**/*.sql"
---

# Supabase
<!-- Supabase pack. Loads only when Claude reads or edits a matching file. The `supabase` and
     `supabase-postgres-best-practices` skills carry the detail; these are the hard limits. -->
- Run SQL only against the local database (`supabase start`). Never `--linked`, never a remote project, without asking.
- Every table in an exposed schema has RLS enabled and policies that match its real access model, in the same migration that creates it.
- The service-role/secret key is used only server-side, in the data-access module. Never in client code, env vars sent to the browser, or logs.
- Follow the project's schema workflow (declarative `supabase/schemas/` or migrations). Never edit a migration that has been applied.
- Start every migration with `SET lock_timeout` and `SET statement_timeout`; create indexes `CONCURRENTLY`; never rename or drop a column clients still use (expand, migrate, contract). The harness's db-check (Squawk + Supabase advisors) runs on every migration you edit.
- Test policies as `anon` and `authenticated`, including a second user who must not see the first user's rows.
