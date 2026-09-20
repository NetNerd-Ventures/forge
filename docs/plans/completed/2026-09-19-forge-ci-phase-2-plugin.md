# forge-ci Phase 2: the forge plugin generates, guards and promotes the pipeline

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/forge-init` and `/forge-adopt` put a project on the `NetNerd-Ventures/forge-ci` pipeline — mode-aware caller workflows, rulesets, environments, secrets scoping, runbook, guard rules — and `/promote` works against the standing promote PR instead of hand-building one.

**Architecture:** A new `forge/lib/pipeline.sh` derives the pipeline mode and every caller value from `.forge/config.json`. `forge/scripts/render-callers.sh` renders caller workflows from `forge/templates/callers/*.yml` (placeholder substitution, `.forge-proposed` on conflict, same idiom as `scaffold.sh`). `forge/scripts/rulesets.sh` fetches forge-ci's `apply-rulesets.sh` + templates at the pinned tag into a cache and applies or checks them. `provision-github.sh` gains environments, the `PIPELINE_ENABLED` variable, org-secret scoping and repo settings. `guardrules.sh` gains the "never by hand" rules. Skills and the preflight script are rewritten around the standing PR. The old `ci.yml`/`deploy-*.yml` templates are deleted.

**Tech Stack:** bash (`set -uo pipefail` as the plugin does), `jq`, `gh`, `actionlint` (dev), the plugin's `test/lib.sh` (`assert_eq`, `assert_contains`) run by `bash test/run.sh`. forge-ci `v1.1.0` (Task 1) is the runtime.

**Spec:** `docs/specs/2026-09-18-forge-ci-pipeline-design.md` (this repo). Phase 1 (done): `docs/plans/completed/2026-09-18-forge-ci-phase-1-extraction.md`. forge-ci README is the caller contract: `https://github.com/NetNerd-Ventures/forge-ci`.

## Global Constraints

- Plugin repo: `~/.claude/plugins/marketplaces/andybass-forge` (branch `main`; commit per task, no push). forge-ci repo: `~/Development/js/forge-ci` (Task 1 only; push + tag `v1.1.0` prompts).
- Plugin scripts: `#!/usr/bin/env bash`, `set -uo pipefail`, `HERE`/`FORGE_ROOT` idiom from `forge/scripts/scaffold.sh`, source libs with `. "$FORGE_ROOT/lib/<x>.sh"`. Config access only through `forge_config_get`/`forge_config_set` (`forge/lib/config.sh`). Never overwrite an existing consumer file: write `<file>.forge-proposed` instead (adopt rule, `forge/skills/forge-adopt/SKILL.md` §5).
- `.forge/config.json` gains:
  ```json
  "pipeline": { "mode": "two-tier", "forgeCi": "v1", "reviewRequired": true,
                "packageManager": "pnpm", "hasMigrations": true, "migrationsDir": "supabase/migrations",
                "vercel": { "teamId": "", "projects": [ { "name": "", "id": "", "paths": "src/,package.json" } ] },
                "extraGates": [] }
  ```
  `mode` must agree with `branches`: `two-tier` ⇔ `branches.integration != branches.production`.
- Caller job ids are fixed: `gates` (gates.yml), `review` (cross-model-review.yml). Required-check contexts: `gates / typecheck`, `gates / unit tests`, `gates / migration drift`, `gates / gitleaks`, `gates / actionlint`, `review / cross-model review` (two-tier only), plus `pipeline.extraGates` verbatim.
- `migrate.yml` caller uses `secrets: inherit` (environment-scoped `DATABASE_URL`); every other caller passes secrets by name: `FORGE_CI_APP_ID`, `FORGE_CI_APP_PRIVATE_KEY`, `FORGE_REVIEW_OPENAI_API_KEY`, `FORGE_REVIEW_XAI_API_KEY`, `FORGE_REVIEW_ANTHROPIC_API_KEY`, `VERCEL_TOKEN`. Secret values never appear anywhere.
- No `${{ }}` inside a `run:` block in any generated workflow; actionlint clean.
- Migrations: forge projects use forge-ci's `_migration_log` ledger (`migrate.sh`), not `supabase db push`, in CI. Supabase-CLI timestamp filenames (`YYYYMMDDHHMMSS_name.sql`) satisfy forge-ci's `^\d{3,}[a-z]?_[a-z0-9_]+\.sql` pattern. Local dev keeps `supabase db reset`/`supabase test db`.
- Every task's gate is a literal command; `bash test/run.sh` is the final gate and must end `0 failed`.
- Merge queues are an organisation-only GitHub feature and rulesets on private repos need a paid plan; `NetNerd-Ventures` is on Team. Consumer repos must therefore live in `NetNerd-Ventures` before `pipeline-github.sh` runs — the transfer is a **precondition**, not an option (spec's "declining → per-repo secrets" is withdrawn for private personal repos; a public personal repo may still decline).
- Org-secret scoping (`PUT /orgs/{org}/actions/secrets/{name}/repositories/{repo_id}`) needs the `admin:org` token scope, which the current token lacks (`gist, project, read:org, repo, workflow`). `pipeline-github.sh` checks `gh auth status` for it and prints `gh auth refresh -h github.com -s admin:org` as the first human step when absent — it never fails silently on a fake-gh-only test.
- `pnpm verify` + `.forge/last-verify` stay the **local** gate (statusline, `forge_gates_fresh`, `adopt-audit.sh` rows, CLAUDE.md "Commands"). Only `/promote` preflight stops using it: there CI check-runs are the truth.
- `.forge/config.json` writes of non-string values (arrays/objects, e.g. `deviations[]`, `pipeline.vercel.projects`) go through a new `forge_config_set_json <root> <jq-path> <json>` in `forge/lib/config.sh` (Task 2), the JSON twin of `forge_config_set`.
- `pipeline.hasMigrations` (boolean, default `true`) is part of the schema and rendered into the gates caller as `has-migrations`; repos with no migrations dir (netnerd-revival) set it `false` and get no `migrate.yml` caller.
- Commit prefixes: `feat:`, `fix:`, `test:`, `docs:`, `chore:`. Version bump to plugin `1.2.0` happens in Task 9 only.

---

### Task 1: forge-ci v1.1.0 — pnpm support in `gates.yml`, ledger bootstrap in `migrate.yml`

**Files (in `~/Development/js/forge-ci`):**
- Modify: `.github/workflows/gates.yml` (typecheck + test jobs), `.github/workflows/migrate.yml` (bootstrap dispatch), `test/fixtures/consumer-*/.github/workflows/migrate.yml` (declare `workflow_dispatch`), `README.md` (gates + migrate tables, consumer prerequisites), `CHANGELOG.md`
- Modify: `test/test_hygiene.sh` (assert pnpm branch present)

**Interfaces:**
- Produces: `package-manager` input accepts `pnpm` in addition to `npm`/`bun`; install is `pnpm install --frozen-lockfile`; `pnpm/action-setup` pinned by SHA; setup-node cache `pnpm`. Tag `v1.1.0`, `v1` moved.

- [x] **Step 1: Verify the pin for `pnpm/action-setup`**

Run: `gh api repos/pnpm/action-setup/git/ref/tags/v4 -q '.object.sha,.object.type'` — if `type` is `tag`, dereference with `gh api repos/pnpm/action-setup/git/tags/<sha> -q .object.sha`. Record the commit SHA as `PNPM_SHA`.

- [x] **Step 2: Failing hygiene assertion**

Append to `test/test_hygiene.sh`:
```bash
assert_contains "$(cat .github/workflows/gates.yml)" "pnpm install --frozen-lockfile" "gates supports pnpm"
assert_contains "$(cat .github/workflows/gates.yml)" "uses: pnpm/action-setup@" "gates pins pnpm/action-setup"
```
Run: `bash test/run.sh | tail -1` — expected: `2 failed`.

- [x] **Step 3: Implement in both `typecheck` and `unit tests` jobs**

Replace the setup-node `cache:` expression with `cache: ${{ inputs.package-manager != 'bun' && inputs.package-manager || '' }}` (npm → `npm`, pnpm → `pnpm`, bun → `''`; note `'' || x` would always yield `x`, so the falsy value must be on the right). After the `oven-sh/setup-bun` step add:
```yaml
      - uses: pnpm/action-setup@PNPM_SHA # v4
        if: inputs.package-manager == 'pnpm'
        with:
          version: 10
```
and the pnpm step must come **before** setup-node when cache is `pnpm` (setup-node needs pnpm on PATH to compute the cache key) — so order: checkout, setup-bun (if bun), pnpm/action-setup (if pnpm), setup-node. In the Install step's `case`, add `pnpm) pnpm install --frozen-lockfile ;;`.

- [x] **Step 3b: Ledger bootstrap through `workflow_dispatch` in `migrate.yml`**

Today `workflow_dispatch` is a dry run by construction and there is no way to seed `_migration_log` on an adopted database without a human running `migrate.sh --bootstrap` with production credentials — which forge's guard rails block from a session. Add to `migrate.yml`:
```yaml
on:
  workflow_call:
    inputs:
      # …existing…
      bootstrap: { type: boolean, default: false }
