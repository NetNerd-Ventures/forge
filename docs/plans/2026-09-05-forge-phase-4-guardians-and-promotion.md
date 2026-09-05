# Forge Phase 4 — Guardians, Promotion, Adoption

> **For agentic workers:** Execute with `/plan-execute`. One `### Task N` at a time; tick `- [x]` only after that task's **Gate** passes and its output is shown.

**Goal:** Close the loop. Migrations get audited before they reach a database, deploys get verified with evidence rather than optimism, staging→production promotion becomes a single gated command, and existing repos can be brought onto the same rails.

**Architecture:** The two reviewing agents are read-only and evidence-producing — they report, they do not fix. `/promote` is a checklist executor that refuses to proceed on any failed precondition. `forge-adopt` reuses `project-brain`'s audit mode and only ever adds what is missing.

**Tech Stack:** bash 3.2, `jq`, `gh`, `supabase`, `vercel`, Claude Code subagents.

**Spec:** `docs/specs/2026-09-05-forge-design.md`

**Depends on:** Phase 3 complete.

## Global Constraints

- All Phase 1 and Phase 3 constraints apply.
- `supabase-guardian` and `deploy-verifier` are **read-only**: `tools: Read, Glob, Grep, Bash` with the body forbidding any write, any migration application, and any deploy. They produce findings; a human or the main session acts on them.
- Every finding must cite `path:line` or a concrete command output. A finding without evidence is not reported.
- `/promote` never runs a production migration itself. It opens the PR and points at the GitHub Actions production environment, which holds the manual approval.
- `forge-adopt` **never overwrites** an existing `CLAUDE.md`, `brain/` note, or `.claude/` file. It adds missing files and reports drift for a human to resolve.

## Non-goals

- No auto-rollback. Rollback stays a documented human runbook.
- No cross-project dashboard.

---

### Task 1: `supabase-guardian` agent

**Files:**
- Create: `forge/agents/supabase-guardian.md`
- Create: `forge/scripts/migration-facts.sh`
- Create: `test/test_migration_facts.sh`

**Interfaces:**
- Produces: `migration-facts.sh <root> [base-ref]` printing a machine-readable summary of the migrations added relative to `base-ref` (default `origin/staging`): file list, tables created, whether each has `enable row level security`, policies created, destructive statements found, and columns added without an index that are referenced in a policy. The agent reads this rather than re-parsing SQL by eye.

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_migration_facts.sh`:

```bash
FIX="$(mktemp -d)"; mkdir -p "$FIX/supabase/migrations" "$FIX/.forge"
jq -n '{project:"acme"}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b staging
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
git -C "$FIX" checkout -q -b feature/x

cat > "$FIX/supabase/migrations/20260101000000_good.sql" <<'SQL'
create table public.notes (id uuid primary key, owner uuid not null);
alter table public.notes enable row level security;
create policy "own notes" on public.notes for select using (owner = auth.uid());
SQL
cat > "$FIX/supabase/migrations/20260101000001_bad.sql" <<'SQL'
create table public.secrets (id uuid primary key);
drop table public.notes;
SQL
git -C "$FIX" add -A
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m migrations

OUT="$(bash forge/scripts/migration-facts.sh "$FIX" staging)"
assert_contains "$OUT" "20260101000000_good.sql" "lists the new migrations"
assert_contains "$OUT" "public.notes rls=yes" "detects RLS enabled"
assert_contains "$OUT" "public.secrets rls=no" "flags a table with no RLS"
assert_contains "$OUT" "destructive" "flags the drop table"
assert_contains "$OUT" "drop table public.notes" "quotes the destructive statement"

rm -rf "$FIX"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Implement `migration-facts.sh`** — `git diff --name-only --diff-filter=A <base>...HEAD -- supabase/migrations/` for the file list, then per file: grep `create table` for table names, check each against `enable row level security` anywhere in the same migration set, list `create policy` statements, and grep case-insensitively for `drop table`, `drop column`, `truncate`, `alter column .* type` as destructive. Output is plain lines, one fact per line, so the agent cannot misread a table.

