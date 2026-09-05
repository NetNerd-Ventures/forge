# Runbook: promote staging to production

Who runs this: a human. `/promote` automates the checks and opens the PR, but the
production migration is applied by CI only after **you** approve the GitHub
`production` environment.

## Before you start

You need: push access to `{{PROJECT}}`, approver rights on the `production` GitHub
environment, and the Supabase dashboard open for `{{PROJECT}}-prod`.

## 1. Confirm staging is actually green

```bash
git checkout staging && git pull
pnpm verify
gh run list --branch staging --limit 1
```

All three must be clean. A green local run with a red CI run means something differs
between your machine and CI — find out what before promoting, don't re-run until it
passes.

## 2. Read the migration diff

```bash
git diff origin/main...staging -- supabase/migrations/
```

For every migration about to reach production, answer:

- Does every new table have `enable row level security`?
- Does every new policy have a pgTAP test?
- Is anything destructive (`drop`, `truncate`, a narrowing `alter column`)? If so, is
  there a decision record in `brain/Decisions/` saying what happens to existing rows?
- Will it apply to a database that already has data, not just an empty one?

If you cannot answer all four, stop and run `supabase-guardian`.

## 3. Read the commit diff

```bash
git log --oneline origin/main..staging
```

Anything here you did not expect is a reason to stop.

## 4. Open the promotion PR

```bash
gh pr create --base main --head staging \
  --title "Promote staging to production" \
  --body "Commits and migrations listed below."
```

Or run `/promote`, which does steps 1-4 and refuses if any precondition fails.

## 5. Merge and approve

Merging to `main` triggers `deploy-production.yml`, which **pauses** on the
`production` environment approval. Approve it only when you are ready for the
migration to apply. Approving is the point of no return.

## 6. Verify

```bash
gh run watch
curl -sS -o /dev/null -w '%{http_code}\n' https://<production-url>/api/health
supabase migration list --project-ref <prod-ref>
```

Health check returns 200, and the production migration list matches staging.

## If it goes wrong

**The app is broken but the database is fine.** Revert the code and redeploy:

```bash
git revert <merge-sha> && git push
```

**The migration is the problem.** Do not revert it blindly — a reverting migration on
a table that has taken writes can lose data. Write a *new* forward migration that
fixes the problem, test it locally against a restored copy of the production
snapshot, and promote that through the same path.

Supabase keeps automatic backups; restore is in the dashboard under Database →
Backups. Restoring loses everything written since the snapshot, so treat it as the
last option, and write down what you chose and why in `brain/Decisions/`.