```
and in the consumer-facing trigger contract (README + fixtures) `workflow_dispatch` with a `bootstrap` boolean input that the caller forwards as `bootstrap: ${{ inputs.bootstrap }}`. In the job: a new step **"Bootstrap ledger"** with `if: github.event_name == 'workflow_dispatch' && inputs.bootstrap`, env as the apply step, running `bash .forge-ci/scripts/migrate.sh "$TARGET" --bootstrap --yes --json`; the dry-run and apply steps get `&& !inputs.bootstrap` added to their `if:`; the "Verify ledger" step runs after bootstrap too (it should then pass with zero unapplied). The environment's deployment-branch policy still restricts which ref may dispatch. Add a `test/test_hygiene.sh` assertion that `migrate.yml` contains `--bootstrap --yes` and that both fixture `migrate.yml` callers declare `workflow_dispatch:` with `inputs.bootstrap`.

- [x] **Step 4: Docs**

README gates table `package-manager` row: `npm | pnpm | bun`; migrate table gains the `bootstrap` input and a "First run on an adopted database" paragraph (`gh workflow run migrate.yml -f bootstrap=true --ref <branch>` once per environment, by a human with repo write access). CHANGELOG: `## 1.1.0 — <today>` with `gates.yml: pnpm support (pnpm/action-setup pinned, frozen lockfile, pnpm cache)` and `migrate.yml: workflow_dispatch bootstrap=true seeds _migration_log via migrate.sh --bootstrap`.

- [x] **Step 5: Gate, commit, publish**

Run: `cd ~/Development/js/forge-ci && bash test/run.sh && actionlint .github/workflows/*.yml test/fixtures/*/.github/workflows/*.yml && shellcheck -x scripts/*.sh test/*.sh && echo GATE-OK`
Then: `git commit -am "feat(gates): pnpm support" && git push origin main && git tag -a v1.1.0 -m "forge-ci 1.1.0" && git tag -f v1 v1.1.0 && git push origin v1.1.0 v1 --force-with-lease` (push and tag prompt), then `gh run watch` until self-test is green; paste the run URL.

**Gate:** `cd ~/Development/js/forge-ci && bash test/run.sh && actionlint .github/workflows/gates.yml && gh api repos/NetNerd-Ventures/forge-ci/git/ref/tags/v1.1.0 -q .ref && echo GATE-OK`

---

### Task 2: `forge/lib/pipeline.sh` and the config schema

**Files:**
- Create: `forge/lib/pipeline.sh`, `test/test_pipeline.sh`
- Modify: `forge/templates/repo/.forge/config.json`, `forge/lib/config.sh` (`forge_config_validate`)

**Interfaces:**
- Produces (all `<root>` first):
  - `forge_pipeline_mode <root>` → prints `two-tier` or `single-tier`. Source of truth is `.pipeline.mode`; when empty, derived: `branches.integration == branches.production` → `single-tier`, else `two-tier`.
  - `forge_pipeline_validate <root>` → prints one `error: …` line per problem, returns 1 if any: mode/branches disagreement; `two-tier` with empty `supabase.staging`; `packageManager` not in `npm|pnpm|bun`; `vercel.projects` entries missing `name`/`id`/`paths` when `vercel.teamId` is set; `forgeCi` empty.
  - `forge_pipeline_get <root> <key>` → `.pipeline.<key>` via `forge_config_get`.
  - `forge_pipeline_contexts <root>` → prints the required-check contexts one per line (base six/five + `extraGates`).
  - `forge_pipeline_deploy_branches <root>` → prints the YAML flow list of unique push branches, e.g. `[staging, main]` or `[main]`.
  - `forge_pipeline_vercel_projects_json <root>` → compact JSON array string for the `vercel-projects` input (`[]` when none).

- [x] **Step 1: Template config**

`forge/templates/repo/.forge/config.json` becomes:
```json
{
  "project": "",
  "created": "",
  "forgeVersion": "1.2.0",
  "branches": { "integration": "staging", "production": "main" },
  "supabase": { "staging": "", "prod": "" },
  "vercel": { "project": "", "org": "" },
  "github": { "owner": "", "repo": "" },
  "provisioned": { "github": false, "supabase": false, "vercel": false },
  "pipeline": {
    "mode": "two-tier",
    "forgeCi": "v1",
    "reviewRequired": true,
    "packageManager": "pnpm",
    "migrationsDir": "supabase/migrations",
    "vercel": { "teamId": "", "projects": [] },
    "extraGates": []
  }
}
```

- [x] **Step 2: Failing tests — `test/test_pipeline.sh`**

```bash
# shellcheck shell=bash
. forge/lib/config.sh
. forge/lib/pipeline.sh

_mk() { # _mk <integration> <production> [mode]
  local d; d="$(mktemp -d)"; mkdir -p "$d/.forge"
  jq -n --arg i "$1" --arg p "$2" --arg m "${3:-}" '{
    project:"t", branches:{integration:$i, production:$p},
    supabase:{staging:"stg", prod:"prd"},
    pipeline:{mode:$m, forgeCi:"v1", reviewRequired:true, packageManager:"npm",
      migrationsDir:"supabase/migrations",
      vercel:{teamId:"team_1", projects:[{name:"web", id:"prj_1", paths:"src/,package.json"}]},
      extraGates:["build gates"]}}' > "$d/.forge/config.json"
  echo "$d"
}

R="$(_mk staging main)"
assert_eq "two-tier" "$(forge_pipeline_mode "$R")" "mode derived from distinct branches"
R2="$(_mk main main)"
assert_eq "single-tier" "$(forge_pipeline_mode "$R2")" "mode derived from equal branches"
R3="$(_mk staging main single-tier)"
assert_contains "$(forge_pipeline_validate "$R3" 2>&1)" "error: pipeline.mode single-tier but branches differ" "mode/branch mismatch is an error"
assert_eq "1" "$(forge_pipeline_validate "$R3" >/dev/null 2>&1; echo $?)" "validate returns 1 on error"
assert_eq "0" "$(forge_pipeline_validate "$R" >/dev/null 2>&1; echo $?)" "validate returns 0 on a good config"
assert_contains "$(forge_pipeline_contexts "$R")" "review / cross-model review" "two-tier requires the review context"
assert_contains "$(forge_pipeline_contexts "$R")" "build gates" "extra gates are contexts"
assert_eq "0" "$(forge_pipeline_contexts "$R2" | grep -c 'cross-model')" "single-tier has no review context"
assert_eq "5" "$(forge_pipeline_contexts "$R2" | grep -c 'gates / ')" "five gates contexts"
assert_eq "[staging, main]" "$(forge_pipeline_deploy_branches "$R")" "two-tier deploy branches"
assert_eq "[main]" "$(forge_pipeline_deploy_branches "$R2")" "single-tier deploy branches"
assert_eq '[{"name":"web","id":"prj_1","paths":"src/,package.json"}]' "$(forge_pipeline_vercel_projects_json "$R")" "vercel projects JSON"
assert_eq "npm" "$(forge_pipeline_get "$R" packageManager)" "pipeline_get reads a key"
jq '.pipeline.packageManager="yarn"' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_contains "$(forge_pipeline_validate "$R" 2>&1)" "error: pipeline.packageManager must be npm, pnpm or bun" "package manager validated"
jq '.supabase.staging=""' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_eq "0" "$(forge_pipeline_validate "$R" >/dev/null 2>&1; echo $?)" "empty supabase.staging is NOT a validate error (scaffold renders before provisioning)"
assert_contains "$(forge_pipeline_warnings "$R" 2>&1)" "warning: two-tier without supabase.staging" "but it is a warning"
jq '.pipeline.vercel.projects[0].paths="a/|b/"' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_contains "$(forge_pipeline_validate "$R" 2>&1)" "error: pipeline.vercel.projects fields must not contain | & or \\" "sed metacharacters rejected"
jq '.pipeline.hasMigrations=false' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_eq "false" "$(forge_pipeline_get "$R" hasMigrations)" "hasMigrations readable"
forge_config_set_json "$R" '.deviations' '[{"secrets":"per-repo"}]'
assert_eq "per-repo" "$(jq -r '.deviations[0].secrets' "$R/.forge/config.json")" "forge_config_set_json writes JSON values"
```
Run: `bash test/run.sh 2>&1 | tail -1` — expected: failures (library missing).

- [x] **Step 3: Implement `forge/lib/pipeline.sh`**