- [ ] **Step 4: Write `forge/agents/supabase-guardian.md`** — frontmatter `name`, `description` ("review a migration before it is applied", triggers on migration changes and pre-merge), `tools: Read, Glob, Grep, Bash`. Body:
  1. Run `migration-facts.sh` and treat its output as the evidence base.
  2. Report findings in three ranked groups: **Blocking** (a table with no RLS; a policy that grants access without an owner or role predicate; a destructive statement with no corresponding decision record in `brain/Decisions/`), **Should fix** (a policy predicate on an unindexed column; a migration that is not idempotent), **Note** (naming and convention drift).
  3. For every table listed as `rls=no`, check whether a pgTAP test exists in `supabase/tests/`; a missing test is itself a blocking finding.
  4. Compare `supabase migration list` for the staging and production refs and report drift.
  5. **Never apply a migration, never write a file.** End with an explicit verdict line: `VERDICT: safe to merge` or `VERDICT: blocked — <n> blocking findings`.

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: supabase-guardian agent and migration fact extractor"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 2: `deploy-verifier` agent

**Files:**
- Create: `forge/agents/deploy-verifier.md`
- Create: `forge/scripts/deploy-facts.sh`
- Create: `test/test_deploy_facts.sh`

**Interfaces:**
- Produces: `deploy-facts.sh <root> <environment>` where environment is `staging` or `production`. Prints: the latest deployment URL and state, the build log tail on failure, the HTTP status of `/` and `/api/health`, the applied migration count for that environment's Supabase ref, and the git SHA deployed versus the branch head.

**Steps:**

- [ ] **Step 1: Write the failing test** — network calls are stubbed via `FORGE_FAKE_CLI`

`test/test_deploy_facts.sh`:

```bash
S=forge/scripts/deploy-facts.sh
assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "deploy-facts.sh is executable"
assert_contains "$(cat "$S")" "FORGE_FAKE_CLI" "supports a stub mode for testing"

FIX="$(mktemp -d)"; mkdir -p "$FIX/.forge"
jq -n '{project:"acme",supabase:{staging:"aaa",prod:"bbb"},vercel:{project:"acme"}}' > "$FIX/.forge/config.json"

OUT="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" staging)"
assert_contains "$OUT" "environment=staging" "names the environment"
assert_contains "$OUT" "supabase_ref=aaa" "uses the staging ref"
assert_contains "$OUT" "deployment_state=" "reports a deployment state"
assert_contains "$OUT" "health_status=" "reports a health check status"

OUT2="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" production)"
assert_contains "$OUT2" "supabase_ref=bbb" "uses the prod ref for production"

assert_eq "1" "$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" nonsense >/dev/null 2>&1; echo $?)" "rejects an unknown environment"

rm -rf "$FIX"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Implement `deploy-facts.sh`** — validates the environment argument against `staging|production`, reads the refs from `.forge/config.json`, then emits `key=value` lines. In `FORGE_FAKE_CLI=1` mode every external call returns a fixed stub so `make verify` needs no network and no credentials.

- [ ] **Step 4: Write `forge/agents/deploy-verifier.md`** — frontmatter with `tools: Read, Glob, Grep, Bash`. Body:
  1. Run `deploy-facts.sh` for the requested environment.
  2. Report pass/fail per check with the actual value observed, never a summary adjective. "health_status=200" not "health looks good".
  3. On a failed build, quote the last 30 lines of the build log.
  4. Compare the deployed SHA against the branch head and flag a stale deploy.
  5. Compare staging and production migration counts and flag drift.
  6. **Never redeploy, never promote, never write.** End with `VERDICT: staging verified` or `VERDICT: not verified — <reason>`.

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: deploy-verifier agent and deploy fact extractor"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 3: `/promote`

**Files:**
- Create: `forge/skills/promote/SKILL.md`
- Create: `forge/commands/promote.md`
- Create: `forge/scripts/promote-preflight.sh`
- Create: `test/test_promote.sh`

**Interfaces:**
- Produces: `promote-preflight.sh <root>` returning 0 only if **every** precondition holds, and printing one `ok:`/`FAIL:` line per check.

**Preconditions, all required:**
1. Current branch is `staging`.
2. Working tree is clean.
3. `staging` is not behind `origin/staging`.
4. `.forge/last-verify` is newer than every source file (gates fresh).
5. CI is green on the head of `staging` (`gh run list --branch staging --limit 1`).
6. No open plan in `docs/plans/` has unticked boxes.

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_promote.sh`:

