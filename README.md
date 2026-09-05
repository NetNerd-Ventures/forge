# forge

A Claude Code plugin that makes every AI-assisted project start the same way, carry the
same knowledge structure, and follow the same path from idea to production.

It scaffolds a Next.js app on Vercel backed by two Supabase environments and a GitHub
repo with `staging` and `main`; keeps durable context in the repo where it travels with
clones and PRs; keeps the thinking in an Obsidian vault; enforces its rules with hooks
rather than requests; and shows you where you are in the process with a status line.

> **Naming:** unrelated to Atlassian Forge. If you also use the `forge-skills` plugin,
> the two are easy to confuse — `/forge-init` scaffolds a Next.js project, it does not
> build an Atlassian app.

## Install

```
/plugin marketplace add andybass/forge
/plugin install forge
```

Then, once, from a clone of this repo:

```bash
bash forge/statusline/install.sh
```

That copies the status line to `~/.claude/statusline/` and adds a `statusLine` key to
`~/.claude/settings.json`. **It is the only thing forge writes to global config** —
`statusLine` is a settings key, not a plugin component type, and plugin install paths
are version-stamped, so pointing at the cache would break on every upgrade. See
[the decision record](brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md).

Upgrading has a **two-level cache** and it will catch you out — see
[`docs/runbooks/forge-maintenance.md`](docs/runbooks/forge-maintenance.md).

## Commands

| Command | What it does |
|---|---|
| `/forge-init [name]` | Scaffolds a new project and provisions GitHub, Supabase ×2 and Vercel, confirming before each external action. Greenfield only. |
| `/forge-adopt [path]` | Brings an existing repo onto the conventions. Audits first, backfills only what is missing, never overwrites. |
| `/wrap` | Ends a session: writes the session note, promotes real decisions to dated ADRs, prunes `STATE.md`, refreshes the MOC. |
| `/promote` | Six-check preflight, deploy and migration verdicts, then opens the staging→main PR. Does not apply the production migration. |
| `/catchup` | What you were last doing, what you planned next, and one concrete next action. Works in any git repo, not just forge projects. |

## Skills

| Skill | Role |
|---|---|
| `forge-init` | The greenfield scaffold-and-provision procedure. |
| `forge-adopt` | The audit-and-backfill procedure for existing repos. |
| `project-brain` | Creates or repairs the knowledge structure. INIT and AUDIT modes. |
| `vault-sync` | Turns a session into durable notes. |
| `promote` | The staging→production gate. |
| `catchup` | Answers "what was I doing, what did I plan next" from git, `brain/STATE.md` and the vault. |

## Agents

| Agent | Role |
|---|---|
| `spec-interviewer` | Interviews you idea→spec; writes the full dialogue to the vault as the thought-partnership record. |
| `supabase-guardian` | Audits migrations for RLS coverage, unconstrained policies, destructive statements, missing pgTAP tests, and environment drift. Read-only. |
| `deploy-verifier` | Reports observed deployment facts — build state, health codes, deployed SHA vs branch head, migration counts. Read-only, values not adjectives. |
| `vault-librarian` | Curates the vault: session notes, ADR promotion, `STATE.md` pruning, MOC upkeep. |

## Hooks

Plugin hooks fire in *every* repo, so the **write** paths — prompt capture, guard rails,
formatting — exit 0 and do nothing unless `.forge/config.json` exists at or above the
working directory. That guard is what keeps forge out of repos it does not manage.

`SessionStart` is the deliberate exception: recall is useful everywhere, so it degrades
instead of refusing.

| Event | What it does |
|---|---|
| `PreToolUse` | Blocks production Supabase refs, force/mirror pushes in any argument order, commits on `main`/`staging`, and `.env` access via Read/Write/Edit or `cat`/`grep`/`sed`/`awk`/`tail`. |
| `UserPromptSubmit` | Appends every prompt to `Prompts/YYYY-MM.md` in the vault, one line each, with secret-shaped strings redacted. |
| `SessionStart` | Injects project, branch, stage, plan progress, open items from `STATE.md`, and the last session's title. **This is the one hook not gated on `.forge/config.json`** — recall is useful everywhere, so it degrades: a plain git repo gets branch and last commit, a directory with nothing to say gets nothing. |
| `PostToolUse` | Formats the changed file with Prettier. |
| `Stop` | Runs `tsc` once per turn — not per edit, which would add seconds to every edit. |

The permission denies in the generated `.claude/settings.json` are prefix globs and are
**not** a security boundary; `guard.sh` is the layer that inspects the command. The
denies are what still works if the plugin is uninstalled.

## Knowledge layers

| Fact | Home | Committed |
|---|---|---|
| How it's wired, what not to touch | `CLAUDE.md` (≤200 lines) | yes |
| Path-scoped guidance | `.claude/rules/*.md` | yes |
| What the project is | `brain/CONTEXT.md` | yes |
| What is open right now | `brain/STATE.md` (pruned, never appended) | yes |
| Why we chose X on date Y | `brain/Decisions/YYYY-MM-DD-*.md` (never edited) | yes |
| A validated design | `docs/specs/` | yes |
| A plan to execute | `docs/plans/` | yes |
| Raw prompt archive | `Projects/<name>/Prompts/` | no |
| Brainstorms and spec interviews | `Projects/<name>/Thinking/` | no |
| Curated session notes | `Projects/<name>/Sessions/` | no |

The vault symlinks `brain/` and `docs/` — never the repo root, which would drag
`node_modules` into the Obsidian index.

## Environments

| Tier | Branch | App | Database |
|---|---|---|---|
| local | `feature/*` | `pnpm dev` | `supabase start` |
| staging | `staging` | Vercel Preview | Supabase `<name>-staging` |
| production | `main` | Vercel Production | Supabase `<name>-prod` |

⚠️ **Cost:** `/forge-init` creates **two** Supabase projects. Supabase caps active
projects per organisation on the **free tier**, so the second forge project in the same
organisation needs a paid plan (~$25/month). `/forge-init` states this before creating
anything and lets you decline.

## Gates

```
pnpm typecheck   pnpm lint   pnpm test   pnpm test:db   pnpm test:e2e
pnpm verify      # all five, then stamps .forge/last-verify
```

`pnpm verify` is the pre-PR gate, the CI gate, and what every **Gate** line in
`docs/plans/` should point at.

## The loop

```
/forge-init → spec-interviewer → writing-plans → /plan-execute
                    ↓                  ↓                ↓
             Thinking/ + specs/   docs/plans/      gates pass
                                                        ↓
  /wrap ← /promote ← deploy-verifier ← PR→staging ← /code-review
```

## Development

```bash
make verify   # shellcheck + JSON validation + the test suite
```

The suite is dependency-free bash — no bats, no npm. Test files under `test/` are
**sourced**, so each must open with `# shellcheck shell=bash`.

Scripts target **bash 3.2** (what macOS ships at `/bin/bash`): no associative arrays,
no `${var,,}`, no `mapfile`.

Design: [`docs/specs/2026-09-05-forge-design.md`](docs/specs/2026-09-05-forge-design.md).
Implementation history: [`docs/plans/completed/`](docs/plans/completed/).
