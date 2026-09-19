# {{PROJECT}}: how we code and ship

The short version: **you push a branch; the machine does the rest; the PR into
`{{PRODUCTION}}` is the approval.**

## The pipeline at a glance

```
you: git push origin <your-branch>
        |
        v
  gates run on the push  (typecheck, unit tests, migration drift, gitleaks, actionlint)
        v
  a PR to `{{PRODUCTION}}` is opened for you, auto-merge already on
        |
        v
  cross-model review (a non-Claude model reviews Claude-authored code)
        |
        v
  merge queue merges into `{{PRODUCTION}}` when everything is green
        |
        +--> Vercel builds production
        +--> migrate.yml applies pending migrations to the production DB
        +--> deploy-status.yml fails loudly if production never goes READY
```

One branch matters: `{{PRODUCTION}}`. Nobody pushes to it directly; the pipeline
merges into it, and only through a PR. There is no separate integration tier, so
the PR into `{{PRODUCTION}}` is the approval; review is advisory.

## Your daily loop

### Start a branch

```
git fetch origin
git switch -c <you>/<topic> origin/{{PRODUCTION}}
```

Branch from `origin/{{PRODUCTION}}`.

### Work and check locally

Before you push, run the gates that catch the most:

```
{{PKG}} run typecheck
{{PKG}} run test
{{PKG}} run test:db
```

### Push

```
git push -u origin <you>/<topic>
```

That is the whole deploy command. Within a minute or two GitHub shows:

- the gate checks running on your commit;
- a PR against `{{PRODUCTION}}`, titled from your last commit, with a body that
  lists any migration files you touched;
- auto-merge enabled on that PR.

Every later push to the same branch reruns the gates and refreshes the PR. You never
run `gh pr create` yourself.

### Watch the checks

The required checks must go green: typecheck, unit tests, migration drift,
gitleaks, actionlint, cross-model review.

The **cross-model review** posts one sticky comment on the PR naming the reviewing
model and its findings by severity. A `critical` or `high` finding turns the check
red.

- Fix it and push. That is the default.
- If the finding is wrong, reply on the PR with why, then add the `review-override`
  label. The check goes green and records who overrode it. Do not add the label to
  save time on a finding you have not read.
- "PR too large for review": split the branch.

### Merge and QA

When the checks are green the merge queue takes the PR, builds the actual merge
result against `{{PRODUCTION}}`, and merges it. Then check that `migrate` is
green and `deploy-status` is green on the `{{PRODUCTION}}` commit, and that the
feature does what you meant.

### Done

Your branch is deleted automatically after the merge. Anything you push to it again
starts a fresh PR.

## Migrations

Migrations live under the configured migrations directory. The pipeline applies
them; you never apply them to the production database by hand.

1. Write the migration file and apply it locally (`supabase db reset`), then run
   the code that depends on it.
2. Enable RLS in the same file as any new table, with a matching pgTAP test.
3. Push. The PR body lists the migration files. When the PR merges, `migrate.yml`
   applies every pending file to production and verifies the ledger against the
   repo.
4. Before pushing, you can preview what would apply with
   `{{PKG}} exec supabase ...` locally, or run the pipeline's own script with
   `--dry-run` to see pending migrations without applying them.

If `migrate` goes red, the log names the file that failed and the ledger shows what
applied. Fix the file in a new migration (never edit an applied one) and push.

## When a check is red

| Symptom | Cause and fix |
|---|---|
| No PR appeared after a push | Either the branch has no commits beyond `{{PRODUCTION}}`, or the push was to `{{PRODUCTION}}` directly. Check the `open-pr` job in the CI run. |
| Cross-model review failed | Fix and push, or if the finding is wrong, add the `review-override` label after replying on the PR. "PR too large for review" means split the branch. |
| `deploy-status` red | The build failed. The check links the build log. Fix forward. |
| `migrate` red | The log names the file that failed and the ledger shows what applied. Fix the file in a new migration and push. |
| Someone needs to push directly to `{{PRODUCTION}}` | No. There is no bypass; find another way through the pipeline. |