```bash
#!/usr/bin/env bash
# Pipeline-mode accessors over .forge/config.json. Pure reads; no git, no network.
# Requires lib/config.sh to be sourced first.

forge_pipeline_get() { forge_config_get "$1" ".pipeline.$2"; }

forge_pipeline_mode() {
  local root="$1" mode integration production
  mode="$(forge_pipeline_get "$root" mode)"
  if [ -n "$mode" ]; then printf '%s\n' "$mode"; return 0; fi
  integration="$(forge_config_get "$root" '.branches.integration')"
  production="$(forge_config_get "$root" '.branches.production')"
  [ -n "$production" ] || production=main
  [ -n "$integration" ] || integration="$production"
  if [ "$integration" = "$production" ]; then echo single-tier; else echo two-tier; fi
}

forge_pipeline_validate() {
  local root="$1" bad=0 mode integration production pm teamId n
  mode="$(forge_pipeline_mode "$root")"
  integration="$(forge_config_get "$root" '.branches.integration')"
  production="$(forge_config_get "$root" '.branches.production')"
  [ -n "$production" ] || production=main
  [ -n "$integration" ] || integration="$production"
  case "$mode" in
    two-tier)
      if [ "$integration" = "$production" ]; then echo "error: pipeline.mode two-tier but branches are equal ($production)"; bad=1; fi
      ;;
    single-tier)
      if [ "$integration" != "$production" ]; then echo "error: pipeline.mode single-tier but branches differ ($integration != $production)"; bad=1; fi ;;
    *) echo "error: pipeline.mode must be two-tier or single-tier (got '$mode')"; bad=1 ;;
  esac
  pm="$(forge_pipeline_get "$root" packageManager)"
  case "$pm" in npm|pnpm|bun) ;; *) echo "error: pipeline.packageManager must be npm, pnpm or bun (got '$pm')"; bad=1 ;; esac
  [ -n "$(forge_pipeline_get "$root" forgeCi)" ] || { echo "error: pipeline.forgeCi is empty"; bad=1; }
  teamId="$(forge_pipeline_get "$root" 'vercel.teamId')"
  if [ -n "$teamId" ]; then
    n="$(jq -r '[.pipeline.vercel.projects[]? | select((.name // "") == "" or (.id // "") == "" or (.paths // "") == "")] | length' "$root/.forge/config.json" 2>/dev/null || echo 0)"
    [ "${n:-0}" -eq 0 ] || { echo "error: every pipeline.vercel.projects entry needs name, id and paths"; bad=1; }
  fi
  # The renderer substitutes these with sed; | is its delimiter, & and \ are replacement metacharacters.
  n="$(jq -r '[.pipeline.vercel.projects[]? | (.name, .id, .paths) | select(test("[|&\\\\]"))] | length' "$root/.forge/config.json" 2>/dev/null || echo 0)"
  [ "${n:-0}" -eq 0 ] || { echo "error: pipeline.vercel.projects fields must not contain | & or \\"; bad=1; }
  return "$bad"
}

# Non-fatal advice; render-callers prints it, pipeline-github.sh turns the first one into an error.
forge_pipeline_warnings() {
  local root="$1"
  if [ "$(forge_pipeline_mode "$root")" = "two-tier" ] && [ -z "$(forge_config_get "$root" '.supabase.staging')" ]; then
    echo "warning: two-tier without supabase.staging — provision it before pipeline-github.sh"
  fi
  return 0
}

forge_pipeline_contexts() {
  local root="$1"
  printf '%s\n' "gates / typecheck" "gates / unit tests" "gates / migration drift" "gates / gitleaks" "gates / actionlint"
  [ "$(forge_pipeline_mode "$root")" = "two-tier" ] && printf '%s\n' "review / cross-model review"
  jq -r '.pipeline.extraGates[]? // empty' "$root/.forge/config.json" 2>/dev/null
  return 0
}

forge_pipeline_deploy_branches() {
  local root="$1" integration production
  integration="$(forge_config_get "$root" '.branches.integration')"
  production="$(forge_config_get "$root" '.branches.production')"
  [ -n "$production" ] || production=main
  if [ -z "$integration" ] || [ "$integration" = "$production" ]; then printf '[%s]\n' "$production"
  else printf '[%s, %s]\n' "$integration" "$production"; fi
}

forge_pipeline_vercel_projects_json() {
  jq -c '.pipeline.vercel.projects // []' "$1/.forge/config.json" 2>/dev/null || echo '[]'
}
```

- [x] **Step 3b: `forge_config_set_json` in `forge/lib/config.sh`**

Add beside `forge_config_set`, same atomic mktemp+mv and unparseable-file refusal, but `jq --argjson v "$value" "${path} = \$v"`; reject (return 1, message) when `$value` is not valid JSON (`jq -e . <<<"$value" >/dev/null`).

- [x] **Step 4: `forge_config_validate` becomes mode-aware**

In `forge/lib/config.sh`, `forge_config_validate`: require `supabase.staging` only when `forge_pipeline_mode` is `two-tier` (source `pipeline.sh` lazily: `[ "$(type -t forge_pipeline_mode)" = function ] || . "$(dirname "${BASH_SOURCE[0]}")/pipeline.sh"`). Add a `test/test_config.sh` assertion: a single-tier config with empty `supabase.staging` validates clean.

- [x] **Step 5: Gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && shellcheck -x forge/lib/pipeline.sh test/test_pipeline.sh && echo GATE-OK` → `0 failed`, `GATE-OK`.
`git add -A && git commit -m "feat: pipeline config schema and lib/pipeline.sh accessors"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && shellcheck -x forge/lib/pipeline.sh && echo GATE-OK`

---

### Task 3: caller templates and `render-callers.sh`

**Files:**
- Create: `forge/templates/callers/gates.yml`, `open-pr.yml`, `cross-model-review.yml`, `migrate.yml`, `deploy-status.yml`, `promote.yml`; `forge/scripts/render-callers.sh`; `test/test_callers.sh`
- Delete: `forge/templates/repo/.github/workflows/ci.yml`, `deploy-staging.yml`, `deploy-production.yml`
- Modify: `test/test_ci_templates.sh` (rewrite), `test/test_templates.sh` (remove assertions on the deleted files)

**Interfaces:**
- Produces: `render-callers.sh <root> [--force]` writes `.github/workflows/<name>.yml` for every caller the mode needs (`promote.yml` only in two-tier; `migrate.yml` only when `supabase.prod` is set; `deploy-status.yml` only when `pipeline.vercel.teamId` is set). Existing file identical → `unchanged`; different → `<name>.yml.forge-proposed` and `proposed` (unless `--force`, used by `scaffold.sh` on a fresh tree). Prints one `written|unchanged|proposed|skipped: <path>` line per caller; exits 1 if `forge_pipeline_validate` fails. Placeholders: `{{FORGE_CI}}`, `{{INTEGRATION}}`, `{{PRODUCTION}}`, `{{PKG}}`, `{{HAS_MIGRATIONS}}`, `{{MIGRATIONS_DIR}}`, `{{REVIEW_REQUIRED}}`, `{{AUTO_MERGE}}`, `{{DEPLOY_BRANCHES}}`, `{{VERCEL_TEAM}}`, `{{VERCEL_PROJECTS}}`. `migrate.yml` is written only when `supabase.prod` is set **and** `hasMigrations` is true. Warnings from `forge_pipeline_warnings` are printed, not fatal.

- [x] **Step 1: Templates** (derived from forge-ci `test/fixtures/consumer-two-tier`, placeholders in place of literals; job ids `gates`/`review` fixed)

`forge/templates/callers/gates.yml`:
```yaml
name: gates
on:
  push:
    branches: ['**', '!gh-readonly-queue/**']
  merge_group:
concurrency:
  group: gates-${{ github.ref }}
  cancel-in-progress: true
permissions:
  contents: read
jobs:
  gates:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/gates.yml@{{FORGE_CI}}
    with:
      forge-ci-ref: {{FORGE_CI}}
      package-manager: {{PKG}}
      typecheck-command: {{PKG}} run typecheck
      test-command: {{PKG}} run test
      has-migrations: {{HAS_MIGRATIONS}}
      migrations-dir: {{MIGRATIONS_DIR}}
```
`open-pr.yml`:
```yaml
name: open-pr
on:
  push:
    branches: ['**', '!gh-readonly-queue/**']
  pull_request:
    types: [ready_for_review]
permissions:
  contents: read
jobs:
  open-pr:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/open-pr.yml@{{FORGE_CI}}
    with:
      forge-ci-ref: {{FORGE_CI}}
      integration-branch: {{INTEGRATION}}
      production-branch: {{PRODUCTION}}
      auto-merge: {{AUTO_MERGE}}
      migrations-dir: {{MIGRATIONS_DIR}}
      pipeline-enabled: ${{ vars.PIPELINE_ENABLED == 'true' }}
    secrets:
      app-id: ${{ secrets.FORGE_CI_APP_ID }}
      app-private-key: ${{ secrets.FORGE_CI_APP_PRIVATE_KEY }}
