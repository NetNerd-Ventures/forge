---
name: forge-init
description: Scaffold a new AI development project end to end — Next.js on Vercel, one or two Supabase environments, a GitHub repo on the forge-ci pipeline (two-tier staging/production or single-tier main), the project brain, and an Obsidian vault folder. Use when the user says "start a new project", "forge init", "/forge-init", or names a new app to build.
argument-hint: "[project-name]"
disable-model-invocation: true
---

# forge-init

Scaffolds a new project and provisions its environments. **Greenfield only** — it
refuses a directory that is already a forge project.

Two rules govern everything below:

- You must **never print**, echo, or write a secret value. Names and shapes only.
  The provisioning scripts read passwords and tokens from the terminal and pipe them
  straight to the CLI; you never see them, and must never ask the user to paste one
  into the conversation.
- **Nothing external happens without confirmation.** Each provisioning script prints
  its plan and asks. Do not set `FORGE_ASSUME_YES`.

## 1. Interview

Ask for, and then confirm back as one block before touching anything:

| | |
|---|---|
| project name | lowercase, hyphenated — becomes the repo, the Vercel project, and the Supabase project name(s) |
| one-line purpose | goes into `AGENTS.md` and the vault MOC |
| target directory | default `~/Development/AI/<name>` |
| GitHub owner | default `NetNerd-Ventures` — see below |
| branch model | `two-tier` (default) or `single-tier` — see below |
| Supabase organisation | needed to create projects |
| Supabase region | default `us-east-1` |
| Obsidian vault | default `~/Documents/Obsidian Vault` |

Name the directory after the project. `create-next-app` takes `package.json`'s `name`
from the directory, not from any argument, so a mismatch is permanent and confusing.

**GitHub owner.** The merge queue forge-ci relies on and the org-scoped secrets
(`FORGE_CI_APP_*`, the review API keys) are org-only. A **private** repo owned by a
personal account cannot use the merge queue at all, and `pipeline-github.sh` refuses
it; a public one falls back to per-repo secrets. Any **organization** works: the
secrets are scoped in that organization (it needs its own App and secrets; see
`docs/runbooks/org-onboarding.md` in the forge repo). Default to `NetNerd-Ventures`;
if the user names a personal account, say what they give up before accepting it.

**Branch model — ask this before scaffolding, not when the Supabase script runs.**
Say it in your own words, with the cost:

> This project can run **two-tier** (a `staging` and a `production` Supabase project,
> integration branch separate from production, a standing promote PR gates production)
> or **single-tier** (one Supabase project, `main` is both integration and production,
> review is advisory instead of gating). Two-tier is the default. A second Supabase
> project in the same organisation needs a paid plan on the free tier (~$25/month);
> single-tier creates none. Which do you want?

Declining the second Supabase project is a real answer, not a failure. Both decisions
go into `scaffold.sh`'s arguments below, so the callers, runbook and config on disk
match the choice from the first render — nothing two-tier is left behind to clean up.

## 2. Refuse early

Stop if the target directory exists and is non-empty, or already contains
`.forge/config.json`. Say so plainly and stop — do not offer to merge into it.

## 3. Scaffold locally

```bash
FORGE_GITHUB_OWNER=<owner> bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh" <dir> <name>                # two-tier
FORGE_GITHUB_OWNER=<owner> bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh" <dir> <name> --single-tier  # single-tier
```

`FORGE_GITHUB_OWNER` is the owner from the interview (`NetNerd-Ventures` unless the
user chose otherwise); `--single-tier` sets `branches.integration = branches.production
= main`, `pipeline.mode = single-tier` and `pipeline.reviewRequired = false` before
anything is rendered.

This runs `create-next-app`, `shadcn init` and `supabase init`, overlays the forge
templates, installs the gate tooling, and formats the baseline. Show the summary it
prints — its `.github/workflows/` line lists the callers actually rendered (no
`promote.yml` in single-tier). Nothing has reached the network beyond package installs
at this point.

## 4. Verify before provisioning

```bash
cd <dir> && pnpm install && pnpm typecheck && pnpm lint && pnpm test
```

Paste the tail of the output. If any of these fail, **stop and report it** — do not
provision cloud resources for a project that does not build. `pnpm test:db` and
`pnpm test:e2e` need Docker and browsers respectively; skip them here and say so.

## 5. Confirm the mode is on disk, before provisioning

The mode was decided in the interview and written by `scaffold.sh`. Check it once
before anything reaches GitHub, because `provision-github.sh`'s first act is calling
`pipeline-github.sh` with whatever `.forge/config.json` says:

```bash
jq '{owner: .github.owner, mode: .pipeline.mode, branches}' <dir>/.forge/config.json
ls <dir>/.github/workflows/
```

