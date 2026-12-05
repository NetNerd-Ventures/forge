---
name: forge-adopt
description: Bring an existing repo onto the forge conventions — audits what is already there, then backfills only the missing layers without overwriting anything. Use when the user says "adopt this repo", "/forge-adopt", "set this project up for forge", or wants an existing project on the same rails as a forge-init one.
argument-hint: "[path to repo, or omit for the current directory]"
disable-model-invocation: true
---

# forge-adopt

You bring an existing repo onto the forge conventions. **You never overwrite anything.**

A repo with no `AGENTS.md` is a half-hour problem. A repo whose stale-but-true
`AGENTS.md` you replaced is a much worse one — you destroyed the only record of why
things are the way they are, and nobody will notice until an agent confidently follows
your invention. Add what is missing; propose changes to what exists; never edit in
place without being asked. Never overwrite an existing `AGENTS.md` or `CLAUDE.md`.

## 1. Audit

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/adopt-audit.sh" <root>
```

Show the whole table, including what is already present. The `summary=` line tells the
user the size of the job before they commit to it.

## 2. Audit what exists, do not just count it

For every layer reported `present`, invoke the `project-brain` skill in **AUDIT** mode.
Present is not the same as correct: a 40KB `AGENTS.md` that contradicts the code is
worse than none, and the audit is the part that catches it.

Report drift as findings for a human. When a doc and the code disagree, **ask which is
current** — do not pick one.

## 3. Read the repo before proposing anything

This repo is not a forge-init project and may legitimately differ:

- a single Supabase project instead of two
- `develop` instead of `staging`
- npm or yarn instead of pnpm
- no Supabase at all

None of those are errors. Record each as a deviation in `.forge/config.json` and write
a dated note in `brain/Decisions/` explaining the repo's actual model. **Do not
migrate a working project onto forge's branch model** because the template assumes it.
The pipeline step (§6) comes after the backfill — it needs the config the backfill
writes.

## 4. Propose, then get approval

Present a numbered list: each missing layer, the exact file it would create, and one
line on why it earns its place. Get approval **for the set** before writing anything.

The user may want three of eleven. That is a complete answer, not a partial one.

## 5. Backfill only what was approved

- Write missing files from `${CLAUDE_PLUGIN_ROOT}/templates/repo/`, substituting
  `{{PROJECT}}`, `{{OWNER}}`, `{{DATE}}`.
- Where a template conflicts with an existing file, write the template content to
  `<file>.forge-proposed` and list it for the human to merge. Never merge it yourself.
- **`.claude/settings.json` is the one exception.** Never write a `.forge-proposed`
  copy of it: nobody merges those, and the repo then runs without the deny baseline,
  which is all a cloud session or routine gets because neither reads `~/.claude`. Run
  `bash "${CLAUDE_PLUGIN_ROOT}/scripts/merge-settings.sh" <root>` and show the deny
  rules it would add or remove; once the human approves, run it again with `--apply`.
  It appends missing rules; existing rules, their order and every other key stay. On a
  pipeline repo it also removes the blanket merge deny, so the `/factory` approver can
  merge `factory/*` PRs (guard rule 6 refuses other hand merges; `--admin` and `--auto`
  merges stay denied). Off the pipeline the blanket merge deny stays.
  `Bash(gh pr create*)` is added only when the repo is on the pipeline, where
  `open-pr.yml` opens the PR; elsewhere agents still open their own draft PRs.
- The parallel-work layer comes with the template set: `.worktreeinclude` (local and
  test env files only, so a worktree can run the gates) and the `.claude/worktrees/`
  line from `.gitignore.append`. Before writing `.worktreeinclude`, list the repo's
  gitignored env files and keep only local or test ones; never add a production,
  preview or backup env file.
- `.forge/config.json` gets the repo's **real** branch names and refs, not the
  defaults.
- Fill `brain/CONTEXT.md` from what the code actually says: read `package.json`, the
  directory layout, the CI workflows, the test command. Everything you write must be a
  fact you verified. An invented convention is worse than a missing one.
- Backfill `brain/Decisions/` from git history only where the reason is genuinely
  recoverable from commits or PRs. If you cannot tell why something was done, leave it
  out rather than guess.

## 6. Pipeline

Bring the repo onto the forge-ci pipeline — the merge queue, gates, and (two-tier) the
standing promote PR. This runs **after** the backfill so `.forge/config.json` exists
with the repo's real branch names before anything here reads it. This is not
automatic: confirm each step with the human before it touches GitHub.

**Derive the mode from what is real, not from a template.** Look at the repo's actual
branches (`git branch -r`) and Supabase projects, not forge-init's defaults:

- One Supabase project (or none) and one long-lived branch → `single-tier`.
  `branches.integration = branches.production`.
- Two Supabase projects (staging + prod) and two long-lived branches → `two-tier`.

Write the result into `.forge/config.json`'s `pipeline` block (`mode`, `packageManager`,
`forgeCi` pinned to the current `NetNerd-Ventures/forge-ci` tag, `hasMigrations`).
Leave `reviewRequired` out unless the user overrides it: `render-callers.sh` derives it
from the mode (`true` in two-tier, where the cross-model review gates the merge;
`false` in single-tier, where it is advisory). An explicit `true`/`false` in config
wins over the derived value.

**Migrations ledger — the session never bootstraps it.** If the repo has no migrations
directory, set `pipeline.hasMigrations=false` and there is nothing further to do here.
Otherwise: after the callers have landed on the default branch (below), tell the human
to run, **once**, from their own machine:

```bash
gh workflow run migrate.yml -f bootstrap=true --ref <production>
gh workflow run migrate.yml -f bootstrap=true --ref <integration>   # two-tier only
```

The session **never** runs `migrate.sh --bootstrap` itself — that command establishes the
ledger against a live database and is a one-off human action, not something an agent
initiates.

**Org transfer is a precondition for a private repo outside `NetNerd-Ventures`.** The
merge queue and the org-scoped secrets `pipeline-github.sh` sets up are org-only. If the
repo is private and owned by anyone else:

- State the consequence plainly: without the transfer, there is no merge queue and no
  org secrets — `pipeline-github.sh` will refuse.
- Get an explicit yes before running `transfer-repo.sh <root> NetNerd-Ventures`.

A **public** repo owned outside the org may decline the transfer. That is a real answer:
`pipeline-github.sh` falls back to per-repo secrets and records the choice as a
deviation in `.forge/config.json` (`"secrets":"per-repo"`).

Then:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/render-callers.sh" <root>
```

List every `.forge-proposed` file it wrote — a caller that would overwrite something
already in `.github/workflows/` lands there instead of clobbering it. The audit marks
a same-named file that does not reference forge-ci as `present … (not a forge-ci
caller)`: that is the consumer's own workflow, and the human decides whether the
proposed caller replaces it.

**Legacy workflows.** The audit's `legacy:` rows name the pre-pipeline forge 1.1.0
workflows (`ci.yml` and the two `deploy-*.yml` files). They duplicate the callers, and
the deploy ones would apply migrations in a race with `migrate.yml`. Propose deleting
each one — a numbered list with the file and the caller that replaces it — and put them
under "needs a human" in the report. **Never delete them yourself**, and never before
the callers are on the default branch with `PIPELINE_ENABLED=true`.

Copy the runbook for the derived mode (`developer-workflow.two-tier.md` or `developer-workflow.single-tier.md`
from `${CLAUDE_PLUGIN_ROOT}/templates/runbooks/`) to `docs/runbooks/developer-workflow.md`,
same never-overwrite rule.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-github.sh" <root> --dry-run
```

Show the plan. On approval, run it without `--dry-run`. If it stops on `needs admin:org`,
tell the human to run `gh auth refresh -h github.com -s admin:org` and re-run.

**Hand off what is still manual:**

- install the `FORGE_CI_APP` on the repo (GitHub UI)
- `DATABASE_URL` on each environment, if Supabase provisioning did not already set it,
  and the `verify:` line the script prints — the pooler host is constructed, so the
  dashboard's transaction-pooler string is the source of truth
- `VERCEL_TOKEN`
- once the rulesets are live: `gh variable set PIPELINE_ENABLED --body true -R <owner>/<repo>`
- the first smoke branch — push one small change and watch the `gates / …` checks and
  the advisory review comment appear on its PR

## 7. Bootstrap the vault

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/vault-bootstrap.sh" <root> "<vault>"
```

## 8. Report

State what you created, what you left as `.forge-proposed`, what drift you found, and
what still needs a human — including every legacy workflow proposed for deletion and
the `DATABASE_URL` verify line `pipeline-github.sh` printed. Then run the audit again
and show the new `summary=` line so the user can see the delta they actually got.

## Refresh mode

Running `/forge-adopt` on an already-adopted project is how you pick up a newer forge
version's templates. The same rules apply: nothing is overwritten, changes land as
`.forge-proposed`.