```
`cross-model-review.yml`:
```yaml
name: cross-model-review
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review, labeled, unlabeled]
    branches: [{{INTEGRATION}}]
  merge_group:
permissions:
  contents: read
  pull-requests: write
jobs:
  review:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/cross-model-review.yml@{{FORGE_CI}}
    with:
      forge-ci-ref: {{FORGE_CI}}
      required: {{REVIEW_REQUIRED}}
    secrets:
      openai-api-key: ${{ secrets.FORGE_REVIEW_OPENAI_API_KEY }}
      xai-api-key: ${{ secrets.FORGE_REVIEW_XAI_API_KEY }}
      anthropic-api-key: ${{ secrets.FORGE_REVIEW_ANTHROPIC_API_KEY }}
```
`migrate.yml`:
```yaml
name: migrate
on:
  push:
    branches: {{DEPLOY_BRANCHES}}
  workflow_dispatch:
    inputs:
      bootstrap:
        description: Seed _migration_log with every existing migration file (first run on an adopted database)
        type: boolean
        default: false
permissions:
  contents: read
  issues: write
jobs:
  migrate:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/migrate.yml@{{FORGE_CI}}
    with:
      forge-ci-ref: {{FORGE_CI}}
      integration-branch: {{INTEGRATION}}
      production-branch: {{PRODUCTION}}
      migrations-dir: {{MIGRATIONS_DIR}}
      bootstrap: ${{ github.event_name == 'workflow_dispatch' && inputs.bootstrap || false }}
    secrets: inherit
```
`deploy-status.yml`:
```yaml
name: deploy-status
on:
  push:
    branches: {{DEPLOY_BRANCHES}}
permissions:
  contents: read
  issues: write
jobs:
  status:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/deploy-status.yml@{{FORGE_CI}}
    with:
      forge-ci-ref: {{FORGE_CI}}
      integration-branch: {{INTEGRATION}}
      production-branch: {{PRODUCTION}}
      vercel-team-id: {{VERCEL_TEAM}}
      vercel-projects: '{{VERCEL_PROJECTS}}'
    secrets:
      vercel-token: ${{ secrets.VERCEL_TOKEN }}
```
`promote.yml`:
```yaml
name: promote
on:
  push:
    branches: [{{INTEGRATION}}]
permissions:
  contents: read
jobs:
  promote:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/promote.yml@{{FORGE_CI}}
    with:
      forge-ci-ref: {{FORGE_CI}}
      integration-branch: {{INTEGRATION}}
      production-branch: {{PRODUCTION}}
      migrations-dir: {{MIGRATIONS_DIR}}
      pr-title: Promote {{INTEGRATION}} to {{PRODUCTION}}
    secrets:
      app-id: ${{ secrets.FORGE_CI_APP_ID }}
      app-private-key: ${{ secrets.FORGE_CI_APP_PRIVATE_KEY }}
```

- [x] **Step 2: Failing tests — `test/test_callers.sh`**

```bash
# shellcheck shell=bash
. forge/lib/config.sh
. forge/lib/pipeline.sh
RC=forge/scripts/render-callers.sh

_cfg() { # _cfg <dir> <integration> <production> <prod-supabase> <teamId>
  mkdir -p "$1/.forge"
  jq -n --arg i "$2" --arg p "$3" --arg s "$4" --arg t "$5" '{
    project:"t", branches:{integration:$i, production:$p}, supabase:{staging:"stg", prod:$s},
    pipeline:{mode:"", forgeCi:"v1", reviewRequired:($i != $p), packageManager:"pnpm",
      migrationsDir:"supabase/migrations",
      vercel:{teamId:$t, projects:(if $t == "" then [] else [{name:"web", id:"prj_1", paths:"src/,package.json"}] end)},
      extraGates:[]}}' > "$1/.forge/config.json"
}

T="$(mktemp -d)"; _cfg "$T" staging main prd team_1
out="$(bash "$RC" "$T")"
for f in gates open-pr cross-model-review migrate deploy-status promote; do
  assert_eq "1" "$([ -f "$T/.github/workflows/$f.yml" ] && echo 1 || echo 0)" "two-tier writes $f.yml"
done
assert_contains "$(cat "$T/.github/workflows/gates.yml")" "package-manager: pnpm" "pkg manager substituted"
assert_contains "$(cat "$T/.github/workflows/gates.yml")" "typecheck-command: pnpm run typecheck" "commands use the package manager"
assert_contains "$(cat "$T/.github/workflows/gates.yml")" "has-migrations: true" "has-migrations rendered"
assert_contains "$(cat "$T/.github/workflows/migrate.yml")" "workflow_dispatch:" "migrate caller declares the bootstrap dispatch"
assert_contains "$(cat "$T/.github/workflows/open-pr.yml")" "auto-merge: true" "two-tier auto-merge on"
assert_contains "$(cat "$T/.github/workflows/cross-model-review.yml")" "required: true" "two-tier review required"
assert_contains "$(cat "$T/.github/workflows/migrate.yml")" "branches: [staging, main]" "deploy branches list"
assert_contains "$(cat "$T/.github/workflows/deploy-status.yml")" 'vercel-projects: '"'"'[{"name":"web","id":"prj_1","paths":"src/,package.json"}]'"'" "vercel projects JSON inlined"
assert_eq "0" "$(grep -rc '{{' "$T/.github/workflows" | awk -F: '{s+=$2} END{print s+0}')" "no placeholders remain"
assert_eq "0" "$(actionlint "$T"/.github/workflows/*.yml >/dev/null 2>&1; echo $?)" "two-tier callers pass actionlint"

S="$(mktemp -d)"; _cfg "$S" main main prd ""
bash "$RC" "$S" >/dev/null
assert_eq "0" "$([ -f "$S/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "single-tier has no promote caller"
assert_eq "0" "$([ -f "$S/.github/workflows/deploy-status.yml" ] && echo 1 || echo 0)" "no vercel team -> no deploy-status caller"
assert_contains "$(cat "$S/.github/workflows/open-pr.yml")" "auto-merge: false" "single-tier auto-merge off"
assert_contains "$(cat "$S/.github/workflows/cross-model-review.yml")" "required: false" "single-tier review advisory"
assert_contains "$(cat "$S/.github/workflows/migrate.yml")" "branches: [main]" "single-tier deploy branches"
assert_eq "0" "$(actionlint "$S"/.github/workflows/*.yml >/dev/null 2>&1; echo $?)" "single-tier callers pass actionlint"

# never overwrite: a differing existing file lands as .forge-proposed
echo "name: mine" > "$S/.github/workflows/gates.yml"
out="$(bash "$RC" "$S")"
assert_contains "$out" "proposed: .github/workflows/gates.yml" "conflict is reported as proposed"
assert_eq "name: mine" "$(cat "$S/.github/workflows/gates.yml")" "existing file untouched"
assert_eq "1" "$([ -f "$S/.github/workflows/gates.yml.forge-proposed" ] && echo 1 || echo 0)" "proposal written"
assert_contains "$out" "unchanged: .github/workflows/open-pr.yml" "identical file reported unchanged"
bash "$RC" "$S" --force >/dev/null
assert_contains "$(cat "$S/.github/workflows/gates.yml")" "forge-ci" "--force overwrites"

N="$(mktemp -d)"; _cfg "$N" main main "" ""
bash "$RC" "$N" >/dev/null
assert_eq "0" "$([ -f "$N/.github/workflows/migrate.yml" ] && echo 1 || echo 0)" "no supabase.prod -> no migrate caller"
H="$(mktemp -d)"; _cfg "$H" main main prd ""; jq '.pipeline.hasMigrations=false' "$H/.forge/config.json" > "$H/x" && mv "$H/x" "$H/.forge/config.json"
bash "$RC" "$H" >/dev/null
assert_eq "0" "$([ -f "$H/.github/workflows/migrate.yml" ] && echo 1 || echo 0)" "hasMigrations=false -> no migrate caller"
assert_contains "$(cat "$H/.github/workflows/gates.yml")" "has-migrations: false" "hasMigrations=false rendered into gates"

