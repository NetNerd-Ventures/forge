# forge

A Claude Code plugin that makes every AI-assisted project start the same way, carry the
same knowledge structure, and follow the same path from idea to production.

It scaffolds a Next.js app on Vercel backed by one or two Supabase environments and a GitHub
repo with `staging` and `main`; keeps durable context in the repo where it travels with
clones and PRs; enforces its rules with hooks
rather than requests; and shows you where you are in the process with a status line.

> **Naming:** unrelated to Atlassian Forge. If you also use the `forge-skills` plugin,
> the two are easy to confuse — `/forge-init` scaffolds a Next.js project, it does not
> build an Atlassian app.

## Install

### Prerequisites

- [Claude Code](https://claude.com/claude-code), plus `git`, `jq` and the GitHub CLI `gh`,
  logged in (`gh auth login`). Run `gh auth refresh -h github.com -s admin:org` if you
  provision pipelines: the org-secret probe needs it.
- For the projects forge creates or adopts: `pnpm`, the Supabase CLI (`supabase`) and the
  Vercel CLI (`vercel`), each logged in.
- For `/factory`: `node` (it runs the workflow and the Linear client) and, in Linear mode,
  `LINEAR_API_KEY` in your shell profile. In a repo that reports to Foundry, also
  `FOUNDRY_URL` and `FOUNDRY_REPORTING_TOKEN`.
- Recommended companions: the [Superpowers](https://github.com/obra/superpowers) and
  [Ponytail](https://github.com/DietrichGebert/ponytail) plugins.

### Plugin

```
/plugin marketplace add NetNerd-Ventures/forge
/plugin install forge@netnerd-forge
```

Restart Claude Code afterwards. Installed before 1.7.0 (marketplace `andybass-forge`)?
Follow the migration in
[`docs/runbooks/forge-maintenance.md`](docs/runbooks/forge-maintenance.md#migrating-from-the-old-marketplace-name).

### Status line (once per machine)

```bash
gh repo clone NetNerd-Ventures/forge
bash forge/forge/statusline/install.sh
```

That copies the status line to `~/.claude/statusline/` and adds a `statusLine` key to
`~/.claude/settings.json`. **It is the only thing forge writes to global config** —
`statusLine` is a settings key, not a plugin component type, and plugin install paths
are version-stamped, so pointing at the cache would break on every upgrade. See
[the decision record](brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md).
Re-run it after any upgrade that changes `forge/statusline/` or `forge/lib/`: it installs a
copy, not a link.

### `/factory` (once per machine that runs it)

Run `bash docs/runbooks/factory-machine-setup.sh` from the clone, in your own terminal rather
than from an agent: it edits the agent's own settings and guard. Per-repo checks are in
[`docs/runbooks/factory-rollout.md`](docs/runbooks/factory-rollout.md).

### Upgrade

```
/plugin marketplace update netnerd-forge
/plugin update forge
```

Then restart Claude Code. Order matters: `/plugin update` installs from the local marketplace
clone, so updating the plugin first reinstalls the old version. This **two-level cache** is
covered in [`docs/runbooks/forge-maintenance.md`](docs/runbooks/forge-maintenance.md).

### Start a project

- New project: `/forge-init <name>`.
- Existing repo: clone it, then `/forge-adopt <path>`.
- A new GitHub organization needs its own App and org secrets first:
  [`docs/runbooks/org-onboarding.md`](docs/runbooks/org-onboarding.md).

## Commands

| Command | What it does |
|---|---|
| `/forge-init [name]` | Scaffolds a new project and provisions GitHub, Supabase (×2 in two-tier), Vercel and the forge-ci pipeline, confirming before each external action. Greenfield only. |
| `/forge-adopt [path]` | Brings an existing repo onto the conventions and the forge-ci pipeline. Audits first, backfills only what is missing, never overwrites. |
| `/wrap` | Ends a session in the repo: prunes `brain/STATE.md`, prepends a `brain/Project/Session-Log.md` entry, promotes real decisions to dated ADRs. |
| `/promote` | Seven-check preflight, deploy and migration verdicts, then comments on the standing promote PR. Does not apply the production migration and never merges the PR itself. |
| `/catchup` | What you were last doing, what you planned next, and one concrete next action. Works in any git repo, not just forge projects. |
| `/factory <items> [--force] [--take]` | Runs GitHub or Linear issues (or quoted feature text) through intake, design, build, five reviews, a fix loop, PR, approver and merge, one worktree per item. `/factory status` shows a dashboard; `/factory cleanup` removes finished worktrees. |

### Factory issue provider

GitHub issues are the default. To track `/factory` work in Linear, add this to the target repo's
`.forge/config.json` (`provider` defaults to `github`; `team` is the Linear team key and is required in
Linear mode):

```json
{ "factory": { "issues": { "provider": "linear", "team": "ENG" } } }
```

Then `/factory ENG-123`, `/factory 123`, a Linear issue URL or quoted feature text (which creates the
issue first) all work, with the same `factory:*` labels and stage comments, and `Fixes ENG-123` in the
PR body. Give several at once (`/factory ENG-1 ENG-2`) and they run concurrently, one worktree and
branch each; one item blocking does not stop the others. The machine needs the `LINEAR_API_KEY` environment variable (a Linear personal API key; set
it in your shell profile, never in a repo). `forge/scripts/linear.mjs` is the client; if the Bash
sandbox is turned back on, allow `api.linear.app`. An issue is trusted only if its creator is an
active, non-guest member of the configured team (not an app account), it was not created by a bot,
integration or external user, and every description or title edit was made by such a member and not
by a bot; otherwise the item is skipped (`--force` overrides the skip).

`/factory` also skips an issue that is closed or that Foundry is already building (the
`foundry:in-progress` label). In Linear mode it also skips one with an open "blocked by" issue, or
with an open pull request on a branch named for it (`…/eng-123-…`). `--take` overrides these. Taking an issue
Foundry is building makes Foundry cancel its run and close its draft pull request.

### Reporting to Foundry

A repo can report its `/factory` runs to a Foundry server while they happen. Add its address to
the target repo's `.forge/config.json` (no setting: nothing is sent):

```json
{ "factory": { "foundry": { "url": "https://foundry.example.com" } } }
```

Everyone who runs `/factory` there sets two environment variables in their shell profile, never in a repo:
`FOUNDRY_REPORTING_TOKEN`, their own reporting token (Foundry: Settings, Connections), and `FOUNDRY_URL`, exactly
the address in the config. The token is only ever sent to `FOUNDRY_URL`: if a repo's config names another
address, `/factory` stops and says so. If the Bash sandbox is on, allow the Foundry host.
`forge/scripts/foundry.mjs` is the client.

- **Sent:** repository, issue number (or Linear id), machine name, the stage with a fixed one-line summary, model names and
  token counts, changed file paths with line counts, the pull request, and the outcome.
- **Never sent:** prompts, replies, file contents, diffs, tool calls or command output.
- **Refused start:** if Foundry refuses an item (project paused, budget spent), it is skipped and the reason shown. If
  the token or `FOUNDRY_URL` is missing, or Foundry cannot be reached at the start, `/factory` stops before any item.
- **Stop:** a stop asked for in Foundry, or a run already ended there, ends the item at its next stage as
  `factory:blocked`, branch and worktree kept. Foundry is asked once more just before the merge. A Foundry outage during a run changes nothing.
- Linear items are reported too, by their id (`NET-123`). Foundry needs a release that accepts `issue_key`.

## Skills

| Skill | Role |
|---|---|
| `forge-init` | The greenfield scaffold-and-provision procedure. |
| `forge-adopt` | The audit-and-backfill procedure for existing repos. |
| `project-brain` | Creates or repairs the knowledge structure. INIT and AUDIT modes. |
| `wrap` | The repo side of ending a session: `STATE.md`, Session-Log, ADRs. |
| `promote` | The staging→production gate. |
| `catchup` | Answers "what was I doing, what did I plan next" from git, `brain/STATE.md` and `brain/Project/Session-Log.md`. |
| `factory` | Prepares issues and worktrees, then calls the `forge:factory-run` workflow (`forge/workflows/factory-run.js`) with the stage prompts in `forge/skills/factory/stages/`. |

## Agents

| Agent | Role |
|---|---|
| `spec-interviewer` | Interviews you idea→spec; writes the full dialogue to `docs/specs/<date>-<topic>-dialogue.md` as the thought-partnership record. |
| `supabase-guardian` | Audits migrations for RLS coverage, unconstrained policies, destructive statements, missing pgTAP tests, and environment drift. Read-only. |
| `deploy-verifier` | Reports observed deployment facts — build state, health codes, deployed SHA vs branch head, migration counts. Read-only, values not adjectives. |

## Hooks

Plugin hooks fire in *every* repo, so the **write** paths — guard rails, formatting — exit 0 and do nothing unless `.forge/config.json` exists at or above the
working directory. That guard is what keeps forge out of repos it does not manage.

`SessionStart` is the deliberate exception: recall is useful everywhere, so it degrades
instead of refusing. The Foundry heartbeat has its own gate: it does nothing unless a reported
`/factory` run is live on the machine, whatever `.forge/config.json` says.

| Event | What it does |
|---|---|
| `PreToolUse` | Blocks production Supabase refs, force/mirror pushes in any argument order, commits on `main`/`staging`, ways around the pre-commit hook (`--no-verify`/`-n`, `core.hooksPath`, `GIT_DIR`-style overrides, edits under `.git/` or the global git config), and `.env` access via Read/Write/Edit or `cat`/`grep`/`sed`/`awk`/`tail`. On a pipeline repo it also blocks `gh pr merge` (humans merge in the GitHub UI, unless a maintainer approved that exact merge: see "Approving a merge" below; `/factory` merges its own `factory/*` PRs), `supabase db push` (migrations only ever reach a remote database through `migrate.yml`), `migrate.sh production` without `--dry-run`, deleting a forge-ci ruleset via `gh api … -X DELETE …/rulesets/…`, and writes under `/etc/forge/`. Opening a PR is never blocked. |
| `SessionStart` | Injects project, branch, stage, plan progress, open items from `STATE.md`, and the newest Session-Log heading. **This is the one hook not gated on `.forge/config.json`** — recall is useful everywhere, so it degrades: a plain git repo gets branch and last commit, a directory with nothing to say gets nothing. |
| `PostToolUse` | Formats the changed file with Prettier. During a reported `/factory` run, also sends Foundry a heartbeat with token counts when one is due (in the background). |
| `SubagentStop` | During a reported `/factory` run, records the finished agent's token counts for the next report (in the background). |
| `Stop` | Runs `tsc` once per turn — not per edit, which would add seconds to every edit. |

The permission denies in the generated `.claude/settings.json` are prefix globs and are
**not** a security boundary; `guard.sh` is the layer that inspects the command. The
denies are what still works if the plugin is uninstalled.

## Knowledge layers

| Fact | Home | Committed |
|---|---|---|
| How it's wired, what not to touch | `AGENTS.md` (canonical, ≤200 lines). `CLAUDE.md` is `@AGENTS.md` | yes |
| Path-scoped guidance | `.claude/rules/*.md` | yes |
| What the project is | `brain/CONTEXT.md` | yes |
| What is open right now | `brain/STATE.md` (pruned, never appended; update in the same PR as the work) | yes |
| Why we chose X on date Y | `brain/Decisions/YYYY-MM-DD-*.md` (never edited) | yes |
| A validated design | `docs/specs/` | yes |
| A plan to execute | `docs/plans/` | yes |
| The daily pipeline loop, the promote PR, what to do when a check is red | `docs/runbooks/developer-workflow.md` | yes |
| What every agent may not do, including in cloud sessions and routines that never read `~/.claude` | `.claude/settings.json` `permissions.deny` (added to an existing file by `scripts/merge-settings.sh`, never replaced) | yes |
| Which local env files a new worktree gets, so parallel agents can run the gates | `.worktreeinclude` (local and test env only); `.claude/worktrees/` is gitignored | yes |
| What each session did, newest first | `brain/Project/Session-Log.md` (one `## date — tool — branch` entry per `/wrap`) | yes |
| Spec interviews | `docs/specs/<date>-<topic>-dialogue.md` | yes |

## forge-vault

An optional second plugin in the same marketplace for people who keep project notes in
an Obsidian vault. forge works fully without it.

```
/plugin install forge-vault@netnerd-forge
bash <plugin>/scripts/vault-bootstrap.sh <project-root> "<vault>"   # once per project
```

The bootstrap creates `<vault>/Projects/<name>/` (prompt archive, `Thinking/`, `Sessions/`,
the MOC note) and records the path in `.forge/local.json`. The vault symlinks `brain/` and
`docs/` — never the repo root, which would drag `node_modules` into the Obsidian index.

| Part | What it does |
|---|---|
| `/vault-wrap` | Invokes `vault-sync`: writes the session note and refreshes the MOC. Run forge's `/wrap` for the repo side. |
| `vault-sync` skill | Resolves the vault, checks there is something to record, delegates to the librarian. |
| `vault-librarian` agent | Writes the session note, keeps the MOC's "Right now" block, reports broken links. |
| `UserPromptSubmit` hook | Appends every prompt to `Prompts/YYYY-MM.md` in the vault, one line each, with secret-shaped strings redacted. No-ops outside a forge project or without a vault path. |

## Environments

**Two-tier** (default — a project with a staging and a production Supabase project):

| Tier | Branch | App | Database |
|---|---|---|---|
| local | `feature/*` | `pnpm dev` | `supabase start` |
| integration | `staging` | Vercel integration deployment | Supabase `<name>-staging` |
| production | `main` | Vercel production deployment | Supabase `<name>-prod` |

**Single-tier** (one Supabase project, no separate integration environment):

| Tier | Branch | App | Database |
|---|---|---|---|
| local | `feature/*` | `pnpm dev` | `supabase start` |
| production | `main` | Vercel production deployment | Supabase `<name>-prod` |

⚠️ **Cost:** two-tier creates **two** Supabase projects. Supabase caps active projects
per organisation on the **free tier**, so the second forge project in the same
organisation needs a paid plan (~$25/month). `/forge-init` asks this in the interview,
before scaffolding, and a decline scaffolds single-tier from the first render
(`scaffold.sh <dir> <name> --single-tier`): one Supabase project, no `promote.yml`, no
promote runbook. The GitHub owner is asked at the same time (default `NetNerd-Ventures`,
via `FORGE_GITHUB_OWNER`); any GitHub organization works, with the org secrets scoped
in that organization ([`docs/runbooks/org-onboarding.md`](docs/runbooks/org-onboarding.md)).
A private repo owned by a personal account gets no org secrets and is refused.

**Repos that share one database** set `pipeline.ledgerTable` to a schema-qualified name (e.g. `aiplatform._migration_log`) so their `migrate.yml` ledgers never collide in `public`.

**Private repos have no merge queue** (GitHub offers it on public repos or Enterprise Cloud only). `rulesets.sh` detects a private repo and asks forge-ci for `--no-merge-queue`; in single-tier that also drops the review-count requirement, because without a queue bot as "last pusher" a solo developer could never approve their own PR. The gate is then: required checks + a human merge click. Two-tier keeps its one approval on the App-opened promote PR.


## Pipeline

Every forge project ships on [`NetNerd-Ventures/forge-ci`](https://github.com/NetNerd-Ventures/forge-ci)'s
reusable workflows: `.forge/config.json`'s `pipeline.forgeCi` pins a tag, and
`render-callers.sh` writes thin caller workflows under `.github/workflows/` that invoke
it — `gates.yml`, `open-pr.yml`, `cross-model-review.yml`, and, when the project has a
production Supabase project and migrations, `migrate.yml`; when it has a Vercel team,
`deploy-status.yml`; in two-tier mode, `promote.yml`.

Two modes, chosen once (`/forge-init` decides it before scaffolding; `/forge-adopt`
derives it from the repo's real branches and Supabase projects). `pipeline.reviewRequired`
follows the mode unless set explicitly; switching modes and re-running
`render-callers.sh --force` also removes the callers the new mode no longer wants (only
ones that reference `NetNerd-Ventures/forge-ci/` — a consumer's own workflow of the same
name is reported `stale:` and left alone):

- **two-tier** — `staging` is the integration branch, `main` is production. A push opens
  a PR to `staging`; the merge queue merges it once gates and cross-model review are
  green; `promote.yml` keeps a standing PR from `staging` to `main` refreshed, and one
  human approval on that PR is what promotes.
- **single-tier** — `staging` and `main` are the same branch. A push opens a PR straight
  to `main`; review is advisory, not gating; there is no promote PR.

**What is human-only, always:**

- merging any PR — the pipeline opens PRs, a human merges them in the GitHub UI, or approves
  one merge for an agent to run (below)
- approving the standing promote PR (two-tier)
- the one-off `gh workflow run migrate.yml -f bootstrap=true --ref <branch>` dispatch
  that establishes the migrations ledger on a repo `/forge-adopt` brings onto the
  pipeline with existing migrations
- flipping `PIPELINE_ENABLED` to `true` once the rulesets are confirmed live
- installing the `FORGE_CI_APP` on the repo

**Approving a merge (optional).** When an agent runs exactly
`gh pr merge <n> --repo github.com/<owner>/<repo> --match-head-commit <sha>` in a pipeline repo, the guard shows a permission
prompt with the repo, PR and SHA; approving it runs the merge. Modes that show no prompt
(`bypassPermissions`, `dontAsk`) refuse it (ADR `brain/Decisions/2026-12-24-chat-merge-approval.md`).

To approve ahead of time instead, with no prompt from the guard, a maintainer writes the PR's current head SHA, as root, to
`/etc/forge/ship/<owner>__<repo>__<number>`, outside the agent session:

```bash
sha=$(gh pr view 12 -R Acme/app --json headRefOid -q .headRefOid)
sudo mkdir -p /etc/forge/ship
printf '%s\n' "$sha" | sudo tee /etc/forge/ship/Acme__app__12 >/dev/null
```

The guard then allows exactly `gh pr merge 12 --match-head-commit <that sha>` (with
`--squash`, `--merge`, `--rebase` or `--delete-branch`), run alone from that repo. A new push
changes the head, so the approval no longer matches; `sudo rm` the file to revoke it.
`--admin` and `--auto` never pass, and `-R` never passes on a file approval.

The boundary is file ownership: the guard trusts an approval only when the file and its
directory belong to root and the user cannot write them, so an agent running as the user
cannot forge one. Do not give an agent passwordless `sudo`. Without `/etc/forge/ship`,
every merge needs the prompt above or a human in the GitHub UI. ADR:
`brain/Decisions/2026-12-08-ship-approval-merge.md`.

**Consumer prerequisites** (the App, the org secrets, `gh auth refresh -h github.com -s
admin:org` for the org-secret probe) are documented in `forge-ci`'s own README — read it
before the first `/forge-init` or `/forge-adopt` in a new organisation.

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

You need `shellcheck` and `jq`; `node` is optional and, when present, also runs the
`/factory` workflow, Linear client and Foundry client tests (`node --test test/*.test.mjs`). The suite
is otherwise dependency-free bash — no bats, no npm install. `package.json` is only a shim
so forge-ci's `gates` can run `make lint json` and `make test`. Test files under `test/`
are **sourced**, so each must open with `# shellcheck shell=bash`. Run one file with
`bash -c '. test/lib.sh; . test/test_guard.sh'`.

Scripts target **bash 3.2** (what macOS ships at `/bin/bash`): no associative arrays,
no `${var,,}`, no `mapfile`.

Working on the plugin itself (layout, standing rules, release steps): [`AGENTS.md`](AGENTS.md).

## Documentation

| Topic | Where |
|---|---|
| Plugin design (decisions, layer map, hooks, stage ladder) | [`docs/specs/2026-09-05-forge-design.md`](docs/specs/2026-09-05-forge-design.md) |
| The forge-ci pipeline design | [`docs/specs/2026-09-18-forge-ci-pipeline-design.md`](docs/specs/2026-09-18-forge-ci-pipeline-design.md) |
| `/factory` design | [`docs/specs/2026-11-19-factory-design.md`](docs/specs/2026-11-19-factory-design.md) |
| `/factory` Linear provider design | [`docs/specs/2026-12-03-factory-linear-provider-design.md`](docs/specs/2026-12-03-factory-linear-provider-design.md) |
| `/factory` reporting to Foundry design | [`docs/specs/2026-12-21-factory-foundry-reporting-design.md`](docs/specs/2026-12-21-factory-foundry-reporting-design.md) |
| Vault plugin split design | [`docs/specs/2026-12-09-vault-plugin-split-design.md`](docs/specs/2026-12-09-vault-plugin-split-design.md) |
| Release, install/upgrade, hook debugging, rollback | [`docs/runbooks/forge-maintenance.md`](docs/runbooks/forge-maintenance.md) |
| Onboarding another GitHub organization | [`docs/runbooks/org-onboarding.md`](docs/runbooks/org-onboarding.md) |
| Rolling `/factory` out to machines and repos | [`docs/runbooks/factory-rollout.md`](docs/runbooks/factory-rollout.md) |
| Decision records | [`brain/Decisions/`](brain/Decisions/) |
| What is open right now | [`brain/STATE.md`](brain/STATE.md) |
| Plans (finished ones in `completed/`) | [`docs/plans/`](docs/plans/) |
| forge-ci inputs, secrets and consumer prerequisites | [`NetNerd-Ventures/forge-ci`](https://github.com/NetNerd-Ventures/forge-ci) README |

## License

MIT. See [LICENSE](LICENSE).
