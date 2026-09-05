# Forge Phase 2 — `/forge-init`, Templates, Provisioning

> **For agentic workers:** Execute with `/plan-execute`. One `### Task N` at a time; tick `- [x]` only after that task's **Gate** passes and its output is shown.

**Goal:** `/forge-init` takes a project name and produces a running Next.js + Supabase app on GitHub with staging and production environments, a populated brain, a vault folder, and a green `pnpm verify`.

**Architecture:** Scaffolding is a two-step: run the real upstream CLIs (`create-next-app`, `shadcn`, `supabase init`) to generate the app, then overlay forge's own files on top. Provisioning is a separate, resumable script per service so a failure at Vercel does not force re-creating the GitHub repo. Every external action is confirmed before it runs.

**Tech Stack:** Next.js App Router, TypeScript strict, Tailwind, shadcn/ui, `@supabase/ssr`, Vitest, Playwright, pgTAP, pnpm, GitHub Actions.

**Spec:** `docs/specs/2026-09-05-forge-design.md`

**Depends on:** Phase 1 complete (`docs/plans/completed/2026-09-05-forge-phase-1-skeleton-and-statusline.md`).

## Global Constraints

- All constraints from Phase 1 apply to every script in this phase.
- **No external, billable, or hard-to-undo action runs without an explicit confirmation** showing exactly what will be created, where, and in which organisation. This includes `gh repo create`, `supabase projects create` (×2), and `vercel project add`.
- Provisioning scripts are **resumable**: each records completion in `.forge/config.json` and skips work already done.
- Secret values are never printed, echoed, logged, or written to any file under `docs/`, `brain/`, or the vault. Names and shapes only.
- Branch names are fixed: `main` = production, `staging` = integration.
- Generated projects use `pnpm` exclusively. No `package-lock.json`, no `yarn.lock`.

## Non-goals for this phase

- No hooks (Phase 3). `forge-init` writes `.forge/config.json` so Phase 3's hooks activate the moment they exist.
- No `forge-adopt` (Phase 4).

---

### Task 1: Project config schema and helpers

**Files:**
- Create: `forge/lib/config.sh`
- Create: `forge/templates/repo/.forge/config.json`
- Create: `test/test_config.sh`

**Interfaces:**
- Produces:
  - `forge_config_get <root> <jq-path>` → value or empty
  - `forge_config_set <root> <jq-path> <value>` → writes atomically, preserves other keys
  - `forge_local_get <root> <jq-path>` → reads `.forge/local.json`
  - `forge_config_validate <root>` → exit 0 if every required key is present and non-empty

  Tasks 5, 6 and 7 of this phase, and every hook in Phase 3, use these.

**Steps:**

- [x] **Step 1: Define the committed config template**

`forge/templates/repo/.forge/config.json`:

```json
{
  "project": "",
  "created": "",
  "forgeVersion": "0.1.0",
  "branches": { "integration": "staging", "production": "main" },
  "supabase": { "staging": "", "prod": "" },
  "vercel": { "project": "", "org": "" },
  "github": { "owner": "", "repo": "" },
  "provisioned": { "github": false, "supabase": false, "vercel": false }
}
```

`.forge/local.json` is machine-specific and gitignored; it holds exactly one key:

```json
{ "vault": "" }
```

- [x] **Step 2: Write the failing tests**

`test/test_config.sh`:

```bash
# shellcheck source=forge/lib/config.sh
. forge/lib/config.sh

FIX="$(mktemp -d)"; mkdir -p "$FIX/.forge"
cp forge/templates/repo/.forge/config.json "$FIX/.forge/config.json"
printf '{"vault":"/tmp/vault/acme"}\n' > "$FIX/.forge/local.json"

assert_eq "1" "$(forge_config_validate "$FIX" >/dev/null 2>&1; echo $?)" "empty template fails validation"

forge_config_set "$FIX" '.project' "acme"
assert_eq "acme" "$(forge_config_get "$FIX" '.project')" "set then get round-trips"
assert_eq "staging" "$(forge_config_get "$FIX" '.branches.integration')" "unrelated keys survive a set"

forge_config_set "$FIX" '.supabase.staging' "abcdefghij"
forge_config_set "$FIX" '.supabase.prod' "klmnopqrst"
forge_config_set "$FIX" '.github.owner' "andybass"
forge_config_set "$FIX" '.github.repo' "acme"
forge_config_set "$FIX" '.vercel.project' "acme"
assert_eq "0" "$(forge_config_validate "$FIX" >/dev/null 2>&1; echo $?)" "fully populated config validates"

assert_eq "/tmp/vault/acme" "$(forge_local_get "$FIX" '.vault')" "reads local.json"
assert_eq "" "$(forge_config_get "$FIX" '.nope.missing')" "missing key returns empty, not the string null"

rm -rf "$FIX"
```