B="$(mktemp -d)"; _cfg "$B" staging main prd ""; jq '.pipeline.mode="single-tier"' "$B/.forge/config.json" > "$B/x" && mv "$B/x" "$B/.forge/config.json"
assert_eq "1" "$(bash "$RC" "$B" >/dev/null 2>&1; echo $?)" "invalid config exits 1"
```
Run: `bash test/run.sh 2>&1 | tail -1` — expected: failures.

- [x] **Step 3: Implement `forge/scripts/render-callers.sh`**

```bash
#!/usr/bin/env bash
# Renders the forge-ci caller workflows for a project from .forge/config.json.
# Never overwrites a differing file unless --force: it writes <file>.forge-proposed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
. "$FORGE_ROOT/lib/config.sh"
. "$FORGE_ROOT/lib/pipeline.sh"

ROOT="${1:-}"; FORCE="${2:-}"
[ -n "$ROOT" ] && [ -f "$ROOT/.forge/config.json" ] || { echo "not a forge project: ${ROOT:-<none>}" >&2; exit 1; }
ROOT="$(cd "$ROOT" && pwd)"
if ! forge_pipeline_validate "$ROOT"; then echo "fix .forge/config.json first" >&2; exit 1; fi

MODE="$(forge_pipeline_mode "$ROOT")"
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"
FORGE_CI="$(forge_pipeline_get "$ROOT" forgeCi)"
PKG="$(forge_pipeline_get "$ROOT" packageManager)"
MIGRATIONS_DIR="$(forge_pipeline_get "$ROOT" migrationsDir)"; [ -n "$MIGRATIONS_DIR" ] || MIGRATIONS_DIR=supabase/migrations
HAS_MIGRATIONS="$(forge_pipeline_get "$ROOT" hasMigrations)"; [ "$HAS_MIGRATIONS" = "false" ] || HAS_MIGRATIONS=true
forge_pipeline_warnings "$ROOT"
REVIEW_REQUIRED="$(forge_pipeline_get "$ROOT" reviewRequired)"; [ "$REVIEW_REQUIRED" = "true" ] || REVIEW_REQUIRED=false
AUTO_MERGE=true; [ "$MODE" = "two-tier" ] || AUTO_MERGE=false
DEPLOY_BRANCHES="$(forge_pipeline_deploy_branches "$ROOT")"
VERCEL_TEAM="$(forge_pipeline_get "$ROOT" 'vercel.teamId')"
VERCEL_PROJECTS="$(forge_pipeline_vercel_projects_json "$ROOT")"
SUPABASE_PROD="$(forge_config_get "$ROOT" '.supabase.prod')"

wanted="gates open-pr cross-model-review"
[ -n "$SUPABASE_PROD" ] && [ "$HAS_MIGRATIONS" = "true" ] && wanted="$wanted migrate"
[ -n "$VERCEL_TEAM" ] && wanted="$wanted deploy-status"
[ "$MODE" = "two-tier" ] && wanted="$wanted promote"

mkdir -p "$ROOT/.github/workflows"
render() {
  sed -e "s|{{FORGE_CI}}|$FORGE_CI|g" -e "s|{{INTEGRATION}}|$INTEGRATION|g" -e "s|{{PRODUCTION}}|$PRODUCTION|g" \
      -e "s|{{PKG}}|$PKG|g" -e "s|{{HAS_MIGRATIONS}}|$HAS_MIGRATIONS|g" -e "s|{{MIGRATIONS_DIR}}|$MIGRATIONS_DIR|g" -e "s|{{REVIEW_REQUIRED}}|$REVIEW_REQUIRED|g" \
      -e "s|{{AUTO_MERGE}}|$AUTO_MERGE|g" -e "s|{{DEPLOY_BRANCHES}}|$DEPLOY_BRANCHES|g" -e "s|{{VERCEL_TEAM}}|$VERCEL_TEAM|g" \
      -e "s|{{VERCEL_PROJECTS}}|$VERCEL_PROJECTS|g" "$FORGE_ROOT/templates/callers/$1.yml"
}
for name in $wanted; do
  rel=".github/workflows/$name.yml"; dest="$ROOT/$rel"; tmp="$(mktemp)"
  render "$name" > "$tmp"
  if [ ! -f "$dest" ] || [ "$FORCE" = "--force" ]; then mv "$tmp" "$dest"; echo "written: $rel"
  elif cmp -s "$tmp" "$dest"; then rm -f "$tmp"; echo "unchanged: $rel"
  else mv "$tmp" "$dest.forge-proposed"; echo "proposed: $rel"; fi
done
for name in promote deploy-status migrate; do
  case " $wanted " in *" $name "*) ;; *) echo "skipped: .github/workflows/$name.yml (not needed in this configuration)" ;; esac
done
```
`chmod +x forge/scripts/render-callers.sh`. `sed` delimiter `|` and replacement metacharacters `&`/`\\` are safe because Task 2's `forge_pipeline_validate` rejects them in every `vercel.projects` field; add a `test_callers.sh` line asserting a `paths` value containing `&` makes `render-callers.sh` exit 1.

- [x] **Step 4: Delete the old templates and fix their tests**

`git rm forge/templates/repo/.github/workflows/{ci,deploy-staging,deploy-production}.yml`. Rewrite `test/test_ci_templates.sh` to assert the six caller templates exist, contain `NetNerd-Ventures/forge-ci/.github/workflows/<name>.yml@{{FORGE_CI}}`, have job id `gates` / `review` where relevant, and that `migrate.yml` uses `secrets: inherit`. Remove any `test/test_templates.sh` assertion that named the deleted files.

- [x] **Step 5: Gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && shellcheck -x forge/scripts/render-callers.sh test/test_callers.sh && echo GATE-OK`
`git add -A && git commit -m "feat: render forge-ci caller workflows from .forge/config.json; drop the old ci/deploy templates"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && [ ! -f forge/templates/repo/.github/workflows/ci.yml ] && echo GATE-OK`

---

### Task 4: repo templates — PR template, runbooks, CLAUDE.md, settings; `scaffold.sh` wires them

**Files:**
- Create: `forge/templates/repo/.github/pull_request_template.md`, `forge/templates/runbooks/developer-workflow.two-tier.md`, `forge/templates/runbooks/developer-workflow.single-tier.md`
- Modify: `forge/templates/repo/CLAUDE.md` (sections `## Branches`, `## Environments`, `## Never`), `forge/templates/repo/docs/runbooks/promote-to-production.md`, `forge/templates/repo/.claude/settings.json`, `forge/scripts/scaffold.sh`, `test/test_scaffold.sh`, `test/test_docs.sh`

**Interfaces:**
- Produces: `scaffold.sh` calls `render-callers.sh <dir> --force` after config is set, copies the runbook for the mode to `docs/runbooks/developer-workflow.md`, and `pull_request_template.md` lands via the template overlay. `.claude/settings.json` denies add `Bash(gh pr create*)`, `Bash(gh pr merge*)`, `Bash(supabase db push*)`.

- [x] **Step 1: PR template**

`forge/templates/repo/.github/pull_request_template.md`:
```markdown
## What

<!-- one paragraph: what changes and why -->

## Migrations

<!-- migrations: this section is regenerated by open-pr.yml from the files changed under the migrations dir -->

## QA

- [ ] Verified on the integration deployment
```
(The `<!-- migrations:` marker is what forge-ci's `open-pr.yml` looks for — check `grep -n "marker=" ` in forge-ci's `open-pr.yml` and match it exactly.)

- [x] **Step 2: Runbooks**

`developer-workflow.two-tier.md`: the LolliForce runbook's §2–§6 (`git -C ~/Development/js/lolliforce/platform show andy/pipeline:docs/runbooks/developer-workflow.md`) with product names, people and port numbers removed, branch names as `{{INTEGRATION}}`/`{{PRODUCTION}}`, and commands as `{{PKG}} …`. Sections: pipeline at a glance (the ASCII flow), daily loop (branch from `origin/{{INTEGRATION}}`, local checks, push, watch the checks, merge + QA), migrations (never by hand; `migrate.sh` ledger; `--dry-run` locally), the promote PR (one approval, never auto-merge), what to do when a check is red (`review-override` label rules, "PR too large" = split).
`developer-workflow.single-tier.md`: same, minus the promote section; "the PR into `{{PRODUCTION}}` is the approval; review is advisory."
`scaffold.sh` substitutes `{{INTEGRATION}}`, `{{PRODUCTION}}`, `{{PKG}}` in the copied runbook (extend the existing `sed` placeholder loop with these three, sourced from config).

- [x] **Step 3: CLAUDE.md template**

