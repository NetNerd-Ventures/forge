---
paths: ["**/*.test.ts", "**/*.spec.ts", "tests/**", "e2e/**", "supabase/tests/**"]
---

# Testing rules

- Tests assert **behaviour**, not implementation. A test that breaks when you rename a
  private function is testing the wrong thing.
- **Every bug fix starts with a failing test** that reproduces the bug. Write it, watch
  it fail, then fix.
- A test that cannot fail is worse than no test. If you write an assertion, prove it
  detects the thing it claims to detect.

## Layers

| Layer | Runs | Against |
|---|---|---|
| `pnpm test` | Vitest | Pure logic and server code, local Supabase for integration |
| `pnpm test:db` | pgTAP | RLS policies, via `supabase test db` |
| `pnpm test:e2e` | Playwright | A running app at `PLAYWRIGHT_BASE_URL` |

Playwright specs read their target from `PLAYWRIGHT_BASE_URL` so the same suite runs
against local, a preview deployment, or staging. Never hard-code a URL in a spec.

## Fixtures

Integration tests run against the local Supabase stack (`supabase start`), never against
staging or production. Seed data belongs in `supabase/seed.sql`, which only ever runs on
`supabase db reset`.