- [x] **Step 3: Run and verify it fails**

```bash
bash test/run.sh
```
Expected: FAIL — `forge/lib/config.sh` does not exist.

- [x] **Step 4: Implement the helpers**

`forge/lib/config.sh` — required behaviours:
- `forge_config_get` uses `jq -r '<path> // ""'` so a missing key yields empty string, never the literal `null`.
- `forge_config_set` writes to `mktemp` then `mv` (atomic), and aborts non-zero if `jq empty` fails on the input.
- `forge_config_validate` checks these are all non-empty: `.project`, `.supabase.staging`, `.supabase.prod`, `.github.owner`, `.github.repo`, `.vercel.project`. It prints the name of each missing key to stdout and returns 1 if any are missing.

- [x] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [x] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: .forge config schema and accessors"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 2: Repo overlay templates

**Files:**
- Create: `forge/templates/repo/CLAUDE.md`
- Create: `forge/templates/repo/.claude/rules/supabase.md`
- Create: `forge/templates/repo/.claude/rules/testing.md`
- Create: `forge/templates/repo/.claude/settings.json`
- Create: `forge/templates/repo/docs/plans/_template.md`
- Create: `forge/templates/repo/docs/runbooks/promote-to-production.md`
- Create: `forge/templates/repo/.gitignore.append`
- Create: `test/test_templates.sh`

**Interfaces:**
- Consumes: nothing.
- Produces: a directory tree copied verbatim by Task 4's `scaffold.sh`, with `{{PROJECT}}`, `{{OWNER}}`, `{{DATE}}` substituted.

**Steps:**

- [x] **Step 1: Write the failing test**

`test/test_templates.sh`:

```bash
T=forge/templates/repo
for f in CLAUDE.md .claude/rules/supabase.md .claude/rules/testing.md .claude/settings.json \
         docs/plans/_template.md docs/runbooks/promote-to-production.md .gitignore.append; do
  assert_eq "1" "$([ -f "$T/$f" ] && echo 1 || echo 0)" "template $f exists"
done
assert_eq "1" "$(grep -c 'pnpm verify' "$T/CLAUDE.md")" "CLAUDE.md names the verify gate exactly once"
assert_contains "$(cat "$T/CLAUDE.md")" "staging" "CLAUDE.md states the integration branch"
assert_eq "1" "$(awk 'END{print (NR<=200)?1:0}' "$T/CLAUDE.md")" "CLAUDE.md is under the 200-line ceiling"
assert_contains "$(cat "$T/docs/plans/_template.md")" "**Gate:**" "plan template has a Gate section"
assert_contains "$(cat "$T/docs/plans/_template.md")" "Post-merge verification" "plan template has post-merge section"
assert_eq "0" "$(jq empty "$T/.claude/settings.json" >/dev/null 2>&1; echo $?)" "project settings.json is valid json"
assert_contains "$(sed -n '1,10p' "$T/.claude/rules/supabase.md")" "paths:" "rules files use paths globs"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [x] **Step 3: Write `CLAUDE.md`** — under 200 lines, containing exactly:
  - Project name `{{PROJECT}}` and one-paragraph description placeholder.
  - **Integration branch is `staging`. Production branch is `main`. Never commit directly to either.**
  - The six gate commands from the spec, verbatim, with `pnpm verify` marked as the pre-PR gate.
  - Environment table (local / staging / production) naming which Supabase project and Vercel environment each maps to.
  - "Where things are written down" pointing at `brain/CONTEXT.md`, `brain/STATE.md`, `brain/Decisions/`, `docs/specs/`, `docs/plans/`, `docs/runbooks/`.
  - A "Never" list: never write `.env*`, never run migrations against the production ref by hand, never force-push.

- [x] **Step 4: Write `.claude/rules/supabase.md`** with frontmatter `paths: ["supabase/**", "**/*.sql"]` and rules: every table gets RLS enabled in the same migration that creates it; every policy gets a matching pgTAP assertion; migrations are additive (no destructive `DROP` without an explicit decision record); the service-role key is never used in client-reachable code.

- [x] **Step 5: Write `.claude/rules/testing.md`** with frontmatter `paths: ["**/*.test.ts", "**/*.spec.ts", "tests/**", "e2e/**"]` and rules: tests assert behaviour not implementation; every bug fix starts with a failing test; Playwright specs run against a preview URL supplied by `PLAYWRIGHT_BASE_URL`.

- [x] **Step 6: Write `.claude/settings.json`** for generated projects:

```json
{
  "permissions": {
    "deny": [
      "Read(**/.env)",
      "Read(**/.env.*)",
      "Edit(**/.env)",
      "Edit(**/.env.*)",
      "Write(**/.env)",
      "Write(**/.env.*)",
      "Bash(git push --force*)",
      "Bash(git push -f*)"
    ]
  }
}
```

- [x] **Step 7: Write `docs/plans/_template.md`** matching the shape in `~/.claude/rules/workflow.md`: goal, non-goals, `### Task N:` sections each with **Files**, **Steps** (`- [ ]` checkboxes), and a literal **Gate** command, then a final **Post-merge verification** section.