Replace `## Branches` and `## Environments` bodies with the mode-neutral text:
```markdown
## Branches
Feature branches (`<you>/<topic>`) branch from `origin/{{INTEGRATION}}`. Pushing opens the PR; the pipeline merges it through the merge queue when the gates are green. Nobody pushes to `{{INTEGRATION}}` or `{{PRODUCTION}}`. The full loop: `docs/runbooks/developer-workflow.md`.

## Environments
| Tier | Branch | DB | Migrations |
|---|---|---|---|
| local | feature | `supabase start` | `supabase db reset` |
| integration | `{{INTEGRATION}}` | Supabase `{{PROJECT}}-staging` (two-tier only) | `migrate.yml` on merge |
| production | `{{PRODUCTION}}` | Supabase `{{PROJECT}}-prod` | `migrate.yml` on merge, after the promote PR is approved |
```
Under `## Never` add: `- open or merge PRs by hand (`gh pr create` / `gh pr merge`): the pipeline opens them and humans merge in the GitHub UI` and `- apply migrations to a remote database from this machine; CI's migrate job is the only writer of the ledger`.
Rewrite `docs/runbooks/promote-to-production.md` around the standing promote PR: what refreshes it, who approves, what `migrate.yml` does after the merge, rollback = revert commit + forward migration (never delete ledger rows by hand).

- [x] **Step 4: settings denies + scaffold wiring + tests**

Append to `.permissions.deny` in the template settings: `"Bash(gh pr create*)"`, `"Bash(gh pr merge*)"`, `"Bash(supabase db push*)"`.
In `scaffold.sh`, after `forge_config_set … '.github.repo'`: `forge_config_set "$TARGET" '.pipeline.packageManager' pnpm` then `bash "$HERE/render-callers.sh" "$TARGET" --force` and the runbook copy per `forge_pipeline_mode`. Add to `test/test_scaffold.sh`:
```bash
assert_eq "1" "$([ -f "$FIX/.github/workflows/gates.yml" ] && echo 1 || echo 0)" "scaffold renders the gates caller"
assert_eq "1" "$([ -f "$FIX/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "scaffold default is two-tier (promote caller present)"
assert_eq "0" "$([ -f "$FIX/.github/workflows/ci.yml" ] && echo 1 || echo 0)" "old ci.yml template is gone"
assert_eq "1" "$([ -f "$FIX/.github/pull_request_template.md" ] && echo 1 || echo 0)" "PR template overlaid"
assert_contains "$(cat "$FIX/docs/runbooks/developer-workflow.md")" "origin/staging" "runbook rendered for two-tier"
assert_contains "$(jq -c '.permissions.deny' "$FIX/.claude/settings.json")" "gh pr create" "settings deny gh pr create"
```
`test/test_docs.sh`: assert the CLAUDE.md template no longer mentions `deploy-production.yml` and does mention `developer-workflow.md`. `scaffold.sh`'s closing `SUMMARY` heredoc lists the rendered callers instead of `ci, deploy-staging, deploy-production`. `.claude/rules/supabase.md` and the CLAUDE.md `## Never` line that say migrations run "behind the GitHub `production` environment approval" now say "through `migrate.yml` after the promote PR is approved" (the environment is `production-db` and has no reviewers).

- [x] **Step 5: Gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && ! grep -rn 'deploy-production.yml\|deploy-staging.yml' forge/templates && echo GATE-OK` (skills and agents still name the old workflows until Task 8 rewrites them; Task 9's gate covers the whole tree).
`git add -A && git commit -m "feat: PR template, mode runbooks, CLAUDE.md and settings for the pipeline; scaffold renders callers"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && ! grep -rqn 'deploy-production.yml' forge/templates && echo GATE-OK`

---

### Task 5: guard rules — never by hand

**Files:**
- Modify: `forge/lib/guardrules.sh`, `forge/hooks/scripts/guard.sh`, `forge/hooks/hooks.json` (PreToolUse matcher), `test/test_guard.sh`, `test/test_hooks_json.sh`

**Interfaces:**
- Produces: `forge_guard_check` blocks, for `Bash`: `gh pr create …` (message: the pipeline opens PRs on push), `gh pr merge …` (humans merge in the UI), `supabase db push …` (any target: migrations go through `migrate.yml`), `migrate.sh production` unless the command also contains `--dry-run`, `gh api … /rulesets …` with `-X DELETE`. For MCP tools whose name matches `mcp__*Supabase__apply_migration` or `mcp__*Supabase__execute_sql`: blocked when the payload (the JSON input) names the production ref (`guard.sh` passes `tool_input` as the payload for `mcp__*` tools). Near-misses that must pass: `gh pr list`, `gh pr view`, `gh pr checks`, `git commit -m "gh pr create is banned"`, `supabase db reset`, `supabase db diff`, `migrate.sh staging --dry-run`, `migrate.sh production --dry-run`.

- [x] **Step 1: Failing tests** — in `test/test_guard.sh` (it already sources `guardrules.sh` and has a `deny` helper; use its real helper names). Two existing assertions contradict the new rule and are rewritten, not appended: line 27 (`supabase db push --project-ref <non-prod>` allowed) becomes `assert_eq "1" … "supabase db push is blocked even for a non-prod ref"` and line 44 (`supabase db push` with an unset prod ref allowed) becomes blocked too — ledger this behaviour change. In `test/test_hooks_json.sh:21` the pinned matcher becomes `Bash|Write|Edit|Read|mcp__.*`. Then append:
```bash
assert_eq "1" "$(forge_guard_check Bash 'gh pr create --base staging' prd feat main,staging staging >/dev/null; echo $?)" "gh pr create blocked"
assert_eq "1" "$(forge_guard_check Bash 'gh pr merge 12 --merge' prd feat main,staging staging >/dev/null; echo $?)" "gh pr merge blocked"
assert_eq "0" "$(forge_guard_check Bash 'gh pr list --state open' prd feat main,staging staging >/dev/null; echo $?)" "gh pr list allowed"
assert_eq "0" "$(forge_guard_check Bash 'git commit -m "gh pr create is banned"' prd feat main,staging staging >/dev/null; echo $?)" "commit message mentioning gh pr create allowed"
assert_eq "0" "$(forge_guard_check Bash "git commit -m 'never gh pr create here'" prd feat main,staging staging >/dev/null; echo $?)" "single-quoted commit message allowed (the verb is inside quotes)"
assert_eq "1" "$(forge_guard_check Bash 'supabase db push --linked' prd feat main,staging staging >/dev/null; echo $?)" "supabase db push blocked"
assert_eq "0" "$(forge_guard_check Bash 'supabase db reset' prd feat main,staging staging >/dev/null; echo $?)" "supabase db reset allowed"
assert_eq "1" "$(forge_guard_check Bash 'bash scripts/migrate.sh production --yes' prd feat main,staging staging >/dev/null; echo $?)" "migrate.sh production blocked"
assert_eq "0" "$(forge_guard_check Bash './scripts/migrate.sh production --dry-run' prd feat main,staging staging >/dev/null; echo $?)" "migrate.sh production --dry-run allowed"
assert_eq "0" "$(forge_guard_check Bash 'bash .forge-ci/scripts/migrate.sh staging' prd feat main,staging staging >/dev/null; echo $?)" "migrate.sh staging allowed"
assert_eq "1" "$(forge_guard_check mcp__claude_ai_Supabase__apply_migration '{"project_id":"prd","query":"select 1"}' prd feat main,staging staging >/dev/null; echo $?)" "MCP apply_migration on prod blocked"
assert_eq "0" "$(forge_guard_check mcp__claude_ai_Supabase__apply_migration '{"project_id":"stg","query":"select 1"}' prd feat main,staging staging >/dev/null; echo $?)" "MCP apply_migration on staging allowed"
assert_eq "1" "$(forge_guard_check Bash 'gh api -X DELETE repos/o/r/rulesets/42' prd feat main,staging staging >/dev/null; echo $?)" "ruleset deletion blocked"
```
Run: `bash test/run.sh 2>&1 | tail -1` — expected failures.

- [x] **Step 2: Implement**

In `forge_guard_check`, inside `Bash)` after rule 4, add rules 5–8 using a helper `_forge_is_gh_pr_verb <payload> <verb>` = `grep -qE "(^|[;&|[:space:]])gh[[:space:]]+pr[[:space:]]+$2([[:space:]]|$)"`, and `_forge_has_word <payload> <regex>` for `supabase[[:space:]]+db[[:space:]]+push`, `migrate\.sh[[:space:]]+production`, `--dry-run`, and `gh[[:space:]]+api.*-X[[:space:]]+DELETE.*rulesets`. Messages: `"The pipeline opens the PR when you push the branch (open-pr.yml). Do not gh pr create."`, `"Merging happens in the GitHub UI after the required checks and approval. Do not gh pr merge."`, `"Migrations reach every remote database through migrate.yml on merge. supabase db push is never run from a session."`, `"migrate.sh production applies to production. Only CI runs it; use --dry-run here."`, `"Rulesets are managed by forge (scripts/rulesets.sh). Deleting one removes the merge gate."`. Add a `mcp__*Supabase__apply_migration | mcp__*Supabase__execute_sql)` case: block when `[ -n "$prod" ]` and payload contains `"$prod"`; message as rule 1. In `guard.sh`, extend the tool `case` so `mcp__*` tools set `payload` to the compact JSON of `tool_input` (`jq -c .tool_input`), and in `forge/hooks/hooks.json` change the PreToolUse `matcher` from `Bash|Write|Edit|Read` to `Bash|Write|Edit|Read|mcp__.*` — without that the hook never sees MCP calls. For the quoted-message near-miss: `_forge_is_gh_pr_verb` strips single- and double-quoted substrings first (`sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g"`) before matching, so a verb inside a commit message never counts.

