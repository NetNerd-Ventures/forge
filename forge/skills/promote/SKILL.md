---
name: promote
description: Promote staging to production — runs the seven-check preflight, gets verdicts from deploy-verifier and supabase-guardian, shows what is about to reach production, and comments the verdicts on the standing promote PR. Use when the user says "promote", "/promote", "ship it", or "release to production".
disable-model-invocation: true
---

# promote

You take a verified staging branch to production. You do **not** apply the production
migration — CI does, after a human approves the standing promote PR. That approval is
the point of no return and it belongs to a person.

In single-tier mode there is no separate promote step: the PR into production is
itself the approval. `promote-preflight.sh` refuses outright in that mode — run it
first and stop if it does.

## 1. Preflight

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/promote-preflight.sh" <root>
```

Seven checks (two-tier only): on the integration branch, clean tree, not behind
origin, gates green on `origin/<integration>`'s tip, rulesets match forge-ci, no plan
with unticked tasks, and the standing promote PR exists with auto-merge off. It runs
all seven and reports each.

**If any check fails, print the failures and stop.** Do not offer to skip one, do not
suggest `--force`, and do not proceed because the failure "looks unrelated". Every
check is there because promoting without it has a specific failure mode. If the user
insists after seeing the failures, that is their call to make explicitly — not
something you infer.

Read the branch names once, and use them everywhere below — they are the repo's,
not the template's (`develop` instead of `staging` is a legitimate adopted model):

```bash
INTEGRATION=$(jq -r '.branches.integration' <root>/.forge/config.json)
PRODUCTION=$(jq -r '.branches.production' <root>/.forge/config.json)
```

## 2. Verify the deployment

Delegate to `deploy-verifier` for `staging` (the environment behind
`branches.integration`). Stop on `VERDICT: not verified`, including when the reason is
that checks could not run.

## 3. Audit the migrations

Delegate to `supabase-guardian` with base `origin/<production>` — the diff that matters
is what production has not seen, not what the integration branch has not seen. Stop on
any blocking finding.

## 4. Show what is about to ship

```bash
git -C <root> log --oneline origin/<production>..<integration>
git -C <root> diff origin/<production>...<integration> --stat -- supabase/migrations/
```

Print both. Then ask for explicit confirmation. This is the last point at which
someone sees the whole change as one thing.

## 5. Comment the verdicts on the standing PR

The promote PR already exists — preflight's last check confirmed it (its URL is in
that check's output). Never open a new one.

```bash
gh pr comment <number> --body-file <tmp-file-with-both-verdicts>
```

Include both agent verdicts verbatim in the comment body. Whoever approves the promote
PR later should be able to read it alone and know what was checked.

## 6. Hand off

Print the PR URL and state plainly:

- Merging it triggers `migrate.yml`, which applies the migration, and
  `deploy-status.yml`, which confirms the deploy reaches `READY`.
- The migration applies only after a human approves and merges the PR.
- The rollback procedure is `docs/runbooks/promote-to-production.md`, and reverting a
  migration is not the same as reverting code — read it before you need it.

## Never

- Never run `supabase db push` against the production ref.
- Never open a new pull request — the promote PR is standing, not opened per promotion.
- Never merge the PR yourself.
- Never enable auto-merge on the promote PR.
