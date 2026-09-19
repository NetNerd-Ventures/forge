# Forge CI — one deploy pipeline for every project

**Date:** 2026-09-18
**Status:** Draft for review
**Author:** Andy Bass + Claude (brainstorming session)
**Supersedes:** the `ci.yml` / `deploy-staging.yml` / `deploy-production.yml` templates in
`forge/templates/repo/.github/workflows/`

## Goal

Every project scaffolded by `/forge-init` or retrofitted by `/forge-adopt` commits, merges,
opens PRs and deploys the same way: the PR-gated pipeline built for LolliForce on the
`andy/pipeline` branch (`docs/superpowers/plans/2026-09-14-pr-gated-deploy-pipeline.md` in
that repo). The pipeline logic lives once, in a shared repo of reusable workflows, so a
fix lands in every project by bumping a tag rather than by re-copying files.

The short version stays: **you push a branch; the machine does the rest; a human
approves production.**

## Non-goals

- New gate types. v1 ships exactly the gates `andy/pipeline` has; project-specific gates
  (build gates, client images, legal documents, adapter conformance, voice eval) stay in
  the owning repo and are never templated.
- Changes to the vault or brain layers.
- Automated `forge-ci` tag bumps across consumer repos (Dependabot). v1 bumps are a manual
  `pipeline.forgeCi` edit plus `/forge-adopt`. Follow-up, not v1.
- Multi-host support. Vercel + Supabase + GitHub, as forge already assumes.
- A second approver for production. The ruleset rule stays "approver is not the last
  pusher", which the merge queue satisfies by construction.

## Decisions taken

| Decision | Choice | Rationale |
|---|---|---|
| Vehicle | The forge plugin (`/forge-init`, `/forge-adopt`) | Both entry points exist; adopt already audits-then-backfills without overwriting |
| Where CI logic lives | `workflow_call` workflows in a separate **public** repo `NetNerd-Ventures/forge-ci`, pinned by tag | `uses:` needs a repo path; fix once, bump everywhere; plugin releases stay decoupled from CI releases. Public because private reusable workflows are callable only from the same org, and the `andybass/*` repos must work before any transfer; the repo holds no secrets |
| Branch model | Two modes chosen per repo: `two-tier` (`staging`→`main`) and `single-tier` (`main` only) | Four of five retrofit targets are single-branch with one Supabase project; forcing `staging` costs a second Supabase project each and doubles promote machinery for low-traffic repos |
| Credentials | One GitHub App and org-scoped secrets under `NetNerd-Ventures`; `andybass/*` repos offered a transfer into the org | Per-repo secrets and app installs drift on rotation; a personal account cannot hold org secrets |
| Cross-model review | Required check on `two-tier`, advisory (comment only, never red) on `single-tier` | Spend per PR is not justified on low-traffic repos; the finding is still visible |
| Guard rails | `guard.sh` enforces the pipeline's "never by hand" rules | Forge's principle: enforce with hooks, not requests |

## Retrofit targets audited (2026-09-18)

| Repo | Owner | Supabase | Branches | Pkg mgr | CI today | forge-adopted |
|---|---|---|---|---|---|---|
| lolliforce/platform | (source) | staging + prod | `staging`, `main` | npm | full pipeline on `andy/pipeline` | no |
| council | NetNerd-Ventures | prod only, edge functions | `main` | bun | ci, codeql, semgrep, zap, supabase-functions, commercial-release | yes |
| loom | andybass | prod only | `main` | npm | ci, deploy-production (verify→migrate→deploy→smoke) | yes |
| tedx-macatawa-platform | andybass | yes (Drizzle + Supabase) | `main` | npm | ci, a11y, load-test, perf | no |
| AIPlatform | andybass | migrations dir | `main` | npm | none | no |
| netnerd-revival | andybass | edge functions, no tests | `main` | bun **and** npm lockfiles | none | no |

## Architecture

### `NetNerd-Ventures/forge-ci` (new repo)

```
.github/workflows/          workflow_call entry points, one per stage
  gates.yml                 typecheck, unit tests, migration drift, gitleaks, actionlint
  open-pr.yml               opens/refreshes the PR for a pushed branch; auto-merge per mode
  cross-model-review.yml    runs scripts/cross-model-review.mjs; required or advisory per input
  migrate.yml               applies pending migrations on merge to integration/production
  deploy-status.yml         waits for the Vercel deployment to reach READY
  promote.yml               two-tier only: keeps the standing staging→main PR current
  self-test.yml             forge-ci's own CI (see Testing)
scripts/
  cross-model-review.mjs    extracted from andy/pipeline; git runs in REPO_ROOT; --config, --advisory
  cross-model-review.config.json
  migrate.sh                extracted; REPO_ROOT, MIGRATIONS_DIR, ledger table via env
  check-migration-drift.cjs
  wait-for-vercel-deploy.cjs  project id, team id and rebuild paths as arguments
  apply-rulesets.sh         renders rulesets/*.json per mode; idempotent gh api
rulesets/
  integration.json  production.json
test/
  _test-*.cjs  test_*.sh  run.sh
  fixtures/consumer-two-tier/  fixtures/consumer-single-tier/  hand-written callers, actionlint'd
README.md                   inputs/secrets table for every workflow, tag policy
```