- [x] **Step 3: Gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && shellcheck -x forge/lib/guardrules.sh forge/hooks/scripts/guard.sh && echo GATE-OK`
`git add -A && git commit -m "feat(guard): block gh pr create/merge, supabase db push, migrate.sh production and MCP writes to prod"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && shellcheck -x forge/lib/guardrules.sh && echo GATE-OK`

---

### Task 6: `scripts/rulesets.sh` — apply and check rulesets through forge-ci

**Files:**
- Create: `forge/scripts/rulesets.sh`, `test/test_rulesets.sh`, `test/fixtures/fake-gh/gh` (extend if a fake gh exists already in `test/`; check `grep -rl 'fake' test/`)

**Interfaces:**
- Produces: `rulesets.sh <root> [--dry-run | --check]`. Fetches `scripts/apply-rulesets.sh`, `rulesets/integration.json`, `rulesets/production.json` from `NetNerd-Ventures/forge-ci` at `pipeline.forgeCi` into `${XDG_CACHE_HOME:-$HOME/.cache}/forge-ci/<sha>/` where `<sha>` is the tag resolved with `gh api repos/NetNerd-Ventures/forge-ci/git/ref/tags/<tag> -q .object.sha` (dereferencing annotated tags) — so a moved `v1` refreshes; files are fetched with `gh api repos/NetNerd-Ventures/forge-ci/contents/<path>?ref=<sha> -q .content | base64 -d` into `scripts/` and `rulesets/` subpaths (the script resolves templates as `$HERE/../rulesets`); skipped when the sha dir is complete, then runs `apply-rulesets.sh --repo <owner/repo> --mode <mode> --integration <i> --production <p> [--extra-gate …]… [--dry-run]`. `--check`: renders with `--dry-run`, fetches the live rulesets (`gh api repos/<o>/<r>/rulesets/<id>` for each `forge-ci: <branch>` name), compares the set of required contexts and the `pull_request` parameters with `jq -S`, prints `ok: ruleset forge-ci: <branch>` or `DRIFT: …` with a unified diff, exits 1 on drift or a missing ruleset. Never deletes.

- [x] **Step 1: Failing tests** with a fake `gh` on PATH that answers `api repos/NetNerd-Ventures/forge-ci/contents/…` with base64 of a tiny stub `apply-rulesets.sh` (which echoes its args and, in `--dry-run`, prints a fixed JSON), and `api repos/o/r/rulesets*` with canned JSON; assert: the tag is resolved to a sha on every run and fetch happens once per sha (second run makes no `contents` calls; a changed sha refetches), args passed include `--mode single-tier --integration main --production main --extra-gate "build gates"`, `--check` reports `ok:` when live matches and `DRIFT:` (exit 1) when a context is missing.

- [x] **Step 2: Implement** per the interface; `set -uo pipefail`; all `gh` calls go through a `_gh()` wrapper so the fake can log them.

- [x] **Step 3: Gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && shellcheck -x forge/scripts/rulesets.sh && echo GATE-OK`
`git add -A && git commit -m "feat: rulesets.sh applies and checks forge-ci rulesets at the pinned tag"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && shellcheck -x forge/scripts/rulesets.sh && echo GATE-OK`

---

### Task 7: GitHub provisioning for the pipeline

**Files:**
- Modify: `forge/scripts/provision-github.sh`, `forge/scripts/provision-supabase.sh`, `forge/scripts/provision-vercel.sh`, `test/test_provision.sh`
- Create: `forge/scripts/pipeline-github.sh`, `forge/scripts/transfer-repo.sh`