If the user changes their mind here, edit the three keys (`branches.integration`,
`branches.production`, `pipeline.mode`) and re-run
`render-callers.sh <dir> --force` — under `--force` it also removes the callers the
new mode no longer wants (it prints `removed:` for each), then re-copy the runbook for
the mode from `${CLAUDE_PLUGIN_ROOT}/templates/runbooks/`.

## 6. Provision, one service at a time

Each script is resumable and skips a service already marked provisioned. Run them in
this order — Supabase needs the repo to exist so it can write GitHub secrets:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/provision-github.sh"   <dir>
bash "${CLAUDE_PLUGIN_ROOT}/scripts/provision-supabase.sh" <dir>
bash "${CLAUDE_PLUGIN_ROOT}/scripts/provision-vercel.sh"   <dir>
```

`provision-github.sh` creates the repo and, with the mode already decided, calls
`pipeline-github.sh` for the auto-merge, environments and rulesets. `provision-supabase.sh`
creates the production project and, in two-tier only, the staging one; it and
`provision-vercel.sh` each write their config keys and then re-render the callers
(`render-callers.sh <dir> --force`), so `migrate.yml` and `deploy-status.yml` exist by
the end of this step — a project with no Supabase project or no Vercel team simply never
gets those callers.

**If `pipeline-github.sh` refuses for ownership** (`repo is private and owned by the
personal account <owner>`) it has written nothing — the check runs before any
GitHub state is touched. Ask which organization to move it to, then recover with, in
this order:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/transfer-repo.sh" <dir> <org>
bash "${CLAUDE_PLUGIN_ROOT}/scripts/provision-github.sh" <dir>
```

The second command resumes the pipeline step (the repo itself is already marked
provisioned). Get an explicit yes before the transfer; a public repo may instead keep
its owner and accept per-repo secrets, which the script records as a deviation.

Before running the Supabase one, restate the cost from the interview if the user asked
for two-tier: it creates **two** projects, and Supabase caps active projects per
organisation on the free tier, so a second forge project in the same organisation needs
a paid plan (~$25/month). Single-tier creates one project and no staging environment.

Run each with `FORGE_DRY_RUN=1` first and show the plan if the user wants to see
exactly what will be created.

**If any script fails, stop.** Do not continue to the next service. Report which
succeeded — the config records it, so a later re-run picks up where this left off.

## 7. Bootstrap the vault

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/vault-bootstrap.sh" <dir> "<vault>"
```

## 8. Fill the brain

Invoke the `project-brain` skill in **INIT** mode against the new repo. `CONTEXT.md`
and `STATE.md` must describe what was actually created — the real project refs, the
real URLs — not a guess. Read the config and the deploy output first.

## 9. Hand off

Print:

- the repo URL and the owner it landed under
- the Supabase project **names** — `<name>-prod`, plus `<name>-staging` in two-tier
  (refs are in `.forge/config.json`)
- the Vercel project and its preview/production URL
- the vault folder path
- what is still manual:
  - install the `FORGE_CI_APP` on the repo (GitHub UI)
  - storing the database password(s) in a password manager
  - `verify: DATABASE_URL in environment <env> matches the Supabase dashboard's
    transaction-pooler string (host may be aws-0 or aws-1)` — for `production-db`, and
    `staging-db` in two-tier. The script constructs the host; the dashboard is the
    source of truth
  - once the rulesets are live: `gh variable set PIPELINE_ENABLED --body true -R <owner>/<repo>`
  - two-tier only: approving the standing promote PR on the first promotion — after
    that approval, `migrate.yml` applies the production migration

The scaffold ships one placeholder migration,
`supabase/migrations/00000000000000_baseline.sql` (a comment, no SQL), so the
`gates / migration drift` check has a directory to inspect from the first push. Nothing
needs bootstrapping: the one-off `gh workflow run migrate.yml -f bootstrap=true --ref
<branch>` dispatch is only for a repo `/forge-adopt` brings onto the pipeline with an
existing migrations history.

Then say what to do next: cut a feature branch from `origin/<branches.integration>`
(`staging` in two-tier, `main` in single-tier) and start the first feature with the
`spec-interviewer` agent.

## Failure modes worth naming

- **Supabase project creation succeeds but the GitHub secret write fails.** The refs
  are recorded in config and the projects exist; only the secrets are missing. Tell
  the user to add them in repo settings rather than re-running provisioning, which
  would try to create the projects again.
- **The rulesets step fails.** `pipeline-github.sh` exits 1 and leaves
  `.provisioned.pipeline` unset, so the next `provision-github.sh` run retries it.
  Say which step failed (`needs admin:org` means `gh auth refresh -h github.com -s
  admin:org`); do not tell the user the branches are protected until the re-run
  succeeds.