Every reusable workflow takes explicit `inputs` (`forge-ci-ref`, `package-manager`,
`migrations-dir`, `required`, `integration-branch`, `production-branch`, …) and explicit
`secrets` (`app-id`, `app-private-key`, the review vendor keys, `vercel-token`). The caller
passes secrets by name, with one exception: `migrate.yml` reads the environment-scoped
`DATABASE_URL` itself, because only the called job selects the `staging-db`/`production-db`
environment and a caller cannot forward an environment secret; its caller uses
`secrets: inherit`. Reusable workflows do not ship their scripts, so each one checks out
`forge-ci` at the `forge-ci-ref` input (the same tag the caller pins) into `.forge-ci/`;
scripts find the consumer through `REPO_ROOT`, never through their own location. Tags:
`v1`, `v1.x.y`; consumers pin the major.

Check-runs from a called workflow are named `<caller job id> / <callee job name>`, so the
generated callers fix their job ids (`gates`, `review`) and the ruleset contexts are
`gates / typecheck`, `gates / unit tests`, `gates / migration drift`, `gates / gitleaks`,
`gates / actionlint`, `review / cross-model review`, plus `extraGates` verbatim.

Security properties carried over from `andy/pipeline` and re-verified by `self-test.yml`:
event data (branch names, commit subjects, actor) never reaches a shell through `${{ }}`;
jobs run with `contents: read`; writes that must trigger other workflows (open PR, enable
auto-merge, refresh the promote PR) use an App-minted token, while the review's sticky
comment uses `GITHUB_TOKEN` with `pull-requests: write`; third-party actions are SHA-pinned.

### forge plugin (existing repo)

- `forge/templates/repo/.github/workflows/` is replaced by **callers** generated from
  `.forge/config.json`. A caller is ~10 lines: `on:`, `uses: NetNerd-Ventures/forge-ci/.github/workflows/<stage>.yml@v1`, `with:` from config, `secrets:` passthrough.
  `promote.yml` is generated only in `two-tier`. `migrate.yml` only when `supabase.prod` is set.
- New templates: `.github/pull_request_template.md`; `docs/runbooks/developer-workflow.md`
  rendered per mode (the lolliforce runbook is the two-tier text; single-tier drops §5 promote
  and says "the PR to `main` is the approval"); a `CLAUDE.md` block "Environments, branches,
  deploys" with the mode's branch flow.
- `.forge/config.json` schema gains:

  ```json
  "pipeline": {
    "mode": "two-tier" | "single-tier",
    "forgeCi": "v1",
    "review": { "provider": "openai", "required": true },
    "extraGates": ["check-build-gates", "check-client-images"]
  }
  ```

  `branches.integration` / `branches.production` already exist and must agree with `mode`
  (`two-tier` ⇒ integration ≠ production). `extraGates` are the names of project-owned
  workflows the rulesets list as required checks; forge validates they exist and never
  templates them.
- `guard.sh` gains rules, gated as today on `.forge/config.json`: block `gh pr create`
  and `gh pr merge` (the pipeline opens PRs; humans merge in the GitHub UI), block direct
  `supabase db push` / MCP `apply_migration` to production, block `migrate.sh production`
  without `--dry-run` outside CI.
- `/forge-adopt` additions, each confirmed before an external action: detect mode from
  existing branches and Supabase projects; offer repo transfer into `NetNerd-Ventures`
  (declining records a `deviations[]` entry and falls back to per-repo secrets via
  `gh secret set`); add the repo to the org secrets' selected-repo scope; install the App;
  apply rulesets; write callers; write the runbook. Existing conflicting workflows land
  as `.forge-proposed` files, per adopt's never-overwrite rule.
- `/forge-init` does the same on a fresh repo, defaulting to `two-tier` when it provisions
  two Supabase projects and `single-tier` when the user declines the second (the existing
  cost warning is the branch point).
- `/promote` preflight: rulesets on disk match rulesets live (drift = red); in `two-tier`
  it reports the standing promote PR instead of building a merge by hand. `deploy-verifier`
  reads `deploy-status.yml` results.

