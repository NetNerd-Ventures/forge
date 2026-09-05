# {{PROJECT}}

<!-- Replace this paragraph with what {{PROJECT}} actually is and who uses it. -->

## Branches

- **`main`** — production. Deploys to the production Vercel environment and the
  `{{PROJECT}}-prod` Supabase project.
- **`staging`** — integration. This is the branch you open PRs against.
- **`feature/*`** — working branches, cut from `staging`.

Never commit directly to `main` or `staging`. Cut a branch and open a PR.

## Environments

| Tier | Branch | App | Database |
|---|---|---|---|
| local | `feature/*` | `pnpm dev` | `supabase start` (Docker) |
| staging | `staging` | Vercel Preview | Supabase `{{PROJECT}}-staging` |
| production | `main` | Vercel Production | Supabase `{{PROJECT}}-prod` |

Both Supabase project refs are in `.forge/config.json`.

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

Migrations flow one way: local → `staging` → `main`. Write and test locally with
`supabase db reset`; CI applies them to staging and production.

## Never

- Never commit directly to `main` or `staging`.
- Never run a migration against the production Supabase ref by hand. CI does it,
  behind the GitHub `production` environment approval.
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
