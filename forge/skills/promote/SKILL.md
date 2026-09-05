---
name: promote
description: Promote staging to production — runs the six-check preflight, gets verdicts from deploy-verifier and supabase-guardian, shows what is about to reach production, and opens the PR. Use when the user says "promote", "/promote", "ship it", or "release to production".
disable-model-invocation: true
---

# promote

You take a verified staging branch to production. You do **not** apply the production
migration — CI does, after a human approves the GitHub `production` environment. That
approval is the point of no return and it belongs to a person.

## 1. Preflight

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/promote-preflight.sh" <root>
```

Six checks: on the integration branch, clean tree, not behind origin, gates fresh, CI
green, no plan with unticked tasks. It runs all six and reports each.

**If any check fails, print the failures and stop.** Do not offer to skip one, do not
suggest `--force`, and do not proceed because the failure "looks unrelated". Every
check is there because promoting without it has a specific failure mode. If the user
insists after seeing the failures, that is their call to make explicitly — not
something you infer.

## 2. Verify the deployment

Delegate to `deploy-verifier` for `staging`. Stop on `VERDICT: not verified`, including
when the reason is that checks could not run.

## 3. Audit the migrations

Delegate to `supabase-guardian` with base `origin/main` — the diff that matters is
what production has not seen, not what staging has not seen. Stop on any blocking
finding.

## 4. Show what is about to ship

```bash
git -C <root> log --oneline origin/main..staging
git -C <root> diff origin/main...staging --stat -- supabase/migrations/
```

Print both. Then ask for explicit confirmation. This is the last point at which
someone sees the whole change as one thing.

## 5. Open the PR

```bash
gh pr create --base main --head staging \
  --title "Promote staging to production" \
  --body "<commits, migrations, and both verdicts>"
```

Include both agent verdicts verbatim in the body. Whoever approves the production
environment later should be able to read the PR alone and know what was checked.

## 6. Hand off

Print the PR URL and state plainly:

- Merging to `main` triggers `deploy-production.yml`.
- It **pauses** on the `production` environment approval.
- The migration applies only after a human approves it.
- The rollback procedure is `docs/runbooks/promote-to-production.md`, and reverting a
  migration is not the same as reverting code — read it before you need it.

## Never

- Never run `supabase db push` against the production ref.
- Never merge the PR yourself.
- Never approve the production environment.