### Modes

**two-tier** — feature → gates → PR to `staging` (auto-merge on, skipped for `wip/`) →
cross-model review (required) → merge queue → `migrate` staging → `deploy-status` →
`promote.yml` refreshes the standing PR → one human approval → merge → `migrate` prod →
`deploy-status` prod.

**single-tier** — feature → gates → PR to `main` (auto-merge **off**; the human approval
on this PR is the production gate) → cross-model review (advisory) → merge queue →
`migrate` prod → `deploy-status` prod. No `promote.yml`.

Graduation single → two: create `staging` from `main`, provision the staging Supabase
project, flip `mode`, re-run `/forge-adopt`. Callers change only through regeneration.

### Credentials

- `FORGE_CI_APP` (rename of `LF_CI_APP`) installed once on the org, granted to selected
  repos. Org secrets `FORGE_CI_APP_ID`, `FORGE_CI_APP_PRIVATE_KEY`, `FORGE_REVIEW_API_KEY`,
  scoped to selected repos. Supabase credentials stay per-repo (they are per-project by
  nature) and are written by `/forge-init`'s existing provisioning.
- Rotation runbook in `forge-ci/README.md`: rotate the org secret once; per-repo fallback
  repos are listed by `gh api` query on the `deviations[]` entry.

### Rulesets

`production.json`: require PR, require the gate checks + `cross-model review` (two-tier) +
`extraGates`, require one approval, dismiss stale approvals on push, approver ≠ last
pusher, no force push, no deletion. The merge queue is on `integration.json` (same rules
without the approval requirement) in two-tier mode; in single-tier mode the queue is added
to `production.json` since it is the only integration point. Two-tier production has no
queue: its only PR is the promote PR. Applied by `apply-rulesets.sh`, which reads the check names from the
config so `extraGates` are included.

## Data flow of a change (two-tier)

1. Developer pushes `andy/topic`. `open-pr.yml` opens the PR via the App token.
2. `gates.yml` and `cross-model-review.yml` run on the PR; `extraGates` run from the
   consumer's own workflows.
3. Merge queue merges into `staging`. `migrate.yml` applies pending files using
   `migrate.sh` (ledger `_migration_log`, dry-run first). `deploy-status.yml` waits for
   Vercel READY.
4. `promote.yml` regenerates the standing staging→main PR body from `origin/main..origin/staging`.
5. Human approves and merges. Steps 3 repeat against production.

## Error handling

- A gate that cannot run (missing lockfile, no `migrations-dir`) fails red with the input
  it was missing, never green-by-skip. Path-scoped gates that did not touch their paths
  report green immediately, as today.
- `migrate.sh` refuses to run when the branch lacks the files it is asked to apply
  (fixes the current "silently exits 0" behaviour noted in lolliforce's `CLAUDE.md`).
- `promote.yml` turns auto-merge back off if a human enabled it, and says so in the log.
- `/forge-adopt` on a repo whose live rulesets differ from `rulesets/*.json` stops and
  shows the diff; it never overwrites a ruleset it did not create.
- A `forge-ci` tag that does not exist fails the caller at workflow-resolution time;
  `/forge-adopt` checks the tag exists before writing callers.

## Testing

- `forge-ci/self-test.yml`: actionlint + shellcheck on everything; the three `_test-*.cjs`
  suites from `andy/pipeline`; a job that checks out `test/fixtures/consumer-repo`, renders
  callers for both modes, and runs `gates.yml` against it via `workflow_call`.
- forge plugin: `test/test_ci_templates.sh` rewritten to assert caller generation for both
  modes and both Supabase shapes; `test_guard.sh` extended for the new rules;
  `test_adopt.sh` extended for mode detection and the `.forge-proposed` path.
- First real consumer: lolliforce on `andy/pipeline`, whose workflows become callers plus
  its `extraGates`. Its existing gates going green on a real PR is the acceptance test.

## Retrofit order

1. lolliforce (source; `andy/pipeline` becomes callers + extraGates; test suites move to `forge-ci`).
2. loom, council (already forge-adopted; `single-tier`).
3. tedx-macatawa-platform, AIPlatform, netnerd-revival (full `/forge-adopt`; netnerd-revival
   must choose one lockfile first, recorded as a precondition in its plan).

## Post-merge verification (human)

- Merge a real feature PR into lolliforce staging through the queue and confirm
  `migrate`, `deploy-status` and `promote` are green and the promote PR body lists the change.
- Approve and merge the promote PR; confirm production READY and the migration ledger advanced.
- On one single-tier repo, confirm a PR to `main` cannot merge without an approval and
  that the review comment appears without blocking.
