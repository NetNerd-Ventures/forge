---
paths: ["supabase/**", "**/*.sql"]
---

# Supabase rules

## Row Level Security

- **Every table gets `enable row level security` in the same migration that creates it.**
  A table created in one migration and secured in a later one is unsecured in production
  for however long the gap is.
- **Every policy gets a matching pgTAP assertion** in `supabase/tests/`. A policy with no
  test is a policy nobody has checked.
- Policy predicates must constrain by owner or role. `using (true)` is not a policy.
- Anything a browser can reach uses the anon key and RLS. The service-role key bypasses
  RLS entirely and belongs only in server-side code that never ships to the client.

## Migrations

- Migrations are additive. A `drop table`, `drop column`, `truncate`, or a type-narrowing
  `alter column` needs a decision record in `brain/Decisions/` explaining what happens to
  the existing data.
- Verify locally with `supabase db reset` before pushing — that proves the migration
  applies from scratch, not just against your current database.
- Never apply a migration to the production ref by hand. CI applies it, through
  `migrate.yml` after the promote PR is approved.
- Index any column used in a policy predicate. RLS predicates run on every row touched.

## Types

Regenerate types after a schema change rather than hand-editing them:

```bash
supabase gen types typescript --local > src/lib/database.types.ts
```