**Interfaces:**
- Produces: `pipeline-github.sh <root> [--dry-run]` — idempotent, every action printed before it runs:
  1. `gh repo edit <o/r> --enable-auto-merge --delete-branch-on-merge`;
  2. environments: `production-db` always; `staging-db` in two-tier (`gh api -X PUT repos/<o/r>/environments/<name>`), with a deployment-branch policy restricting each to its branch;
  3. `gh variable set PIPELINE_ENABLED --body false` if absent (the human flips it to `true` after the rulesets are on — mirrors the LolliForce plan's Task 10);
  4. org-secret scoping: requires the repo to be in `NetNerd-Ventures` (Global Constraints: merge queue is org-only) — if `github.owner` differs, print `transfer-repo.sh` as the next step and exit 1 unless the repo is public (then per-repo `gh secret set <S> -R <o/r>` fallback + `forge_config_set_json … '.deviations' …` appending `{"secrets":"per-repo"}`). Check the token scope first: `gh api -H 'Accept: application/vnd.github+json' orgs/NetNerd-Ventures/actions/secrets` returning 403 → print `needs admin:org: gh auth refresh -h github.com -s admin:org` and stop before any write. With the scope: for each of the five `FORGE_*` org secrets `gh api -X PUT orgs/NetNerd-Ventures/actions/secrets/<S>/repositories/<repo_id>` (repo id from `gh api repos/<o/r> -q .id`);
  5. `rulesets.sh <root>` (Task 6);
  6. prints what still needs a human: install the `FORGE_CI_APP` on the repo (UI), add `DATABASE_URL` to each environment, `VERCEL_TOKEN`, then `gh variable set PIPELINE_ENABLED --body true`.
  `transfer-repo.sh <root> <new-owner>` — prints the consequences (redirects, secrets, App installs), requires the literal word `yes` on stdin unless `--yes`, runs `gh api -X POST repos/<o/r>/transfer -f new_owner=<new-owner>`, updates `.github.owner` in config, and rewrites `origin`.
  `provision-github.sh` replaces its `branches/main/protection` PUT and the `environments/production` PUT with a call to `pipeline-github.sh` (branch protection is now rulesets), and creates the `staging` branch (its line 47) only when `forge_pipeline_mode` is `two-tier`.
  `provision-supabase.sh`: stop writing the `SUPABASE_*_REF` / `*_DB_PASSWORD` / `SUPABASE_ACCESS_TOKEN` repo secrets (only the deleted `deploy-*.yml` read them); instead, while it holds the generated password, write `DATABASE_URL` (pooler URL) into the matching environment: `gh secret set DATABASE_URL --env production-db -R <o/r> --body <url>` and `--env staging-db` in two-tier — after `pipeline-github.sh` has created the environments (so `forge-init` ordering must run supabase after github, as today). Never print the value.
  `provision-vercel.sh`: write `pipeline.vercel.teamId` (`vercel teams ls` / `.vercel/project.json` `orgId`) and `pipeline.vercel.projects[0] = {name: <project>, id: <projectId from .vercel/project.json>, paths: "src/,package.json"}` via `forge_config_set_json`, then re-run `render-callers.sh <root> --force` so `deploy-status.yml` appears. `provision-supabase.sh` likewise re-runs `render-callers.sh --force` after setting `supabase.prod` so `migrate.yml` appears.

- [x] **Step 1: Failing tests** in `test/test_provision.sh` with the fake `gh` from Task 6 logging calls: dry-run prints every intended `gh` command and makes none; two-tier creates both environments, single-tier only `production-db`; `NetNerd-Ventures` owner scopes five secrets when the fake `gh` answers 200 to the org-secrets probe, and stops with the `admin:org` message when it answers 403; a private repo under another owner exits 1 naming `transfer-repo.sh`; a public repo under another owner prints five `gh secret set` fallback lines and writes the deviation via `forge_config_set_json`; single-tier `provision-github.sh` creates no `staging` branch; `provision-supabase.sh` (dry-run) prints `gh secret set DATABASE_URL --env production-db` without the value and no `SUPABASE_*_REF` lines; `provision-vercel.sh` (dry-run) writes `pipeline.vercel.projects[0].id`; `transfer-repo.sh` without `--yes` and with `no` on stdin exits 1 and calls nothing.
- [x] **Step 2: Implement** the two scripts and the `provision-github.sh` change.
- [x] **Step 3: Gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && shellcheck -x forge/scripts/pipeline-github.sh forge/scripts/transfer-repo.sh forge/scripts/provision-*.sh && echo GATE-OK`
`git add -A && git commit -m "feat: provision environments, PIPELINE_ENABLED, org-secret scoping and rulesets; repo transfer helper"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && shellcheck -x forge/scripts/pipeline-github.sh forge/scripts/transfer-repo.sh && echo GATE-OK`

---

### Task 8: `/promote`, preflight and `deploy-verifier` against the standing PR

**Files:**
- Modify: `forge/scripts/promote-preflight.sh`, `forge/skills/promote/SKILL.md`, `forge/commands/promote.md`, `forge/agents/deploy-verifier.md`, `forge/agents/supabase-guardian.md`, `forge/scripts/deploy-facts.sh`, `forge/skills/forge-init/SKILL.md` (line 106), `forge/templates/repo/.claude/rules/supabase.md`, `test/test_promote.sh`, `test/test_deploy_facts.sh`

**Interfaces:**
- Produces: `promote-preflight.sh <root>`:
  - single-tier → prints `promote is not a step in single-tier mode: the PR into <production> is the approval` and exits 2 (the skill stops there).
  - two-tier checks become: (1) on the integration branch, (2) clean tree, (3) not behind origin, (4) **gates green on `origin/<integration>` tip** — `gh api repos/<o/r>/commits/<sha>/check-runs` must contain every context from `forge_pipeline_contexts` with `conclusion == success` (replaces the old "CI green" run-list check and the local `.forge/last-verify` freshness check, which no longer gates anything), (5) `rulesets.sh <root> --check` passes, (6) no plan with unticked tasks, (7) the standing promote PR exists (`gh pr list --head <i> --base <p> --state open --json number,url,autoMergeRequest`) and auto-merge is off; prints its URL.
  - Check-run queries use `gh api --paginate "repos/<o/r>/commits/<sha>/check-runs" -q '.check_runs[]'` (default page is 30 and extra gates push past it).
  - `deploy-facts.sh` reports the `deploy status (<name>)` check-run conclusions on the branch tip alongside its existing facts, and replaces its `supabase migration list` count (line 94, which reads Supabase's `schema_migrations` — no longer advanced by CI) with the `_migration_log` count via `node .forge-ci/scripts/check-migration-drift.cjs --check-db` run from a forge-ci cache checkout (reuse Task 6's cache; `DATABASE_URL` comes from `scripts/.env.<target>` locally, never printed) — output line `ledger <target>: N applied, M unapplied`. `supabase-guardian.md` §"environment drift" (lines 50-54) and `deploy-verifier.md` (lines 34, 50-52) read that line instead of `supabase migration list`. `forge-init/SKILL.md:106` and `forge/templates/repo/.claude/rules/supabase.md:25-26` drop the "production environment approval" wording (Task 4 already fixed the CLAUDE.md template).
  - `promote/SKILL.md` §5 no longer runs `gh pr create`: it posts the two agent verdicts as a comment on the standing PR (`gh pr comment <n> --body-file …`) and hands off with the PR URL; the "Never" list adds "never `gh pr create`, never enable auto-merge on the promote PR".

- [x] **Step 1: Failing tests** in `test/test_promote.sh` (fake `gh`): single-tier exit 2 with the message; two-tier with all contexts `success` and a PR present → `preflight passed`; one context `failure` → `FAIL: gate 'gates / typecheck' concluded failure`; missing context → `FAIL: gate 'review / cross-model review' has not reported`; no PR → `FAIL: no open promote PR`; PR with auto-merge → `FAIL: auto-merge is enabled on the promote PR`. `test/test_skills.sh`: promote SKILL.md contains `gh pr comment` and not `gh pr create`.
- [x] **Step 2: Implement** script and docs.
- [x] **Step 3: Gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && ! grep -q 'gh pr create' forge/skills/promote/SKILL.md && echo GATE-OK`
`git add -A && git commit -m "feat(promote): preflight checks the gates, rulesets and the standing promote PR; single-tier refuses"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && ! grep -q 'gh pr create' forge/skills/promote/SKILL.md && echo GATE-OK`

---

### Task 9: `/forge-adopt`, `/forge-init`, `adopt-audit.sh`, `project-brain`, docs, version

**Files:**
- Modify: `forge/skills/forge-adopt/SKILL.md`, `forge/skills/forge-init/SKILL.md`, `forge/scripts/adopt-audit.sh`, `forge/skills/project-brain/SKILL.md` (CLAUDE.md "Environments, branches, deploys" block), `README.md`, `forge/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `docs/plans/README.md`, `test/test_adopt.sh`, `test/test_skills.sh`

**Interfaces:**
- `adopt-audit.sh` adds rows: `pipeline: .forge/config.json pipeline block`, `pipeline: caller workflows` (the set `render-callers.sh` would write, each present/missing/proposed), `pipeline: pull_request_template.md`, `pipeline: docs/runbooks/developer-workflow.md`, `pipeline: mode` (prints the derived mode and the branches it came from), and, when `package.json` exists, whether `typecheck` and `test` scripts exist (the CI gates need them). The existing `lint`/`test:db`/`test:e2e`/`verify` rows stay: `pnpm verify` remains the local gate.
- `forge-adopt/SKILL.md` gains §3a "Pipeline": detect mode from real branches + Supabase projects and write `pipeline` into config; state the migrations-ledger decision: `pipeline.hasMigrations=false` when the repo has no migrations dir; otherwise, after the callers are on the default branch, a human runs `gh workflow run migrate.yml -f bootstrap=true --ref <production>` (and `--ref <integration>` in two-tier) once — the session never runs `migrate.sh --bootstrap`; require the org transfer (`transfer-repo.sh`) for private repos outside `NetNerd-Ventures` (merge queue is org-only; state the consequences and get an explicit yes); a public personal repo may decline → per-repo secrets deviation; run `render-callers.sh`, list `.forge-proposed` files; copy the mode's runbook; `pipeline-github.sh --dry-run` shown, then run on approval; hand off the human steps (App install, `DATABASE_URL`, `VERCEL_TOKEN`, `PIPELINE_ENABLED=true`, first smoke branch).
- `forge-init/SKILL.md` §5: the mode is decided **before** `provision-github.sh` (ask about the second Supabase project up front; declining sets `branches.integration = branches.production = main`, `pipeline.mode = single-tier`, and re-runs `render-callers.sh --force`); `provision-github.sh` then calls `pipeline-github.sh` with the right mode, `provision-supabase.sh` and `provision-vercel.sh` each re-render callers after writing their config keys (Task 7), so `migrate.yml` and `deploy-status.yml` exist by the end of init. The handoff lists: install the App, `PIPELINE_ENABLED=true`, and (adopted repos only) the one-off `bootstrap=true` dispatch.
- README: commands table (adopt/init/promote descriptions), a "Pipeline" section (two modes, callers, forge-ci tag policy, what's human-only), hooks table (new guard rules), knowledge-layers table (runbook), environments table per mode. `plugin.json` and `marketplace.json` → `1.2.0`. `docs/plans/README.md` CI-2 row → this file, "done <date>".

- [x] **Step 1: Failing tests** — `test/test_adopt.sh`: audit on a temp repo with a two-tier config and no workflows lists `missing: pipeline: caller .github/workflows/gates.yml` etc. and `pipeline: mode = two-tier`; `test/test_skills.sh`: adopt SKILL mentions `render-callers.sh`, `pipeline-github.sh`, `transfer-repo.sh`, `--bootstrap`; init SKILL mentions `single-tier`; README mentions `NetNerd-Ventures/forge-ci`; `jq -r .version forge/.claude-plugin/plugin.json` = `1.2.0`.
- [x] **Step 2: Implement** docs and audit rows.
- [x] **Step 3: Full gate + commit**

Run: `bash test/run.sh 2>&1 | tail -1 && shellcheck -x forge/scripts/*.sh forge/lib/*.sh forge/hooks/scripts/*.sh && echo GATE-OK`
`git add -A && git commit -m "feat: adopt/init put projects on the forge-ci pipeline; docs; forge 1.2.0"`

**Gate:** `cd ~/.claude/plugins/marketplaces/andybass-forge && bash test/run.sh 2>&1 | tail -1 | grep -q ' 0 failed' && [ "$(jq -r .version forge/.claude-plugin/plugin.json)" = "1.2.0" ] && echo GATE-OK`

---

## Post-merge verification (human)

- Push the plugin repo and upgrade the installed plugin per `docs/runbooks/forge-maintenance.md` (two-level cache); `/plugin` shows `forge 1.2.0`.
- Create `FORGE_CI_APP` on `NetNerd-Ventures` (permissions: contents write, pull requests write, metadata read, actions read) and the five org secrets with "selected repositories" visibility.
- Plan CI-3 starts with `/forge-adopt` on `loom` (already forge-adopted, single-tier): a smoke branch must open a PR to `main`, show five `gates / …` checks and an advisory review comment, and be unmergeable without an approval. Then lolliforce (two-tier; its `andy/pipeline` workflows become callers + `extraGates`), council, tedx, AIPlatform, netnerd-revival.