```bash
P=forge/scripts/promote-preflight.sh
FIX="$(mktemp -d)"; mkdir -p "$FIX/.forge" "$FIX/docs/plans" "$FIX/src"
jq -n '{project:"acme",branches:{integration:"staging",production:"main"}}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b feature/x
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init

OUT="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"; RC=$?
assert_eq "1" "$RC" "fails when not on staging"
assert_contains "$OUT" "FAIL: branch" "says which check failed"

git -C "$FIX" checkout -q -b staging
printf -- '- [ ] unfinished\n' > "$FIX/docs/plans/2026-01-01-x.md"
git -C "$FIX" add -A; git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m plan
OUT2="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_contains "$OUT2" "FAIL: plan" "fails on an unfinished plan"

printf -- '- [x] finished\n' > "$FIX/docs/plans/2026-01-01-x.md"
git -C "$FIX" add -A; git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m done
touch "$FIX/.forge/last-verify"
OUT3="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"; RC3=$?
assert_eq "0" "$RC3" "passes when every precondition holds"
assert_eq "0" "$(printf '%s' "$OUT3" | grep -c 'FAIL:' || true)" "reports no failures when green"

echo "x" > "$FIX/src/dirty.ts"
OUT4="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_contains "$OUT4" "FAIL: working tree" "fails on a dirty tree"

rm -rf "$FIX"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Implement `promote-preflight.sh`** — runs all six checks, prints `ok:`/`FAIL:` per check, and returns 1 if any failed. It must run **every** check before returning, so one run tells you everything that is wrong, not just the first thing. `FORGE_SKIP_CI=1` skips check 5 for offline testing.

- [ ] **Step 4: Write `forge/skills/promote/SKILL.md`** — frontmatter `name: promote`, `disable-model-invocation: true`, description naming the triggers ("promote to production", "/promote", "ship it"). Body:
  1. Run `promote-preflight.sh`. On any failure, print the failed checks and **stop**. Never offer to skip a check.
  2. Delegate to `deploy-verifier` for `staging`. Stop on `VERDICT: not verified`.
  3. Delegate to `supabase-guardian` with base `origin/main`. Stop on any blocking finding.
  4. Show the human the migration diff and the commit list that is about to reach production, and ask for explicit confirmation.
  5. Open the PR: `gh pr create --base main --head staging` with a body listing the commits, the migrations, and both verdicts.
  6. Print the runbook link (`docs/runbooks/promote-to-production.md`) and state plainly that the production migration runs only after the GitHub Actions `production` environment approval — this skill does not apply it.

- [ ] **Step 5: Write `forge/commands/promote.md`** invoking the skill.

- [ ] **Step 6: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 7: Commit**

```bash
git add -A && git commit -m "feat: /promote with a six-check preflight"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 4: `/forge-adopt`

**Files:**
- Create: `forge/skills/forge-adopt/SKILL.md`
- Create: `forge/commands/forge-adopt.md`
- Create: `forge/scripts/adopt-audit.sh`
- Create: `test/test_adopt.sh`

**Interfaces:**
- Produces: `adopt-audit.sh <root>` printing one `present:`/`missing:` line per forge layer, and never modifying anything.

**Layers audited:** `CLAUDE.md`, `.claude/rules/`, `.claude/settings.json`, `brain/CONTEXT.md`, `brain/STATE.md`, `brain/Decisions/`, `docs/specs/`, `docs/plans/`, `docs/runbooks/`, `.forge/config.json`, `.forge/local.json`, `supabase/`, the six `package.json` scripts, the three GitHub workflows, and the vault folder.

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_adopt.sh`:

```bash
A=forge/scripts/adopt-audit.sh
FIX="$(mktemp -d)"
printf '# Existing\n\nDo not overwrite me.\n' > "$FIX/CLAUDE.md"
mkdir -p "$FIX/docs/plans"

OUT="$(bash "$A" "$FIX")"
assert_contains "$OUT" "present: CLAUDE.md"     "detects an existing CLAUDE.md"
assert_contains "$OUT" "present: docs/plans"    "detects an existing docs/plans"
assert_contains "$OUT" "missing: brain/CONTEXT.md" "detects a missing brain"
assert_contains "$OUT" "missing: .forge/config.json" "detects a missing forge config"

# The audit must be strictly read-only
BEFORE="$(md5 -q "$FIX/CLAUDE.md")"
bash "$A" "$FIX" >/dev/null
assert_eq "$BEFORE" "$(md5 -q "$FIX/CLAUDE.md")" "audit never modifies a file"
assert_eq "0" "$([ -d "$FIX/brain" ] && echo 1 || echo 0)" "audit never creates a directory"

rm -rf "$FIX"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Implement `adopt-audit.sh`** — pure read-only existence checks, one line per layer.

