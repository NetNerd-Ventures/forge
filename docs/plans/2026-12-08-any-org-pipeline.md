# Forge pipeline in any GitHub organization — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A forge project owned by any GitHub organization (first: `fsmgmt`) gets the full forge-ci pipeline, with org secrets scoped in *its own* org, and fsmgmt developers have a runbook to install forge and onboard a repo.

**Architecture:** Once `NetNerd-Ventures/forge-ci` is public (forge-ci plan `docs/plans/2026-12-08-public-checkout.md` in that repo), every `NetNerd-Ventures/forge-ci` reference in forge stays correct for every org — caller templates, `render-callers.sh`/`adopt-audit.sh` markers, `forgeci-cache.sh`, `rulesets.sh` are **not** changed. The only org assumption that is wrong is `pipeline-github.sh`'s `FORGE_ORG="NetNerd-Ventures"`: it is replaced by "the repo's owner, when that owner is an Organization" (`gh api users/<owner> -q .type`). A personal-account owner keeps today's behaviour (private → refused, public → per-repo secrets).

**Tech Stack:** bash 3.2, `gh`, `jq`, dependency-free bash test harness with `test/fixtures/fake-gh/gh`.

**Spec:** Decisions with Andy, 2026-12-08: forge-ci goes public (one copy for every org), the plugin stays private and fsmgmt developers get read access to `NetNerd-Ventures/forge`. No separate spec file.

## Global Constraints

- Worktree `/Users/andybass/worktrees/forge-any-org-pipeline`, branch `feat/any-org-pipeline` from `origin/main` (`5d5aeb8`). Commit at every passing gate; push / draft PR only with Andy's go.
- Every gate ends with `make verify` green (`0 failed`).
- bash 3.2: no associative arrays, `${var,,}`, `mapfile`.
- The ownership/visibility decision still runs **before** any GitHub write (existing invariant; tests at `test/test_provision.sh:147-160`).
- `ORG_SECRETS` list is unchanged (`FORGE_CI_APP_ID FORGE_CI_APP_PRIVATE_KEY FORGE_REVIEW_OPENAI_API_KEY FORGE_REVIEW_XAI_API_KEY FORGE_REVIEW_ANTHROPIC_API_KEY`).
- Do not touch `forge/templates/callers/*.yml`, `forge/lib/forgeci-cache.sh`, `forge/scripts/rulesets.sh`, `render-callers.sh`/`adopt-audit.sh` markers.
- Depends on forge-ci `v1` having moved to the public-checkout release; the runbook states that precondition.

## Review Focus

