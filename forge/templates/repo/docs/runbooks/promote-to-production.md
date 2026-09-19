# Runbook: promote to production

Who runs this: a human. The pipeline keeps a standing PR, titled **Promote
`{{INTEGRATION}}` to `{{PRODUCTION}}`**, open whenever `{{INTEGRATION}}` is ahead
of `{{PRODUCTION}}`. `/promote` runs the preflight checks below and opens or
refreshes it; you are the one who approves and merges it.

## What refreshes the PR

Every merge to `{{INTEGRATION}}` regenerates the promote PR's body: the commit
log and the list of migration files that would ship to production. There is
nothing to create by hand — if the PR is missing, either there is nothing to
promote or the pipeline is misconfigured.

## Before you approve

You need: push access to `{{PROJECT}}` and approver rights on the promote PR.

1. **Confirm the integration deployment is actually green.**

   ```bash
   git fetch origin
   gh pr checks --repo {{OWNER}}/{{PROJECT}} $(gh pr list --base {{PRODUCTION}} --head {{INTEGRATION}} --json number -q '.[0].number')
   ```

   `migrate` and `deploy-status` must both be green on the latest
   `{{INTEGRATION}}` commit.

2. **Read the migration diff**, if the PR body lists any migration files.
   For every migration about to reach production, answer:
   - Does every new table have `enable row level security`?
   - Does every new policy have a pgTAP test?
   - Is anything destructive (`drop`, `truncate`, a narrowing `alter column`)?
     If so, is there a decision record in `brain/Decisions/` saying what
     happens to existing rows?

   If you cannot answer all of these, stop and run `supabase-guardian`.

3. **Read the commit log** in the PR body. Anything you did not expect is a
   reason to stop and ask, not to approve.

## Who approves

Anyone with approver rights on the promote PR. There is no separate reviewer
role in the pipeline config — approving is the point of no return, so read the
checklist above before you click it.

## Approve and merge

Approve the PR, then merge immediately. A new push to `{{INTEGRATION}}` after
your approval dismisses it, so approve and merge in the same sitting.
Auto-merge is never enabled on the promote PR — nothing reaches production
without a person clicking Merge.

## What `migrate.yml` does after the merge

The merge to `{{PRODUCTION}}` triggers `migrate.yml`, which applies every
pending migration file to the production database using credentials that only
exist for `{{PRODUCTION}}`, then verifies the migration ledger against the
repo. `deploy-status.yml` runs alongside it and fails loudly if the production
deployment never goes READY. Both open a GitHub issue if they fail.

## Verify

```bash
gh run watch
curl -sS -o /dev/null -w '%{http_code}\n' https://<production-url>/api/health
```

Health check returns 200, and the `migrate` and `deploy-status` checks on the
`{{PRODUCTION}}` commit are both green.

## If it goes wrong

**The app is broken but the database is fine.** Revert the code and let it
flow back through the pipeline as a normal PR into `{{INTEGRATION}}`, then
promote again:

```bash
git revert <merge-sha>
git push -u origin <you>/revert-<topic>
```

**The migration is the problem.** Never delete rows from the migration ledger
by hand, and do not revert the migration file blindly — a reverting migration
on a table that has taken writes can lose data. Write a *new* forward
migration that fixes the problem, test it locally against a restored copy of
the production snapshot, and promote that through the same path: local →
`{{INTEGRATION}}` → the promote PR.

Supabase keeps automatic backups; restore is in the dashboard under Database →
Backups. Restoring loses everything written since the snapshot, so treat it as
the last option, and write down what you chose and why in `brain/Decisions/`.