- [ ] **Step 4: Write `forge/skills/forge-adopt/SKILL.md`** — frontmatter `name: forge-adopt`, `argument-hint: "[path to repo, or omit for cwd]"`, `disable-model-invocation: true`. Body:
  1. Run `adopt-audit.sh` and show the full present/missing table.
  2. Invoke `project-brain` in **AUDIT** mode for anything already present. Never INIT over an existing setup — a stale-but-true `CLAUDE.md` is the only record of why things are the way they are.
  3. Propose a numbered list of additions, each with the file it would create, and get approval for the set before writing anything.
  4. Add only the approved missing layers, using the Phase 2 templates. Never touch an existing file; where a template conflicts with reality, write the template content to `<file>.forge-proposed` and report it for a human to merge.
  5. For an existing repo whose environments differ from the forge model (single Supabase project, `develop` branch, npm instead of pnpm), record the deviation in `.forge/config.json` and in `brain/Decisions/` rather than forcing a migration.
  6. Bootstrap the vault folder and offer to backfill the MOC from git history.
  7. Print what changed and what a human still needs to do.

- [ ] **Step 5: Write `forge/commands/forge-adopt.md`** invoking the skill with `$ARGUMENTS`.

- [ ] **Step 6: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 7: Commit**

```bash
git add -A && git commit -m "feat: /forge-adopt with read-only audit and non-destructive backfill"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 5: Documentation and 1.0.0

**Files:**
- Modify: `README.md`
- Create: `docs/runbooks/forge-maintenance.md`
- Modify: `forge/.claude-plugin/plugin.json`
- Create: `test/test_docs.sh`

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_docs.sh`:

```bash
R=README.md
for c in forge-init forge-adopt wrap promote; do
  assert_contains "$(cat "$R")" "/$c" "README documents /$c"
done
for a in spec-interviewer supabase-guardian deploy-verifier vault-librarian; do
  assert_contains "$(cat "$R")" "$a" "README documents the $a agent"
done
assert_contains "$(cat "$R")" "free tier" "README carries the Supabase cost warning"
assert_eq "1.0.0" "$(jq -r '.version' forge/.claude-plugin/plugin.json)" "version is 1.0.0"

# Every skill, agent and command on disk must be documented
for f in forge/skills/*/SKILL.md; do
  n="$(basename "$(dirname "$f")")"
  assert_contains "$(cat "$R")" "$n" "README documents the $n skill"
done
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Rewrite `README.md`** with: what forge is; install; the four commands; the four agents; the five hooks and exactly what each blocks or captures; the three-layer knowledge model; the environment table; the six gate commands; the Supabase free-tier cost warning; and a Development section covering `make verify`.

- [ ] **Step 4: Write `docs/runbooks/forge-maintenance.md`** — how to release a new version (bump, tag, push, `/plugin update forge`), how to re-run the status line installer after an upgrade, how to debug a hook that is not firing (`/hooks`, `claude --debug`), and how to roll back a bad plugin version.

- [ ] **Step 5: Bump to 1.0.0, run the full suite, tag and push**

```bash
jq '.version="1.0.0"' forge/.claude-plugin/plugin.json > /tmp/p && mv /tmp/p forge/.claude-plugin/plugin.json
make verify
git add -A && git commit -m "docs: complete README and maintenance runbook; release 1.0.0"
git tag -a v1.0.0 -m "forge 1.0.0" && git push && git push --tags
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify && git describe --tags --exact-match HEAD
```

---

## Post-merge verification

1. **Run `supabase-guardian` against a deliberately bad migration** — a table with no RLS and a `drop table`. Confirm both are reported as blocking, with the SQL quoted, and that the agent wrote nothing.
2. **Run `deploy-verifier` against the real staging environment.** Confirm every check reports an actual observed value, not an adjective.
3. **Run `/promote` on a project that is deliberately not ready** (dirty tree, unfinished plan). Confirm it stops, lists every failing check in one pass, and does not offer to skip any.
4. **Run `/promote` for real** on a ready project. Confirm the PR is created, the production migration does **not** run until you approve the GitHub environment, and the runbook link is printed.
5. **Run `/forge-adopt` on `~/Development/AI/InvoiceTool` or `~/Development/AI/hermes`.** Confirm the existing `CLAUDE.md` is untouched, conflicts land as `.forge-proposed` files, and the audit table matches what is actually in the repo.
6. **Reinstall from the tag** (`/plugin update forge`) and confirm every command, agent and hook is present after a restart.
7. **Re-run the status line installer** and confirm it still reports the correct stage now that `/promote` and the plan conventions are in place.