- Owner type lookup fails (network, typo'd owner, 404): must exit 1 with nothing written — Task 1 test `unknown owner`.
- Org owner whose org-secret probe answers 403 (developer lacks `admin:org` in fsmgmt): the existing admin:org message, now naming that org — Task 1 test.
- Org owner missing some org secrets (fsmgmt has no review API keys yet): the existing "missing org secrets on <org>" stop, naming fsmgmt and the `gh secret set … --org fsmgmt` command — Task 1 test.
- NetNerd-Ventures owner: byte-identical behaviour — existing D4/D5 tests keep passing unchanged.
- Private repo owned by a personal account: still refused, but the transfer hint no longer assumes NetNerd-Ventures — Task 1 test asserts `transfer-repo.sh` and `<org>`.

---

### Task 1: `pipeline-github.sh` uses the repo owner's own org

**Files:**
- Modify: `forge/scripts/pipeline-github.sh:1-20` (header comment), `:29` (`FORGE_ORG`), `:69-90` (step 0), `:147-188` (step 4)
- Modify: `test/fixtures/fake-gh/gh` (new `users/*` route; `orgs/NetNerd-Ventures/actions/secrets*` routes become `orgs/*/actions/secrets*`)
- Test: `test/test_provision.sh` (after the D6B block, ~line 175)

**Interfaces:**
- Produces: `pipeline-github.sh` behaviour keyed on owner type. `FORGE_ORG` is removed; the org used for secrets is `$OWNER`.
- Fake gh: `gh api users/<owner> -q .type` prints `$FAKE_GH_OWNER_TYPE` (default `Organization` when owner is `NetNerd-Ventures`, else `User`); `FAKE_GH_OWNER_TYPE=missing` → stderr `Not Found (HTTP 404)`, exit 1.

- [ ] **Step 1: Write the failing tests** in `test/test_provision.sh`, using the existing `_pipeline_env` / `_pipeline_mk`:
  - `other org scopes its own secrets`: `FAKE_GH_OWNER_TYPE=Organization FAKE_GH_ORG_SECRETS=200`, owner `fsmgmt` → exit 0; `assert_eq "5" "$(grep -c 'orgs/fsmgmt/actions/secrets/FORGE_' <<< "$OUT")"`; `assert_eq "0" "$(grep -c 'NetNerd-Ventures' <<< "$OUT")"`; no `per-repo` deviation in config.
  - `other org, missing secrets`: same plus `FAKE_GH_MISSING_SECRETS=FORGE_REVIEW_XAI_API_KEY` → exit 1; output contains `missing org secrets on fsmgmt: FORGE_REVIEW_XAI_API_KEY` and `--org fsmgmt`.
  - `other org, 403`: `FAKE_GH_ORG_SECRETS=403` → exit 1, contains `needs admin:org`.
  - `private repo, personal owner`: `FAKE_GH_OWNER_TYPE=User FAKE_GH_VISIBILITY=PRIVATE`, owner `someone-else` → exit 1, contains `transfer-repo.sh` and `<org>`, fake-gh log has no `environments/`.
  - `unknown owner`: `FAKE_GH_OWNER_TYPE=missing` → exit 1, contains `cannot read owner type of`, fake-gh log has no `environments/` and no `repo edit`.
- [ ] **Step 2: Run, expect FAIL** — `bash -c '. test/lib.sh; . test/test_provision.sh' 2>&1 | tail -3` → the five new cases fail (fsmgmt is treated as a non-org owner).
- [ ] **Step 3: Implement.** In fake gh add the `users/*` route and widen the three `orgs/NetNerd-Ventures/actions/secrets…` patterns to `orgs/*/actions/secrets…`. In `pipeline-github.sh`: delete `FORGE_ORG`; in step 0 read `OWNER_TYPE="$(_gh api "users/$OWNER" -q .type 2>/dev/null || echo "")"` (empty → `error: cannot read owner type of $OWNER` and exit 1); run the existing visibility `case` only when `OWNER_TYPE` is not `Organization`, with the transfer hint `transfer-repo.sh $ROOT <org>`; step 4 branches on `OWNER_TYPE = Organization` and uses `$OWNER` wherever it used `$FORGE_ORG`. Rewrite the header comment: secrets live in the owning org; a personal-account owner is refused (private) or gets per-repo secrets (public).
- [ ] **Step 4: Gate** — `make verify` → `0 failed` (existing D4/D5/D6/D6B unchanged).
- [ ] **Step 5: Commit** — `feat(pipeline): scope org secrets in the repo's own organization`

### Task 2: Skills, README, AGENTS — the owner is any org

**Files:**
- Modify: `forge/skills/forge-init/SKILL.md:31,40-44,129-140`, `forge/skills/forge-adopt/SKILL.md:122-130`, `README.md:18,150-154`, `AGENTS.md` (Hard constraints line on Forge CI: "org repos only")
- Test: `test/test_skills.sh:86`

- [ ] **Step 1: Change the test** at `test/test_skills.sh:86` to `assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "owned by an organization" "adopt states the merge queue and org secrets need an org owner"`, and add `assert_contains "$(cat README.md)" "/plugin marketplace add NetNerd-Ventures/forge" "README install line names the current repo"`.
- [ ] **Step 2: Run, expect FAIL** — `make test 2>&1 | tail -3` → 2 failures.
- [ ] **Step 3: Edit.** forge-init: owner question default stays `NetNerd-Ventures` for Andy's machine, but the text says any organization works (secrets go to that org); a personal account is the case that loses the merge queue / org secrets. Refusal recovery: `transfer-repo.sh <dir> <org>`. forge-adopt: "Org transfer is a precondition for a private repo **not owned by an organization**". README: install line `/plugin marketplace add NetNerd-Ventures/forge`; Environments paragraph: owner can be any org, NetNerd-Ventures is just the default. AGENTS.md: drop "org repos only" for forge-ci, say "public since 1.4.0; secrets per consuming org".
- [ ] **Step 4: Gate** — `make verify` → `0 failed`.
- [ ] **Step 5: Commit** — `docs: forge pipeline works for any GitHub organization`

### Task 3: Org onboarding runbook (fsmgmt first)

**Files:**
- Create: `docs/runbooks/org-onboarding.md`
- Modify: `AGENTS.md` (Where knowledge lives: add the runbook line), `test/test_docs.sh`

- [ ] **Step 1: Write the failing test** in `test/test_docs.sh`: the runbook exists and contains `FORGE_CI_APP_ID`, `extraKnownMarketplaces`, `GITHUB_TOKEN`, `PIPELINE_ENABLED`, `forge-adopt`.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Write the runbook**, sections in this order:
  1. **Preconditions** — forge-ci public and `v1` ≥ 1.4.0; the org is a GitHub Organization.
  2. **Once per org (an org owner)** — create a GitHub App in the org (contents/pull-requests/workflows write; used by `open-pr` and two-tier `promote` only), install it on the org; org secrets `FORGE_CI_APP_ID`, `FORGE_CI_APP_PRIVATE_KEY`; the three `FORGE_REVIEW_*_API_KEY` secrets (bill at API rates — the org decides; `pipeline-github.sh` stops until they exist); `VERCEL_TOKEN` if used. Give the forge developers read access to `NetNerd-Ventures/forge` (a NetNerd team or outside-collaborator read).
  3. **Once per developer machine** — `gh auth login`; `/plugin marketplace add NetNerd-Ventures/forge`, `/plugin install forge`; `GITHUB_TOKEN`/`GH_TOKEN` exported for background marketplace updates; `bash forge/statusline/install.sh` from a forge clone; Superpowers and Ponytail.
  4. **Per repo** — new: `/forge-init`, answer the owner question with the org; existing: `/forge-adopt`. Optional: commit `extraKnownMarketplaces` + `enabledPlugins` in the repo's `.claude/settings.json` so trusting the folder offers the plugin (note: this records one project-scope install per worktree).
  5. **Human-only after provisioning** — confirm rulesets, flip `PIPELINE_ENABLED`, one-off `migrate.yml -f bootstrap=true` for adopted repos with migrations.
  6. **Known limits** — private repos have no merge queue (single-tier: required checks + human merge).
- [ ] **Step 4: Gate** — `make verify` → `0 failed`.
- [ ] **Step 5: Commit** — `docs(runbook): onboard a new GitHub organization`

### Task 4: Version 1.6.0, STATE, Session-Log

**Files:**
- Modify: `forge/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `test/test_manifests.sh:3`, `test/test_docs.sh:15`, `brain/STATE.md`, `brain/Project/Session-Log.md` (if present)

- [ ] **Step 1:** Change both version assertions to `1.6.0`; run `make test` → 2 failures.
- [ ] **Step 2:** Bump `plugin.json` and `marketplace.json` to `1.6.0`; STATE.md in-flight line (branch, depends on forge-ci 1.4.0 + public), bump Last pruned; Session-Log entry.
- [ ] **Step 3: Gate** — `make verify` → `0 failed`.
- [ ] **Step 4: Commit** — `chore: forge 1.6.0`

---

### Task 5: At least one review key, not all three

Andy, 2026-12-08: with more than one key the review uses a vendor that did not write the change; with one key the authoring vendor reviews (forge-ci plan `docs/plans/2026-12-08-review-key-availability.md`). So provisioning needs the two App secrets and **at least one** `FORGE_REVIEW_*_API_KEY`.

**Files:**
- Modify: `forge/scripts/pipeline-github.sh` (step 4, org branch), `test/test_provision.sh` (cases near `:213` and `:375`), `docs/runbooks/org-onboarding.md` (section 2), `brain/STATE.md`

- [ ] **Step 1: Failing tests** in `test/test_provision.sh`:
  - fsmgmt with `FAKE_GH_MISSING_SECRETS=FORGE_REVIEW_XAI_API_KEY,FORGE_REVIEW_OPENAI_API_KEY` → rc 0. Output contains `review keys on fsmgmt: FORGE_REVIEW_ANTHROPIC_API_KEY (one vendor: it reviews its own changes)`. No PUT for the two missing names is logged.
  - All three review keys missing → rc 1, output contains `no review key on fsmgmt: create at least one of FORGE_REVIEW_OPENAI_API_KEY FORGE_REVIEW_XAI_API_KEY FORGE_REVIEW_ANTHROPIC_API_KEY`.
  - `FORGE_CI_APP_ID` missing → rc 1, `missing org secrets on <org>: FORGE_CI_APP_ID` (unchanged).
  - The existing case at `:213`, with only xAI missing, now passes (rc 0) instead of stopping.
- [ ] **Step 2:** Run `bash test/test_provision.sh` → the new cases fail.
- [ ] **Step 3: Implement.** Split `ORG_SECRETS` into `APP_SECRETS` and `REVIEW_SECRETS`. Missing App secrets stop as today. Present review keys are collected; none present stops with the message above. With exactly one present, print the one-vendor line. Scope only the present secrets. The per-repo fallback branch lists all five names, unchanged.
- [ ] **Step 4:** Runbook section 2: replace "stops until all five exist" with the rule (App secrets required, at least one review key, two or more for an independent reviewer). Requires forge-ci with the key-availability change; until then a missing key fails the review check.
- [ ] **Step 5: Gate:** `make verify` → `0 failed`.
- [ ] **Step 6: Commit:** `feat: provisioning needs one review key, not three`

## Post-merge verification (human only)

1. forge-ci public, `v1` at 1.4.0 (forge-ci plan's post-merge steps) — **before** releasing this.
2. Merge; tag `v1.6.0`; `/plugin marketplace update andybass-forge`, `/plugin update forge`, restart; `jq -r .version ~/.claude/plugins/cache/andybass-forge/forge/1.6.0/.claude-plugin/plugin.json`.
3. fsmgmt org owner completes runbook section 2; one fsmgmt developer runs sections 3–4 on a scratch repo; its first PR shows `gates / …` checks green.