- [x] **Step 8: Write `docs/runbooks/promote-to-production.md`** — the human procedure: verify staging is green, open the `staging` → `main` PR, confirm the migration diff, approve the GitHub Actions production environment, watch the deploy, verify the health check, and what to do to roll back.

- [x] **Step 9: Write `.gitignore.append`**

```
.env
.env.*
!.env.example
.forge/local.json
.forge/last-verify
node_modules/
.next/
playwright-report/
test-results/
```

- [x] **Step 10: Run and verify it passes**

```bash
bash test/run.sh
```

- [x] **Step 11: Commit**

```bash
git add -A && git commit -m "feat: repo overlay templates"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 3: Supabase and CI templates

**Files:**
- Create: `forge/templates/repo/supabase/tests/rls_example.test.sql`
- Create: `forge/templates/repo/supabase/seed.sql`
- Create: `forge/templates/repo/.github/workflows/ci.yml`
- Create: `forge/templates/repo/.github/workflows/deploy-staging.yml`
- Create: `forge/templates/repo/.github/workflows/deploy-production.yml`
- Create: `test/test_ci_templates.sh`

**Steps:**

- [x] **Step 1: Write the failing test**

`test/test_ci_templates.sh`:

```bash
T=forge/templates/repo
for f in .github/workflows/ci.yml .github/workflows/deploy-staging.yml \
         .github/workflows/deploy-production.yml supabase/tests/rls_example.test.sql supabase/seed.sql; do
  assert_eq "1" "$([ -f "$T/$f" ] && echo 1 || echo 0)" "$f exists"
done
assert_contains "$(cat "$T/.github/workflows/ci.yml")" "pnpm verify" "ci runs the verify gate"
assert_contains "$(cat "$T/.github/workflows/deploy-staging.yml")" "SUPABASE_STAGING_REF" "staging deploy uses the staging ref secret"
assert_contains "$(cat "$T/.github/workflows/deploy-production.yml")" "environment: production" "production deploy is gated on a GitHub environment"
assert_contains "$(cat "$T/.github/workflows/deploy-production.yml")" "SUPABASE_PROD_REF" "production deploy uses the prod ref secret"
assert_contains "$(cat "$T/supabase/tests/rls_example.test.sql")" "plan(" "pgTAP test declares a plan"
# The production workflow must never be triggerable from a non-main branch
assert_contains "$(cat "$T/.github/workflows/deploy-production.yml")" "branches:" "production deploy is branch-filtered"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [x] **Step 3: Write `ci.yml`** — triggers on `pull_request` to `staging` and `main`. Steps: checkout, `pnpm/action-setup`, `actions/setup-node` with pnpm cache, `pnpm install --frozen-lockfile`, `supabase start`, `pnpm verify`, upload the Playwright report on failure.

- [x] **Step 4: Write `deploy-staging.yml`** — triggers on `push` to `staging`. Steps: checkout, `supabase link --project-ref ${{ secrets.SUPABASE_STAGING_REF }}`, `supabase db push`, then let the Vercel GitHub integration handle the app deploy. Uses `SUPABASE_ACCESS_TOKEN` and `SUPABASE_STAGING_DB_PASSWORD` from repo secrets.

