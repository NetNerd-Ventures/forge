# {{PROJECT}}

<!-- Replace this paragraph with what {{PROJECT}} actually is and who uses it. -->

## Branches
Feature branches (`<you>/<topic>`) branch from `origin/{{INTEGRATION}}`. Pushing opens the PR; the pipeline merges it through the merge queue when the gates are green. Nobody pushes to `{{INTEGRATION}}` or `{{PRODUCTION}}`. The full loop: `docs/runbooks/developer-workflow.md`.

## Environments
| Tier | Branch | DB | Migrations |
|---|---|---|---|
| local | feature | `supabase start` | `supabase db reset` |
| integration | `{{INTEGRATION}}` | Supabase `{{PROJECT}}-staging` (two-tier only) | `migrate.yml` on merge |
| production | `{{PRODUCTION}}` | Supabase `{{PROJECT}}-prod` | `migrate.yml` on merge, after the promote PR is approved |

## Commands

| Command | What it does |
|---|---|
| `pnpm dev` | Next.js dev server |
| `pnpm typecheck` | `tsc --noEmit` |
| `pnpm lint` | ESLint and Prettier check |
| `pnpm test` | Vitest unit and integration tests |
| `pnpm test:db` | pgTAP — RLS policy assertions |
| `pnpm test:e2e` | Playwright end-to-end tests |

`pnpm verify` chains all six. It is the pre-PR gate, the CI gate, and what every
**Gate** line in `docs/plans/` should point at. A passing run stamps
`.forge/last-verify`, which is how the status line knows your gates are fresh.

## Where things are written down

| Looking for | Look in |
|---|---|
| What this project is, and where everything lives | `brain/CONTEXT.md` |
| What is open right now | `brain/STATE.md` |
| Why we chose X on date Y | `brain/Decisions/` |
| How a subsystem works today | `brain/Technical/` |
| A validated design | `docs/specs/` |
| A plan to execute | `docs/plans/` |
| An ops procedure a human runs | `docs/runbooks/` |

Dated notes (`YYYY-MM-DD-slug.md`) freeze an event and are never edited — supersede
them with a new note. Topic notes (`Topic.md`) describe how something works now and
are always edited in place.

## Database

Every table gets RLS enabled in the same migration that creates it, and every policy
gets a matching pgTAP assertion. See `.claude/rules/supabase.md`.

Migrations flow one way: local → `{{INTEGRATION}}` → `{{PRODUCTION}}` (in single-tier
these are the same branch). Write and test locally with `supabase db reset`;
`migrate.yml` applies them on merge, recording each file in `_migration_log`. Never
apply a migration to a remote database from this machine.

## Never

- Never commit directly to `{{INTEGRATION}}` or `{{PRODUCTION}}`.
- Never run a migration against the production Supabase ref by hand. CI does it,
  through `migrate.yml` after the promote PR is approved.
- Never open or merge PRs by hand (`gh pr create` / `gh pr merge`): the pipeline
  opens them and humans merge in the GitHub UI.
- Never apply migrations to a remote database from this machine; CI's migrate job
  is the only writer of the ledger.
- Never read or write `.env*` files. `.env.example` documents the shape.
- Never force-push.
- Never use the service-role key anywhere a browser can reach.

`.claude/settings.json` denies the obvious forms of the last three. Those patterns are
**prefix globs, not a shell parser** — `git push origin main --force` is a different
string from `git push --force`, and a determined command can always be spelled another
way. Treat the deny list as a guard rail against slips, not as a security boundary. The
enforcement that actually inspects the command is the `guard.sh` PreToolUse hook the
forge plugin installs; the settings denies are what still works if the plugin is
uninstalled.