- [x] **Step 5: Write `deploy-production.yml`** — triggers on `push` to `main`, with `environment: production` on the job so GitHub enforces the manual approval, and `branches: [main]` on the trigger so it can never fire elsewhere. Same shape as staging but with `SUPABASE_PROD_REF`.

- [x] **Step 6: Write `supabase/tests/rls_example.test.sql`** — a runnable pgTAP example that creates a temp role, asserts an authenticated user can select only their own rows, and asserts an anonymous user selects zero rows. It must `plan(N)` and `select * from finish()`. This is the template every future policy test copies.

- [x] **Step 7: Write `supabase/seed.sql`** with a comment header explaining it runs on `supabase db reset` only, never against staging or production.

- [x] **Step 8: Validate the workflow YAML parses**

```bash
for f in forge/templates/repo/.github/workflows/*.yml; do
  node -e "const fs=require('fs');const s=fs.readFileSync('$f','utf8');if(!/^on:/m.test(s))process.exit(1)" || exit 1
done
echo "workflow shape ok"
```

- [x] **Step 9: Run and verify it passes**

```bash
bash test/run.sh
```

- [x] **Step 10: Commit**

```bash
git add -A && git commit -m "feat: supabase pgTAP and GitHub Actions templates"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 4: Local scaffolding script

**Files:**
- Create: `forge/scripts/scaffold.sh`
- Create: `test/test_scaffold.sh`

**Interfaces:**
- Consumes: `forge/templates/repo/**`, `forge/lib/config.sh`.
- Produces: `scaffold.sh <target-dir> <project-name>` — a complete, buildable local project. Makes **no** network calls to GitHub, Supabase or Vercel.

> **Plan defect found by Step 5 (2026-09-05).** The eight stages below never install the tooling the gate commands need. `create-next-app` ships `tsc` and `eslint` but **not** `prettier`, `vitest`, or `@playwright/test` — so `pnpm lint` fails with `prettier: command not found` in every scaffolded project, and `pnpm test`/`test:e2e` fail on missing binaries and missing config.
>
> A stage **7b** is required: `pnpm add -D prettier vitest @playwright/test`, plus config templates (`.prettierrc`, `.prettierignore`, `vitest.config.ts`, `playwright.config.ts`) and one passing example test for each runner — `vitest run` and `playwright test` both exit non-zero when they find no tests at all, so an empty suite is a red gate on day one.
>
> `.prettierignore` must exclude `*.md`, `docs/`, and `brain/`: prose is not code, and letting prettier reflow `CLAUDE.md` fights the 200-line ceiling.
>
> Also noted, not fixed: `create-next-app` sets `package.json` `name` from the **directory**, not the project argument — a project scaffolded into `/tmp/forge-smoke` is named `forge-smoke` regardless. Harmless when the directory is named after the project (which `/forge-init` does), so left alone rather than fighting the upstream CLI.

**Steps:**

- [x] **Step 1: Write the failing test** — asserts on structure only, since running `create-next-app` in the test suite is too slow

`test/test_scaffold.sh`:

```bash
S=forge/scripts/scaffold.sh
assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "scaffold.sh is executable"
assert_contains "$(cat "$S")" "create-next-app" "scaffold runs the real Next.js CLI"
assert_contains "$(cat "$S")" "supabase init" "scaffold runs supabase init"
assert_contains "$(cat "$S")" "FORGE_SKIP_CLI" "scaffold supports a CLI-skip mode for testing"

# Overlay-only mode must work without touching the network
FIX="$(mktemp -d)"
FORGE_SKIP_CLI=1 bash "$S" "$FIX" acme >/dev/null 2>&1
assert_eq "1" "$([ -f "$FIX/CLAUDE.md" ] && echo 1 || echo 0)" "overlay writes CLAUDE.md"
assert_eq "1" "$([ -f "$FIX/.forge/config.json" ] && echo 1 || echo 0)" "overlay writes .forge/config.json"
assert_eq "acme" "$(jq -r '.project' "$FIX/.forge/config.json")" "project name is substituted into config"
assert_eq "0" "$(grep -rl '{{PROJECT}}' "$FIX" 2>/dev/null | wc -l | tr -d ' ')" "no unsubstituted placeholders remain"
assert_eq "1" "$([ -f "$FIX/brain/CONTEXT.md" ] && echo 1 || echo 0)" "overlay writes the brain"
assert_contains "$(cat "$FIX/.gitignore")" ".forge/local.json" "gitignore was appended, not replaced"
rm -rf "$FIX"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [x] **Step 3: Implement `scaffold.sh`** with these stages, in order:
  1. Guard: refuse to run if the target directory is non-empty and already contains `.forge/config.json`.
  2. Unless `FORGE_SKIP_CLI=1`: `pnpm dlx create-next-app@latest <dir> --typescript --tailwind --app --src-dir --eslint --use-pnpm --no-turbopack --import-alias "@/*"`, then `pnpm dlx shadcn@latest init -d`, then `supabase init` inside the target.
  3. Copy `forge/templates/repo/` over the target, excluding `.gitignore.append`.
  4. Append `.gitignore.append` to the target's `.gitignore` (append, never overwrite — `create-next-app` writes a good one).
  5. Substitute `{{PROJECT}}`, `{{OWNER}}`, `{{DATE}}` across every copied text file using `LC_ALL=C sed -i ''` (BSD sed).
  6. Invoke the `project-brain` skill's INIT scaffolding to write `brain/`. In `FORGE_SKIP_CLI` mode, copy `forge/skills/project-brain/templates/` directly so the test can assert on it.
  7. Unless `FORGE_SKIP_CLI=1`: add the six scripts to `package.json` via `jq` — `typecheck`, `lint`, `test`, `test:db`, `test:e2e`, and `verify` (which chains all five and, on success, runs `touch .forge/last-verify`).
  8. Print a summary of what was created.

- [x] **Step 4: Run and verify it passes**

```bash
bash test/run.sh
```

- [x] **Step 5: Run it for real, once, end to end**

```bash
rm -rf /tmp/forge-smoke && bash forge/scripts/scaffold.sh /tmp/forge-smoke smoketest
cd /tmp/forge-smoke && pnpm install && pnpm typecheck && pnpm lint
```
Expected: a clean install, `tsc --noEmit` passes, lint passes. Paste the tail of the output. This is the first proof the templates actually compose with real upstream output — if `create-next-app` has changed its flags, this is where it shows.

- [x] **Step 6: Commit**

```bash
cd /Users/andybass/Development/AI/project-setup
git add -A && git commit -m "feat: local project scaffolding"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify && rm -rf /tmp/forge-smoke2 && FORGE_SKIP_CLI=1 bash forge/scripts/scaffold.sh /tmp/forge-smoke2 gatecheck && test -f /tmp/forge-smoke2/CLAUDE.md && jq -e '.project == "gatecheck"' /tmp/forge-smoke2/.forge/config.json
```

---

### Task 5: Provisioning scripts

**Files:**
- Create: `forge/scripts/provision-github.sh`
- Create: `forge/scripts/provision-supabase.sh`
- Create: `forge/scripts/provision-vercel.sh`
- Create: `test/test_provision.sh`

**Interfaces:**
- Consumes: `forge/lib/config.sh`.
- Produces: three scripts, each taking `<project-root>`, each idempotent, each recording success in `.forge/config.json` under `.provisioned.<service>`.

**Steps:**

- [x] **Step 1: Write the failing tests** — assert on dry-run behaviour and guard rails only. These scripts must never create real cloud resources during `make verify`.

`test/test_provision.sh`:

```bash
FIX="$(mktemp -d)"; mkdir -p "$FIX/.forge"
cp forge/templates/repo/.forge/config.json "$FIX/.forge/config.json"
jq '.project="acme"' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"

for s in github supabase vercel; do
  S="forge/scripts/provision-$s.sh"
  assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "provision-$s.sh is executable"
  assert_contains "$(cat "$S")" "FORGE_DRY_RUN" "provision-$s.sh honours FORGE_DRY_RUN"
  OUT="$(FORGE_DRY_RUN=1 bash "$S" "$FIX" 2>&1)"
  assert_contains "$OUT" "would" "dry run says what it would do without doing it"
  assert_eq "false" "$(jq -r ".provisioned.$s" "$FIX/.forge/config.json")" "dry run does not mark $s provisioned"
done

# Already-provisioned services are skipped
jq '.provisioned.github=true' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"
assert_contains "$(FORGE_DRY_RUN=1 bash forge/scripts/provision-github.sh "$FIX" 2>&1)" "already" "provisioned service is skipped"

rm -rf "$FIX"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [x] **Step 3: Implement `provision-github.sh`**
  - Skip immediately if `.provisioned.github` is true.
  - Print the exact plan: repo name, owner, visibility private, default branch `main`, plus a `staging` branch.
  - If `FORGE_DRY_RUN=1`, print `would create ...` and exit 0 without acting.
  - Otherwise `gh repo create <owner>/<name> --private --source=. --remote=origin --push`, then create and push `staging`, then `gh api` to set branch protection on `main` requiring the CI check, then create the `production` GitHub environment with required reviewers.
  - Write `.github.owner`, `.github.repo`, `.provisioned.github=true`.

- [x] **Step 4: Implement `provision-supabase.sh`**
  - Skip if `.provisioned.supabase` is true.
  - Print the plan: two projects, `<name>-staging` and `<name>-prod`, the target organisation, and the region.
  - **Print the free-tier warning from the spec explicitly**: Supabase caps active projects per organisation, so this may require a paid plan. Require confirmation.
  - If `FORGE_DRY_RUN=1`, print and exit 0.
  - Otherwise `supabase projects create` twice, capture both refs, write them to `.supabase.staging` / `.supabase.prod`. **Database passwords are never written to any file** — print only the instruction to store them in the password manager and in GitHub secrets.
  - Set GitHub repo secrets via `gh secret set` reading from stdin, never from an argument (arguments land in shell history).
  - Write `.provisioned.supabase=true`.

- [x] **Step 5: Implement `provision-vercel.sh`**
  - Skip if `.provisioned.vercel` is true.
  - Print the plan: Vercel project name, linked GitHub repo, production branch `main`, and the branch-scoped Preview variables for `staging`.
  - If `FORGE_DRY_RUN=1`, print and exit 0.
  - Otherwise `vercel link`, then `vercel env add` for each of `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` in both `production` and `preview` scopes, reading values from stdin.
  - Write `.vercel.project`, `.vercel.org`, `.provisioned.vercel=true`.

- [x] **Step 6: Run and verify it passes**

```bash
bash test/run.sh
```

- [x] **Step 7: Commit**

```bash
git add -A && git commit -m "feat: resumable provisioning scripts for github, supabase and vercel"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 6: Vault bootstrap

**Files:**
- Create: `forge/scripts/vault-bootstrap.sh`
- Create: `forge/templates/vault/project-moc.md`
- Create: `test/test_vault.sh`

**Interfaces:**
- Produces: `vault-bootstrap.sh <project-root> <vault-root>` creating `<vault-root>/Projects/<name>/` with `Prompts/`, `Thinking/`, `Sessions/`, the MOC note, and the two symlinks. Writes the resolved path into `.forge/local.json`. Phase 3's hooks read that path.

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_vault.sh`:

```bash
PROJ="$(mktemp -d)"; VAULT="$(mktemp -d)"
mkdir -p "$PROJ/.forge" "$PROJ/brain" "$PROJ/docs"
jq -n '{project:"acme"}' > "$PROJ/.forge/config.json"

bash forge/scripts/vault-bootstrap.sh "$PROJ" "$VAULT" >/dev/null

P="$VAULT/Projects/acme"
for d in Prompts Thinking Sessions; do
  assert_eq "1" "$([ -d "$P/$d" ] && echo 1 || echo 0)" "creates $d/"
done
assert_eq "1" "$([ -f "$P/acme.md" ] && echo 1 || echo 0)" "creates the MOC note"
assert_eq "1" "$([ -L "$P/repo-brain" ] && echo 1 || echo 0)" "repo-brain is a symlink"
assert_eq "$PROJ/brain" "$(readlink "$P/repo-brain")" "repo-brain points at brain/"
assert_eq "$PROJ/docs" "$(readlink "$P/repo-docs")" "repo-docs points at docs/"
assert_eq "0" "$([ -L "$P/repo" ] && echo 1 || echo 0)" "never symlinks the repo root"
assert_eq "$P" "$(jq -r '.vault' "$PROJ/.forge/local.json")" "writes the vault path to local.json"

# Idempotent
bash forge/scripts/vault-bootstrap.sh "$PROJ" "$VAULT" >/dev/null
assert_eq "1" "$([ -L "$P/repo-brain" ] && echo 1 || echo 0)" "second run leaves symlinks intact"

rm -rf "$PROJ" "$VAULT"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Write the MOC template** `forge/templates/vault/project-moc.md` with frontmatter (`project`, `repo`, `created`, `tags: [project, forge]`) and sections: Status, Environments (staging/production URLs), Open threads, Recent sessions, Decisions, and links to `[[repo-brain/CONTEXT]]` and `[[repo-brain/STATE]]`.

- [ ] **Step 4: Implement `vault-bootstrap.sh`** — creates the three directories, writes the MOC from the template with substitutions, and creates the two symlinks with `ln -sfn` (so a re-run replaces rather than nests). **It must symlink `brain/` and `docs/` only** — symlinking the repo root would pull `node_modules` into the Obsidian index. Writes `.forge/local.json`.

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: vault bootstrap with brain and docs symlinks"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 7: The `forge-init` skill and command

**Files:**
- Create: `forge/skills/forge-init/SKILL.md`
- Create: `forge/commands/forge-init.md`
- Modify: `test/test_skills.sh` (add `forge-init` to the loop)

**Steps:**

- [ ] **Step 1: Extend the skills test**

Change the loop in `test/test_skills.sh` to `for s in project-brain forge-init; do` and add:

```bash
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "provision-github.sh" "forge-init references the provisioning scripts"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "vault-bootstrap.sh" "forge-init references vault bootstrap"
assert_contains "$(sed -n '1,20p' forge/commands/forge-init.md)" "description:" "the command has frontmatter"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Write `forge/skills/forge-init/SKILL.md`**

Frontmatter, verbatim:

```yaml
---
name: forge-init
description: Scaffold a new AI development project end to end — Next.js on Vercel, two Supabase environments, a GitHub repo with staging and production branches, the project brain, and an Obsidian vault folder. Use when the user says "start a new project", "forge init", "/forge-init", or names a new app to build.
argument-hint: "[project-name]"
disable-model-invocation: true
---
```

Body, as a numbered procedure:
1. **Interview** — project name, one-line purpose, target directory (default `~/Development/AI/<name>`), Supabase organisation, Vercel team, region. Confirm the whole set back in one block before touching anything.
2. **Refuse** if the target directory exists and is non-empty.
3. **Scaffold locally** — `forge/scripts/scaffold.sh <dir> <name>`. Show the summary.
4. **Provision, one service at a time**, each preceded by its plan and an explicit confirmation, each resumable: `provision-github.sh`, `provision-supabase.sh` (including the free-tier cost warning), `provision-vercel.sh`. If any fails, stop and report — do not continue to the next service.
5. **Bootstrap the vault** — `vault-bootstrap.sh <dir> "$HOME/Documents/Obsidian Vault"`.
6. **Fill the brain** — invoke the `project-brain` skill in INIT mode against the new repo so `CONTEXT.md` and `STATE.md` describe what was actually created, not a guess.
7. **Verify** — run `pnpm install && pnpm verify` and paste the tail of the output. Report honestly if it fails.
8. **Hand off** — print the staging URL, the two Supabase project refs, the vault path, and the next command (`spec-interviewer` to start the first feature).

The body must also state: never print secret values; the production Supabase ref is written to config but never used from a local shell.

- [ ] **Step 4: Write `forge/commands/forge-init.md`** — frontmatter with `description` and `argument-hint: "[project-name]"`, body instructing the model to invoke the `forge-init` skill with `$ARGUMENTS`.

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 6: Commit and push**

```bash
git add -A && git commit -m "feat: forge-init skill and slash command" && git push
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

## Post-merge verification

Human-only checks after the phase is merged.

1. **Run `/forge-init` end to end on a throwaway project.** Confirm every confirmation prompt appears before its external action, that a `staging` deploy actually serves traffic, and that `pnpm verify` is green in the new repo.
2. **Confirm the free-tier warning fires** during Supabase provisioning and that declining it leaves no half-created resources.
3. **Open the new project in Obsidian.** Confirm `Projects/<name>/<name>.md` renders, `[[repo-brain/CONTEXT]]` resolves through the symlink, and `node_modules` does **not** appear anywhere in the vault's file explorer.
4. **Check the status line** from Phase 1 now shows the real project name and `SPEC` as the stage.
5. **Try to push directly to `main`** in the new repo and confirm branch protection rejects it.
6. **Delete the throwaway project's cloud resources** — GitHub repo, both Supabase projects, the Vercel project — so the test does not sit on the free-tier project cap.
