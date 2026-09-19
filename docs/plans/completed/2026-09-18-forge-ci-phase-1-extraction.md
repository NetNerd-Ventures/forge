# forge-ci Phase 1: extract the pipeline into reusable workflows

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A public repo `NetNerd-Ventures/forge-ci` tagged `v1.0.0` whose `workflow_call` workflows, scripts and ruleset templates reproduce the LolliForce `andy/pipeline` pipeline with every LolliForce-specific value turned into an input.

**Architecture:** Each stage of the pipeline (gates, open-pr, cross-model-review, migrate, deploy-status, promote) is one reusable workflow that takes explicit `inputs` and `secrets`, checks out `forge-ci` itself at the `forge-ci-ref` input into `.forge-ci/`, and runs the scripts from there against the caller's checkout. Scripts read paths from env/args, never from their own location. A fixture consumer repo under `test/fixtures/` holds hand-written callers for both modes and is what `self-test.yml` lints.

**Tech Stack:** GitHub Actions (`workflow_call`), bash (`set -euo pipefail`), Node 22 (no npm dependencies; tests are plain `node test/_test-*.cjs` assertion harnesses), `actionlint`, `shellcheck`, `jq`, `gh`, `psql`.

**Spec:** `docs/specs/2026-09-18-forge-ci-pipeline-design.md` (this repo). Source material: LolliForce `~/Development/js/lolliforce/platform`, branch `andy/pipeline`, and its plan `docs/superpowers/plans/2026-09-14-pr-gated-deploy-pipeline.md`.

## Global Constraints

- Repo location during this plan: `~/Development/js/forge-ci`. Remote: `NetNerd-Ventures/forge-ci`, **public** (private reusable workflows cannot be called across owners; `andybass/*` repos must be able to call it before any transfer).
- Node `22`; actions pinned to the SHAs `andy/pipeline` uses: `actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09` (v5), `actions/setup-node@a0853c24544627f65ddf259abe73b1d18a591444` (v5), `actions/create-github-app-token@bcd2ba49218906704ab6c1aa796996da409d3eb1` (v3.2.0), `dorny/paths-filter@0e4a8c6effa4802afeda77dc8d303f8176d7dfad` (v3), `actions/github-script@ed597411d8f924073f98dfc5c65a23a2325f34cd` (v8).
- No `${{ }}` expression inside a `run:` block; event data reaches shell only through `env:`. Jobs default to `permissions: contents: read`. Writes that must trigger other workflows (opening a PR, enabling auto-merge, refreshing the promote PR) use a token minted from the App; the review's sticky comment uses `GITHUB_TOKEN` with `pull-requests: write`, as the source does.
- Every reusable workflow declares `inputs.forge-ci-ref` (string, required) and checks out `NetNerd-Ventures/forge-ci` at that ref into `.forge-ci/` before using any script. Scripts locate the consumer through `REPO_ROOT` (env, default `process.cwd()`/`$PWD`), never through their own location.
- Check-run names for jobs in a called workflow are `<caller job id> / <callee job name>`. Caller job ids are therefore fixed: `gates` for `gates.yml`, `review` for `cross-model-review.yml`. Callee job names are fixed too, so the required-check contexts are exactly: `gates / typecheck`, `gates / unit tests`, `gates / migration drift`, `gates / gitleaks`, `gates / actionlint`, `review / cross-model review`. Task 13 verifies these against live check-runs before tagging.
- Secrets are passed explicitly by the caller, with one exception: `migrate.yml` reads the environment-scoped `secrets.DATABASE_URL` itself (only the callee job selects the `staging-db`/`production-db` environment, so a caller cannot forward it); its caller uses `secrets: inherit`.
- Zero occurrences of `lolliforce`, `LolliForce`, `LF_CI_APP`, `agency-admin`, `agency-portal`, `jr-law`, `platform/supabase`, `@lolliforce/ui` anywhere in the repo except `CHANGELOG.md` (Task 13 gate).
- Secrets are named in the plan by name only; no value is ever printed.
- Commit prefixes: `feat:`, `fix:`, `test:`, `docs:`, `ci:`, `chore:`. Commits happen inside `~/Development/js/forge-ci`; the push in Task 13 prompts.
- Source extraction command used throughout: `LF=~/Development/js/lolliforce/platform; git -C "$LF" show andy/pipeline:<path>`.

---

### Task 1: Repo skeleton, test runner, self-test workflow

**Files:**
- Create: `~/Development/js/forge-ci/.gitignore`, `README.md`, `CHANGELOG.md`, `test/run.sh`, `test/lib.sh`, `.github/workflows/self-test.yml`, `.actionlint.yaml`

**Interfaces:**
- Produces: `test/run.sh` runs every `test/_test-*.cjs` with `node` and every `test/test_*.sh` with `bash`, exits non-zero if any fails. `test/lib.sh` exports `assert_eq <expected> <actual> <label>`, `assert_contains <haystack> <needle> <label>`, `assert_file <path> <label>` and counters `FORGE_CI_TESTS_RUN`, `FORGE_CI_TESTS_FAILED`, matching `forge/test/lib.sh` conventions in the plugin repo.

- [x] **Step 1: Create the repo**

```bash
mkdir -p ~/Development/js/forge-ci && cd ~/Development/js/forge-ci
git init -b main
mkdir -p .github/workflows scripts rulesets test/fixtures
printf 'node_modules/\n*.log\n.DS_Store\n' > .gitignore
```

- [x] **Step 2: Write `test/lib.sh`**

```bash
#!/usr/bin/env bash
# Shared assertions for test/test_*.sh. Sourced, not executed.
FORGE_CI_TESTS_RUN=0
FORGE_CI_TESTS_FAILED=0

_pass() { FORGE_CI_TESTS_RUN=$((FORGE_CI_TESTS_RUN + 1)); }
_fail() {
  FORGE_CI_TESTS_RUN=$((FORGE_CI_TESTS_RUN + 1))
  FORGE_CI_TESTS_FAILED=$((FORGE_CI_TESTS_FAILED + 1))
  printf '  FAIL %s\n' "$1" >&2
}

assert_eq() { # expected actual label
  if [ "$1" = "$2" ]; then _pass; else _fail "$3: expected '$1', got '$2'"; fi
}
assert_contains() { # haystack needle label
  case "$1" in *"$2"*) _pass ;; *) _fail "$3: '$2' not found" ;; esac
}
assert_file() { # path label
  if [ -f "$1" ]; then _pass; else _fail "$2: missing $1"; fi
}
```

- [x] **Step 3: Write `test/run.sh`**

```bash
#!/usr/bin/env bash
# Runs every JS harness and every shell test. No npm, no framework.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
status=0

for f in test/_test-*.cjs; do
  [ -f "$f" ] || continue
  printf '%s\n' "$f"
  node "$f" || status=1
done

# shellcheck source=test/lib.sh
. test/lib.sh
for f in test/test_*.sh; do
  [ -f "$f" ] || continue
  printf '%s\n' "$f"
  # shellcheck disable=SC1090
  . "$f"
done
printf '\n%d shell assertions, %d failed\n' "$FORGE_CI_TESTS_RUN" "$FORGE_CI_TESTS_FAILED"
[ "$FORGE_CI_TESTS_FAILED" -eq 0 ] || status=1
exit "$status"
```

- [x] **Step 4: Write `.github/workflows/self-test.yml`**

```yaml
name: self-test

on:
  push:
  pull_request:

permissions:
  contents: read

jobs:
  lint:
    name: actionlint + shellcheck
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
      - name: actionlint
        run: |
          set -euo pipefail
          bash <(curl -fsSL https://raw.githubusercontent.com/rhysd/actionlint/v1.7.7/scripts/download-actionlint.bash) 1.7.7 "$RUNNER_TEMP"
          "$RUNNER_TEMP/actionlint" -color .github/workflows/*.yml test/fixtures/*/.github/workflows/*.yml
      - name: shellcheck
        run: |
          set -euo pipefail
          sudo apt-get install -y shellcheck >/dev/null
          shellcheck -x scripts/*.sh test/*.sh
  test:
    name: unit tests
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
      - uses: actions/setup-node@a0853c24544627f65ddf259abe73b1d18a591444 # v5
        with:
          node-version: '22'
      - run: bash test/run.sh
```

- [x] **Step 5: Write `.actionlint.yaml`, `README.md` stub, `CHANGELOG.md`**

`.actionlint.yaml`:
```yaml
self-hosted-runner:
  labels: []
```

`README.md` (stub; Task 13 completes it):
```markdown
# forge-ci

Reusable GitHub Actions workflows and scripts for the forge deploy pipeline.
Consumers are generated by the `forge` Claude Code plugin; see `docs/specs/2026-09-18-forge-ci-pipeline-design.md` there.
```

`CHANGELOG.md`:
```markdown
# Changelog

## Unreleased
- Extracted from LolliForce `andy/pipeline` (2026-09-18).
```

- [x] **Step 6: Run the gate**

Run: `cd ~/Development/js/forge-ci && bash test/run.sh && actionlint .github/workflows/*.yml && shellcheck -x test/*.sh && echo GATE-OK`
Expected: `0 shell assertions, 0 failed` then `GATE-OK`.

- [x] **Step 7: Commit**

```bash
git add -A && git commit -m "chore: repo skeleton, test runner and self-test workflow"
```

**Gate:** `cd ~/Development/js/forge-ci && bash test/run.sh && actionlint .github/workflows/*.yml && shellcheck -x test/*.sh && echo GATE-OK`

---

### Task 2: `scripts/migrate.sh` with paths from the environment

**Files:**
- Create: `scripts/migrate.sh` (from `andy/pipeline:scripts/migrate.sh`), `test/_test-migrate-sh.cjs` (from `andy/pipeline:platform/agency-admin/scripts/_test-migrate-sh.cjs`)

**Interfaces:**
- Produces: `scripts/migrate.sh [staging|production] [--dry-run] [--bootstrap] [--yes] [--json]`. Env: `DATABASE_URL` (required in CI), `REPO_ROOT` (default `$PWD`), `MIGRATIONS_DIR` (relative to `REPO_ROOT`, default `supabase/migrations`), `MIGRATE_ENV_FILE` (local fallback for credentials, default `$REPO_ROOT/scripts/.env.$TARGET`), `MIGRATION_LEDGER_TABLE` (default `_migration_log`). Behaviour otherwise unchanged from the source, plus one fix: when `MIGRATIONS_DIR` does not exist under `REPO_ROOT` the script exits 2 with `Migrations directory not found: <path>` instead of exiting 0.

- [x] **Step 1: Copy the source files**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:scripts/migrate.sh > scripts/migrate.sh
git -C "$LF" show andy/pipeline:platform/agency-admin/scripts/_test-migrate-sh.cjs > test/_test-migrate-sh.cjs
chmod +x scripts/migrate.sh
```

- [x] **Step 2: Write the failing tests for the new env contract**

Append to `test/_test-migrate-sh.cjs`, before its final summary/exit block (the harness pattern is `check(label, condition)` style assertions with a counter; reuse whatever helper the file defines — read its top 60 lines first):

```js
// --- forge-ci: paths come from the environment, never from the script location ---
{
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'migrate-env-'));
  fs.mkdirSync(path.join(root, 'db', 'migrations'), { recursive: true });
  fs.writeFileSync(path.join(root, 'db', 'migrations', '001_init.sql'), 'select 1;');
  const r = spawnSync('bash', [SCRIPT, 'staging', '--dry-run', '--json'], {
    env: { ...process.env, REPO_ROOT: root, MIGRATIONS_DIR: 'db/migrations', DATABASE_URL: 'postgres://x', PATH: fakePsqlPath },
    encoding: 'utf8',
  });
  // migrate.sh does `exec 1>&2`: human output goes to stderr, the JSON line to fd 3 -> stdout.
  check('MIGRATIONS_DIR is honoured (dry-run JSON reports one pending)', r.status === 0 && r.stdout.includes('"pending_before":1'));
  check('MIGRATIONS_DIR is honoured (pending file named on stderr)', r.stderr.includes('001_init.sql'));
}
{
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'migrate-missing-'));
  const r = spawnSync('bash', [SCRIPT, 'staging', '--dry-run'], {
    env: { ...process.env, REPO_ROOT: root, DATABASE_URL: 'postgres://x' },
    encoding: 'utf8',
  });
  check('missing migrations dir exits 2', r.status === 2);
  check('missing migrations dir names the path', r.stderr.includes('Migrations directory not found'));
}
```

`fakePsqlPath` is whatever the existing harness already uses to stub `psql` (it "logs the assertions read back" per its header comment); reuse that variable name. If the harness names it differently, use its name and note it in the commit body.

- [x] **Step 3: Fix the harness paths and run to see the new checks fail**

In `test/_test-migrate-sh.cjs` change `const ROOT = path.resolve(__dirname, '..', '..', '..');` to `const ROOT = path.resolve(__dirname, '..');`. Any fixture the harness creates under `platform/supabase/migrations` becomes `supabase/migrations` (the new default).

Run: `node test/_test-migrate-sh.cjs; echo "exit=$?"`
Expected: the two new checks fail (`MIGRATIONS_DIR is honoured` and `missing migrations dir exits 2`), exit non-zero.

- [x] **Step 4: Parameterise `scripts/migrate.sh`**

Replace lines 19-22 of the copied file:
```bash
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MIGRATIONS_DIR="$REPO_ROOT/platform/supabase/migrations"
LOGS_DIR="$SCRIPT_DIR/logs"
```
with:
```bash
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="${REPO_ROOT:-$PWD}"
MIGRATIONS_DIR="$REPO_ROOT/${MIGRATIONS_DIR:-supabase/migrations}"
LOGS_DIR="${MIGRATE_LOGS_DIR:-$REPO_ROOT/scripts/logs}"
LEDGER_TABLE="${MIGRATION_LEDGER_TABLE:-_migration_log}"
```
Replace `ENV_FILE="$SCRIPT_DIR/.env.$TARGET"` with `ENV_FILE="${MIGRATE_ENV_FILE:-$REPO_ROOT/scripts/.env.$TARGET}"`.
Replace every literal `_migration_log` in SQL strings with `$LEDGER_TABLE` (`grep -n _migration_log scripts/migrate.sh` lists them).
Immediately after the argument parsing block (after the `if [[ -z "$TARGET" ]]` usage check), add:
```bash
if [[ ! -d "$MIGRATIONS_DIR" ]]; then
  echo -e "${RED}Migrations directory not found: $MIGRATIONS_DIR${NC}" >&2
  exit 2
fi
```
Update the header comment usage block to document `REPO_ROOT`, `MIGRATIONS_DIR`, `MIGRATE_ENV_FILE`, `MIGRATION_LEDGER_TABLE`.

- [x] **Step 5: Run the tests**

Run: `node test/_test-migrate-sh.cjs && shellcheck -x scripts/migrate.sh && echo OK`
Expected: all checks pass, `OK`.

- [x] **Step 6: Commit**

```bash
git add scripts/migrate.sh test/_test-migrate-sh.cjs
git commit -m "feat: migrate.sh reads REPO_ROOT and MIGRATIONS_DIR; refuses a missing migrations dir"
```

**Gate:** `cd ~/Development/js/forge-ci && node test/_test-migrate-sh.cjs && shellcheck -x scripts/migrate.sh && echo GATE-OK`

---

### Task 3: `scripts/check-migration-drift.cjs`

**Files:**
- Create: `scripts/check-migration-drift.cjs` (from `andy/pipeline:scripts/check-migration-drift.cjs`), `test/_test-check-migration-drift.cjs` (from `andy/pipeline:platform/agency-admin/scripts/_test-check-migration-drift.cjs`)

**Interfaces:**
- Produces: `node scripts/check-migration-drift.cjs [--check-db] [--strict]`. Env: `REPO_ROOT` (default `process.cwd()`), `MIGRATIONS_DIR` (default `supabase/migrations`), `MIGRATION_LEDGER_TABLE` (default `_migration_log`), `DATABASE_URL` with `--check-db`. Exit 2 with `Migrations directory not found: <path>` when the directory is absent.

- [x] **Step 1: Copy and re-root**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:scripts/check-migration-drift.cjs > scripts/check-migration-drift.cjs
git -C "$LF" show andy/pipeline:platform/agency-admin/scripts/_test-check-migration-drift.cjs > test/_test-check-migration-drift.cjs
grep -n "platform/supabase\|__dirname\|_migration_log" scripts/check-migration-drift.cjs test/_test-check-migration-drift.cjs
```
In the test, change the `ROOT` derivation to `path.resolve(__dirname, '..')` and any `platform/supabase/migrations` fixture path to `supabase/migrations`.

- [x] **Step 2: Add failing tests**

Append to `test/_test-check-migration-drift.cjs` using its existing assertion helper:
```js
// --- forge-ci: env-driven paths ---
{
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'drift-env-'));
  fs.mkdirSync(path.join(root, 'db', 'mig'), { recursive: true });
  fs.writeFileSync(path.join(root, 'db', 'mig', '001_a.sql'), '');
  fs.writeFileSync(path.join(root, 'db', 'mig', '002_b.sql'), '');
  const r = spawnSync(process.execPath, [SCRIPT], { env: { ...process.env, REPO_ROOT: root, MIGRATIONS_DIR: 'db/mig' }, encoding: 'utf8' });
  check('MIGRATIONS_DIR honoured: two files, no drift', r.status === 0 && r.stdout.includes('2'));
}
{
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'drift-missing-'));
  const r = spawnSync(process.execPath, [SCRIPT], { env: { ...process.env, REPO_ROOT: root }, encoding: 'utf8' });
  check('missing dir exits 2', r.status === 2 && r.stderr.includes('Migrations directory not found'));
}
```
Run: `node test/_test-check-migration-drift.cjs; echo "exit=$?"` — expected: the two new checks fail.

- [x] **Step 3: Implement**

At the top of `scripts/check-migration-drift.cjs`, replace the hardcoded directory with:
```js
const REPO_ROOT = process.env.REPO_ROOT || process.cwd();
const MIGRATIONS_DIR = path.join(REPO_ROOT, process.env.MIGRATIONS_DIR || 'supabase/migrations');
const LEDGER_TABLE = process.env.MIGRATION_LEDGER_TABLE || '_migration_log';
if (!fs.existsSync(MIGRATIONS_DIR)) {
  console.error(`Migrations directory not found: ${MIGRATIONS_DIR}`);
  process.exit(2);
}
```
Change `const LEDGER_QUERY = 'select filename from _migration_log order by migration_number';` to use `${LEDGER_TABLE}` via a template string, and the two error-message SQL snippets likewise.

- [x] **Step 4: Run**

Run: `node test/_test-check-migration-drift.cjs && echo OK`
Expected: all pass.

- [x] **Step 5: Commit**

```bash
git add scripts/check-migration-drift.cjs test/_test-check-migration-drift.cjs
git commit -m "feat: check-migration-drift reads REPO_ROOT, MIGRATIONS_DIR and the ledger table from env"
```

**Gate:** `cd ~/Development/js/forge-ci && node test/_test-check-migration-drift.cjs && echo GATE-OK`

---

### Task 4: `scripts/cross-model-review.mjs` with `--config` and `--advisory`

**Files:**
- Create: `scripts/cross-model-review.mjs`, `scripts/cross-model-review.config.json` (both from `andy/pipeline:scripts/`), `test/_test-cross-model-review.cjs` (from `andy/pipeline:platform/agency-admin/scripts/_test-cross-model-review.cjs`)

**Interfaces:**
- Produces: `node scripts/cross-model-review.mjs [--dry-run] [--base <ref>] [--config <path>] [--advisory]`. Existing env contract unchanged (`GITHUB_TOKEN`, `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `XAI_API_KEY`, `GITHUB_REPOSITORY`, `PR_NUMBER`, `PR_TITLE`, `PR_BODY`, `PR_LABELS`, `EVENT_NAME`, `ACTOR`). `--config` defaults to the file beside the script. `--advisory`: the sticky comment is still posted and the step summary written, but the process exits 0 regardless of verdict, and the comment header carries the line `_Advisory mode: this review does not block the merge._`. `evaluateVerdict` gains an `advisory` boolean in its argument object; the verdict shape stays `{ pass, blocking (count), overridden, skipModel, reason }` plus `advisory: true|false`. In advisory mode `pass` is forced to `true` after the normal computation and `reason` is kept (so `DIFF_TOO_LARGE` and override reasons still print), and the process exit code is `pass ? 0 : 1` exactly as the source. Git runs against `REPO_ROOT` (env, default `process.cwd()`), not the script's parent directory; `loadConfig` stays script-relative.

- [x] **Step 1: Copy**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:scripts/cross-model-review.mjs > scripts/cross-model-review.mjs
git -C "$LF" show andy/pipeline:scripts/cross-model-review.config.json > scripts/cross-model-review.config.json
git -C "$LF" show andy/pipeline:platform/agency-admin/scripts/_test-cross-model-review.cjs > test/_test-cross-model-review.cjs
grep -n "import(\|require(\|resolve(__dirname" test/_test-cross-model-review.cjs | head
```
Re-root the harness: its import path for the script becomes `path.resolve(__dirname, '..', 'scripts', 'cross-model-review.mjs')`.

- [x] **Step 2: Failing tests**

Append, in the harness's style (it uses dynamic `import()` of the ESM module; add inside the same async block):
```js
// --- forge-ci: advisory mode, config path, REPO_ROOT ---
{
  const crit = [{ severity: 'critical', title: 'x' }];
  const v = mod.evaluateVerdict({ findings: crit, labels: [], event: 'opened', actor: 'a', advisory: true });
  check('advisory: critical finding still counted', v.blocking === 1);
  check('advisory: verdict passes anyway', v.pass === true && v.advisory === true);
  const v2 = mod.evaluateVerdict({ findings: crit, labels: [], event: 'opened', actor: 'a' });
  check('required: critical finding fails', v2.pass === false && v2.blocking === 1 && v2.advisory === false);
  const v3 = mod.evaluateVerdict({ findings: crit, labels: ['review-override'], event: 'synchronize', actor: 'a' });
  check('required: override still passes', v3.pass === true && v3.overridden === true);
  const c = mod.renderComment({ reviewer: 'openai', authors: ['anthropic'], findings: crit, wouldDoDifferently: '', verdict: v, note: '' });
  check('advisory: comment says so', c.includes('Advisory mode: this review does not block the merge.'));
  const c2 = mod.renderComment({ reviewer: 'openai', authors: ['anthropic'], findings: crit, wouldDoDifferently: '', verdict: v2, note: '' });
  check('required: comment has no advisory line', !c2.includes('Advisory mode'));
  const cfgPath = path.join(os.tmpdir(), 'cmr-cfg.json');
  fs.writeFileSync(cfgPath, JSON.stringify({ ...mod.loadConfig(), diffCapBytes: 7 }));
  check('--config: loadConfig reads the given path', mod.loadConfig(cfgPath).diffCapBytes === 7);
  const args = mod.parseArgs(['--advisory', '--config', cfgPath, '--base', 'origin/main']);
  check('parseArgs: advisory + config + base', args.advisory === true && args.config === cfgPath && args.base === 'origin/main');
}
{
  // Git must run against the consumer (REPO_ROOT), not against forge-ci's own tree.
  const consumer = fs.mkdtempSync(path.join(os.tmpdir(), 'cmr-consumer-'));
  spawnSync('git', ['init', '-q', '-b', 'main'], { cwd: consumer });
  fs.writeFileSync(path.join(consumer, 'CLAUDE.md'), '# rules\n');
  spawnSync('git', ['-c', 'user.email=t@t', '-c', 'user.name=t', 'add', '.'], { cwd: consumer });
  spawnSync('git', ['-c', 'user.email=t@t', '-c', 'user.name=t', 'commit', '-qm', 'init'], { cwd: consumer });
  const r = spawnSync(process.execPath, [SCRIPT, '--dry-run', '--base', 'HEAD'], {
    cwd: path.join(os.tmpdir()), env: { ...process.env, REPO_ROOT: consumer }, encoding: 'utf8',
  });
  check('REPO_ROOT: dry-run runs git in the consumer', r.status === 0 && r.stdout.includes('base:            HEAD'));
}
```
Run: `node test/_test-cross-model-review.cjs; echo "exit=$?"` — expected: new checks fail (`parseArgs` is not exported yet; `advisory` undefined; the REPO_ROOT run fails because git runs in forge-ci's parent).

- [x] **Step 3: Implement**

In `scripts/cross-model-review.mjs`:
1. `export function parseArgs(argv)` (currently unexported): add `advisory: false, config: null` to `out`; handle `--advisory` (`out.advisory = true`) and `--config` (`out.config = argv[++i]`, throw `--config needs a path` if missing).
2. Line 36: `const ROOT = path.resolve(HERE, '..');` → `const ROOT = process.env.REPO_ROOT || process.cwd();`. `git()` keeps `cwd: ROOT`. `loadConfig`'s default path still uses `HERE`.
3. `evaluateVerdict({ findings, labels, event, actor, advisory = false })`: compute `result` exactly as today (every existing `return` becomes an assignment to `result`), then `return { ...result, advisory, pass: advisory ? true : result.pass };`. `blocking` stays the count; `reason` is untouched so `DIFF_TOO_LARGE`, override and "review did not run" reasons still print.
4. `renderComment`: when `verdict.advisory === true`, append `\n\n_Advisory mode: this review does not block the merge._` before the closing sticky marker.
5. `main`: `const config = loadConfig(args.config || undefined)`; pass `advisory: args.advisory` into every `evaluateVerdict` call (including the "the review did not run" fallback verdict at ~line 597, which becomes `pass: args.advisory`); the exit code stays `verdict.pass ? 0 : 1`.
6. `isEntry` guard stays so the harness can import without running.

- [x] **Step 4: Run**

Run: `node test/_test-cross-model-review.cjs && node scripts/cross-model-review.mjs --dry-run --base HEAD --advisory; echo "exit=$?"`
Expected: all checks pass; dry-run prints `base: HEAD` and exits 0.

- [x] **Step 5: Commit**

```bash
git add scripts/cross-model-review.mjs scripts/cross-model-review.config.json test/_test-cross-model-review.cjs
git commit -m "feat: cross-model review takes --config and --advisory"
```

**Gate:** `cd ~/Development/js/forge-ci && node test/_test-cross-model-review.cjs && echo GATE-OK`

---

### Task 5: `scripts/wait-for-vercel-deploy.cjs` with project and team from args

**Files:**
- Create: `scripts/wait-for-vercel-deploy.cjs` (from `andy/pipeline:scripts/wait-for-vercel-deploy.cjs`), `test/_test-wait-for-vercel-deploy.cjs` (from `andy/pipeline:platform/agency-admin/scripts/_test-wait-for-vercel-deploy.cjs`)

**Interfaces:**
- Produces: `node scripts/wait-for-vercel-deploy.cjs --sha <sha> --project-id <prj_…> --team-id <team_…> --target <production|preview> --paths <comma-separated repo paths> [--base <sha>]`. Env `VERCEL_TOKEN`, `REPO_ROOT` (default `process.cwd()`; git diffs run there). The `PROJECTS` name→id map, `TEAM_ID` constant and `appPaths()` are removed; `--project` (name) is gone. `--paths` replaces `appPaths()`: the ignored-build decision (`diffEmpty()`) diffs exactly these paths between `--base` and `--sha`.

- [x] **Step 1: Copy and inspect**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:scripts/wait-for-vercel-deploy.cjs > scripts/wait-for-vercel-deploy.cjs
git -C "$LF" show andy/pipeline:platform/agency-admin/scripts/_test-wait-for-vercel-deploy.cjs > test/_test-wait-for-vercel-deploy.cjs
grep -n "PROJECTS\|TEAM_ID\|--project" scripts/wait-for-vercel-deploy.cjs test/_test-wait-for-vercel-deploy.cjs
```
Re-root the harness (`ROOT`/script path → `path.resolve(__dirname, '..', 'scripts', 'wait-for-vercel-deploy.cjs')`); replace every `--project <name>` in its spawn args with `--project-id prj_test --team-id team_test`.

- [x] **Step 2: Failing test**

Append in the harness style:
```js
{
  const r = spawnSync(process.execPath, [SCRIPT, '--sha', 'abc', '--target', 'production'], { env: { ...process.env, VERCEL_TOKEN: 't' }, encoding: 'utf8' });
  check('missing --project-id is an error', r.status !== 0 && r.stderr.includes('--project-id'));
  const r2 = spawnSync(process.execPath, [SCRIPT, '--sha', 'abc', '--target', 'production', '--project-id', 'p', '--team-id', 't'], { env: { ...process.env, VERCEL_TOKEN: 't' }, encoding: 'utf8' });
  check('missing --paths is an error', r2.status !== 0 && r2.stderr.includes('--paths'));
  const q = mod.buildQuery({ projectId: 'prj_1', teamId: 'team_1', sha: 'abc', target: 'preview' });
  check('query carries projectId and teamId verbatim', q.get('projectId') === 'prj_1' && q.get('teamId') === 'team_1');
  check('parseArgs splits --paths', JSON.stringify(mod.parseArgs(['--sha','a','--target','preview','--project-id','p','--team-id','t','--paths','apps/web/,package.json']).paths) === '["apps/web/","package.json"]');
}
{
  // The ignored-build decision must diff the given paths inside REPO_ROOT.
  const consumer = fs.mkdtempSync(path.join(os.tmpdir(), 'wfv-consumer-'));
  const g = (...a) => spawnSync('git', ['-c', 'user.email=t@t', '-c', 'user.name=t', ...a], { cwd: consumer, encoding: 'utf8' });
  g('init', '-q', '-b', 'main');
  fs.mkdirSync(path.join(consumer, 'apps', 'web'), { recursive: true });
  fs.writeFileSync(path.join(consumer, 'apps', 'web', 'a.txt'), '1'); g('add', '.'); g('commit', '-qm', 'one');
  const base = g('rev-parse', 'HEAD').stdout.trim();
  fs.writeFileSync(path.join(consumer, 'apps', 'web', 'a.txt'), '2'); g('add', '.'); g('commit', '-qm', 'two');
  const sha = g('rev-parse', 'HEAD').stdout.trim();
  const changed = mod.makeDiffEmpty(base, sha, ['apps/web/'], consumer)();
  const unchanged = mod.makeDiffEmpty(base, sha, ['docs/'], consumer)();
  check('diffEmpty is false when a listed path changed', changed === false);
  check('diffEmpty is true when no listed path changed', unchanged === true);
}
```
`mod` is the harness's `require(SCRIPT)`; if the script exposes nothing today, add `module.exports = { buildQuery, parseArgs, makeDiffEmpty }` guarded by `if (require.main === module) main();`.
Run: `node test/_test-wait-for-vercel-deploy.cjs; echo "exit=$?"` — expected: new checks fail.

- [x] **Step 3: Implement**

Delete the `PROJECTS` map, the `TEAM_ID` constant and `appPaths()`. Line 87 `const REPO_ROOT = path.resolve(__dirname, '..');` → `const REPO_ROOT = process.env.REPO_ROOT || process.cwd();`. In `parseArgs` accept `--project-id`, `--team-id` and `--paths` (all required; throw `--project-id is required` / `--team-id is required` / `--paths is required`); `--paths` is split on `,` with empties dropped into `paths: string[]`. `makeDiffEmpty(base, sha, paths, cwd = REPO_ROOT)` takes the paths and cwd explicitly and `main` calls `makeDiffEmpty(args.base, args.sha, args.paths)`. Extract the `URLSearchParams` construction at the current line ~128 into `function buildQuery({ projectId, teamId, sha, target }) { return new URLSearchParams({ projectId, teamId, sha, target, limit: String(LIMIT) }); }` and call it. Export as in Step 2.

- [x] **Step 4: Run**

Run: `node test/_test-wait-for-vercel-deploy.cjs && echo OK`

- [x] **Step 5: Commit**

```bash
git add scripts/wait-for-vercel-deploy.cjs test/_test-wait-for-vercel-deploy.cjs
git commit -m "feat: wait-for-vercel-deploy takes --project-id and --team-id"
```

**Gate:** `cd ~/Development/js/forge-ci && node test/_test-wait-for-vercel-deploy.cjs && echo GATE-OK`

---

### Task 6: `gates.yml` reusable workflow

**Files:**
- Create: `.github/workflows/gates.yml`, `test/fixtures/consumer-two-tier/.github/workflows/gates.yml` (caller)

**Interfaces:**
- Produces: `workflow_call` with inputs `forge-ci-ref` (string, required), `package-manager` (`npm`|`bun`, default `npm`), `node-version` (default `'22'`), `prebuild` (string, default `''`: a shell snippet run after install and before typecheck/tests, e.g. a workspace lib build), `typecheck-command` (default `npm run typecheck`), `test-command` (default `npm test`), `migrations-dir` (default `supabase/migrations`), `has-migrations` (boolean, default `true`), `rls-check-command` (default `''`), `node-options` (default `''`). Jobs named `typecheck`, `unit tests`, `migration drift`, `gitleaks`, `actionlint`.

- [x] **Step 1: Write the workflow**

```yaml
name: gates

on:
  workflow_call:
    inputs:
      forge-ci-ref:      { type: string, required: true }
      package-manager:   { type: string, default: npm }
      node-version:      { type: string, default: '22' }
      node-options:      { type: string, default: '' }
      prebuild:          { type: string, default: '' }
      typecheck-command: { type: string, default: npm run typecheck }
      test-command:      { type: string, default: npm test }
      has-migrations:    { type: boolean, default: true }
      migrations-dir:    { type: string, default: supabase/migrations }
      rls-check-command: { type: string, default: '' }

permissions:
  contents: read

jobs:
  typecheck:
    name: typecheck
    runs-on: ubuntu-latest
    env:
      NODE_OPTIONS: ${{ inputs.node-options }}
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
      - uses: actions/setup-node@a0853c24544627f65ddf259abe73b1d18a591444 # v5
        with:
          node-version: ${{ inputs.node-version }}
          cache: ${{ inputs.package-manager == 'npm' && 'npm' || '' }}
      - uses: oven-sh/setup-bun@735343b667d3e6f658f44d0eca948de8d8d64b3c # v2
        if: inputs.package-manager == 'bun'
      - name: Install
        env:
          PM: ${{ inputs.package-manager }}
        run: |
          set -euo pipefail
          case "$PM" in
            npm) npm ci --no-audit --no-fund ;;
            bun) bun install --frozen-lockfile ;;
            *) echo "unsupported package-manager: $PM" >&2; exit 1 ;;
          esac
      - name: Prebuild
        if: inputs.prebuild != ''
        env:
          PREBUILD: ${{ inputs.prebuild }}
        run: |
          set -euo pipefail
          bash -c "$PREBUILD"
      - name: Typecheck
        env:
          CMD: ${{ inputs.typecheck-command }}
        run: |
          set -euo pipefail
          bash -c "$CMD"

  test:
    name: unit tests
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
      - uses: actions/setup-node@a0853c24544627f65ddf259abe73b1d18a591444 # v5
        with:
          node-version: ${{ inputs.node-version }}
          cache: ${{ inputs.package-manager == 'npm' && 'npm' || '' }}
      - uses: oven-sh/setup-bun@735343b667d3e6f658f44d0eca948de8d8d64b3c # v2
        if: inputs.package-manager == 'bun'
      - name: Install
        env:
          PM: ${{ inputs.package-manager }}
        run: |
          set -euo pipefail
          case "$PM" in
            npm) npm ci --no-audit --no-fund ;;
            bun) bun install --frozen-lockfile ;;
            *) echo "unsupported package-manager: $PM" >&2; exit 1 ;;
          esac
      - name: Prebuild
        if: inputs.prebuild != ''
        env:
          PREBUILD: ${{ inputs.prebuild }}
        run: |
          set -euo pipefail
          bash -c "$PREBUILD"
      - name: Test
        env:
          CMD: ${{ inputs.test-command }}
        run: |
          set -euo pipefail
          bash -c "$CMD"

  migrations:
    name: migration drift
    runs-on: ubuntu-latest
    steps:
      - name: No migrations in this project
        if: ${{ !inputs.has-migrations }}
        run: echo "has-migrations is false; nothing to check"
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
        if: inputs.has-migrations
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
        if: inputs.has-migrations
        with:
          repository: NetNerd-Ventures/forge-ci
          ref: ${{ inputs.forge-ci-ref }}
          path: .forge-ci
      - uses: actions/setup-node@a0853c24544627f65ddf259abe73b1d18a591444 # v5
        if: inputs.has-migrations
        with:
          node-version: ${{ inputs.node-version }}
      - name: Drift check
        if: inputs.has-migrations
        env:
          MIGRATIONS_DIR: ${{ inputs.migrations-dir }}
        run: |
          set -euo pipefail
          REPO_ROOT="$GITHUB_WORKSPACE" node .forge-ci/scripts/check-migration-drift.cjs
      - name: RLS coverage
        if: inputs.has-migrations && inputs.rls-check-command != ''
        env:
          CMD: ${{ inputs.rls-check-command }}
        run: |
          set -euo pipefail
          bash -c "$CMD"

  gitleaks:
    name: gitleaks
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
        with:
          fetch-depth: 0
      - name: gitleaks
        run: |
          set -euo pipefail
          curl -fsSL https://github.com/gitleaks/gitleaks/releases/download/v8.24.0/gitleaks_8.24.0_linux_x64.tar.gz | tar -xz -C "$RUNNER_TEMP" gitleaks
          "$RUNNER_TEMP/gitleaks" git --redact --no-banner --exit-code 1 .

  actionlint:
    name: actionlint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
      - name: actionlint
        run: |
          set -euo pipefail
          bash <(curl -fsSL https://raw.githubusercontent.com/rhysd/actionlint/v1.7.7/scripts/download-actionlint.bash) 1.7.7 "$RUNNER_TEMP"
          "$RUNNER_TEMP/actionlint" -color
```

Before committing, verify the `oven-sh/setup-bun` and gitleaks versions: `gh api repos/oven-sh/setup-bun/git/ref/tags/v2 -q .object.sha` must equal the pinned SHA (replace it with the printed value if not), and `gh release view v8.24.0 -R gitleaks/gitleaks -q .tagName` must succeed. Compare the gitleaks invocation with `andy/pipeline:.github/workflows/secret-scan.yml` lines 25-60 and carry over its `.gitleaks.toml` handling (`--config .gitleaks.toml` only if the file exists in the consumer: wrap in `if [ -f .gitleaks.toml ]; then cfg=(--config .gitleaks.toml); else cfg=(); fi`).

- [x] **Step 2: Write the fixture caller**

`test/fixtures/consumer-two-tier/.github/workflows/gates.yml`:
```yaml
name: gates
on:
  push:
    branches: ['**', '!gh-readonly-queue/**']
  merge_group:
concurrency:
  group: gates-${{ github.ref }}
  cancel-in-progress: true
jobs:
  gates:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/gates.yml@v1
    with:
      forge-ci-ref: v1
      package-manager: npm
      prebuild: npm run build --workspace @example/ui
      rls-check-command: node scripts/check-rls-coverage.cjs
```

- [x] **Step 3: Lint**

Run: `cd ~/Development/js/forge-ci && actionlint .github/workflows/gates.yml test/fixtures/consumer-two-tier/.github/workflows/gates.yml && echo OK`
Expected: silent, then `OK`.

- [x] **Step 4: Commit**

```bash
git add .github/workflows/gates.yml test/fixtures
git commit -m "ci: gates reusable workflow (typecheck, unit tests, migration drift, gitleaks, actionlint)"
```

**Gate:** `cd ~/Development/js/forge-ci && actionlint .github/workflows/gates.yml test/fixtures/consumer-two-tier/.github/workflows/gates.yml && echo GATE-OK`

---

### Task 7: `open-pr.yml` reusable workflow

**Files:**
- Create: `.github/workflows/open-pr.yml` (from `andy/pipeline:.github/workflows/ci.yml` job `open-pr`, lines 137-251, and `ready-for-review.yml`), `test/fixtures/consumer-two-tier/.github/workflows/open-pr.yml`

**Interfaces:**
- Produces: inputs `forge-ci-ref`, `integration-branch` (required; `staging` or `main`), `production-branch` (default `main`), `auto-merge` (boolean, default `true`; single-tier callers pass `false`), `pipeline-enabled` (boolean, default `true`; callers pass `${{ vars.PIPELINE_ENABLED == 'true' }}`), `draft-prefix` (default `wip/`), `migrations-dir` (default `supabase/migrations`; the PR body lists migration files changed under it). Secrets `app-id`, `app-private-key` (required). Two jobs: `open-pr` (runs on `push`, skips when `github.ref_name` equals the integration or production branch or starts with `gh-readonly-queue/`) and `enable-auto-merge` (runs on `pull_request` `ready_for_review`).

- [x] **Step 1: Extract the two scripts verbatim**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:.github/workflows/ci.yml | sed -n 137,251p > /tmp/open-pr-src.yml
git -C "$LF" show andy/pipeline:.github/workflows/ready-for-review.yml > /tmp/rfr-src.yml
grep -n "staging\|LF_CI_APP\|wip/\|PIPELINE_ENABLED\|vars\." /tmp/open-pr-src.yml /tmp/rfr-src.yml
```

- [x] **Step 2: Write the workflow**

Header:
```yaml
name: open-pr

on:
  workflow_call:
    inputs:
      forge-ci-ref:       { type: string, required: true }
      integration-branch: { type: string, required: true }
      production-branch:  { type: string, default: main }
      auto-merge:         { type: boolean, default: true }
      pipeline-enabled:   { type: boolean, default: true }
      draft-prefix:       { type: string, default: wip/ }
      migrations-dir:     { type: string, default: supabase/migrations }
    secrets:
      app-id:          { required: true }
      app-private-key: { required: true }

permissions:
  contents: read

jobs:
  open-pr:
    name: open PR to ${{ inputs.integration-branch }}
    if: >-
      github.event_name == 'push' &&
      github.ref_name != inputs.integration-branch &&
      github.ref_name != inputs.production-branch &&
      !startsWith(github.ref_name, 'gh-readonly-queue/')
    runs-on: ubuntu-latest
    steps:
      # ...steps from /tmp/open-pr-src.yml with the substitutions below...

  enable-auto-merge:
    name: enable auto-merge
    if: >-
      github.event_name == 'pull_request' &&
      github.event.action == 'ready_for_review' &&
      github.event.pull_request.base.ref == inputs.integration-branch
    runs-on: ubuntu-latest
    steps:
      # ...steps from /tmp/rfr-src.yml with the substitutions below...
```
Substitutions in both step lists:
| Source | Replacement |
|---|---|
| `secrets.LF_CI_APP_ID` | `secrets.app-id` |
| `secrets.LF_CI_APP_PRIVATE_KEY` | `secrets.app-private-key` |
| `vars.PIPELINE_ENABLED == 'true'` | `inputs.pipeline-enabled` |
| **every** literal `staging` in the open-pr steps — `git fetch --no-tags origin staging`, `git rev-list --count origin/staging..HEAD`, `gh pr list --base staging` (twice), `git diff --name-only origin/staging...HEAD`, `gh pr create --base staging`, the `# ...since staging` comments | `env: BASE: ${{ inputs.integration-branch }}` and `origin/$BASE` / `--base "$BASE"`; the Step 4 grep proves none survive |
| `-- platform/supabase/migrations/` in the `git diff --name-only` | `-- "$MIGRATIONS_DIR/"` with `MIGRATIONS_DIR: ${{ inputs.migrations-dir }}` in `env:` |
| literal `wip/` | `env: DRAFT_PREFIX: ${{ inputs.draft-prefix }}` and `case "$BRANCH" in "$DRAFT_PREFIX"*)` |
| the auto-merge enable block | wrapped in `if [ "$AUTO_MERGE" != "true" ]; then echo "auto-merge disabled by input"; exit 0; fi` with `AUTO_MERGE: ${{ inputs.auto-merge }}` in `env:` |
Keep every `run:` block free of `${{ }}`; everything arrives through `env:`.

- [x] **Step 3: Fixture caller**

`test/fixtures/consumer-two-tier/.github/workflows/open-pr.yml`:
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
    uses: NetNerd-Ventures/forge-ci/.github/workflows/open-pr.yml@v1
    with:
      forge-ci-ref: v1
      integration-branch: staging
      pipeline-enabled: ${{ vars.PIPELINE_ENABLED == 'true' }}
    secrets:
      app-id: ${{ secrets.FORGE_CI_APP_ID }}
      app-private-key: ${{ secrets.FORGE_CI_APP_PRIVATE_KEY }}
```

- [x] **Step 4: Lint and hygiene**

Run: `actionlint .github/workflows/open-pr.yml test/fixtures/consumer-two-tier/.github/workflows/open-pr.yml && ! grep -nE 'LF_CI_APP|vars\.PIPELINE|\bstaging\b' .github/workflows/open-pr.yml && echo OK`
Expected: `OK` (no lint output, no leftover literals).

- [x] **Step 5: Commit**

```bash
git add .github/workflows/open-pr.yml test/fixtures
git commit -m "ci: open-pr reusable workflow with integration branch, auto-merge and draft prefix as inputs"
```

**Gate:** `cd ~/Development/js/forge-ci && actionlint .github/workflows/open-pr.yml test/fixtures/consumer-two-tier/.github/workflows/open-pr.yml && ! grep -nE 'LF_CI_APP|vars\.PIPELINE|\bstaging\b' .github/workflows/open-pr.yml && echo GATE-OK`

---

### Task 8: `cross-model-review.yml` reusable workflow

**Files:**
- Create: `.github/workflows/cross-model-review.yml` (from `andy/pipeline:.github/workflows/pr-review.yml`), `test/fixtures/consumer-two-tier/.github/workflows/cross-model-review.yml`

**Interfaces:**
- Produces: inputs `forge-ci-ref`, `required` (boolean, default `true`; `false` runs the script with `--advisory`), `config-path` (string, default `''`: consumer-relative path to an override config; empty uses forge-ci's). Secrets `anthropic-api-key`, `openai-api-key`, `xai-api-key` (all optional; the script's fallback chain handles a missing vendor). Job name `cross-model review`.

- [x] **Step 1: Extract and write**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:.github/workflows/pr-review.yml > /tmp/pr-review-src.yml
```
Replace its `on:` with:
```yaml
on:
  workflow_call:
    inputs:
      forge-ci-ref: { type: string, required: true }
      required:     { type: boolean, default: true }
      config-path:  { type: string, default: '' }
    secrets:
      anthropic-api-key: { required: false }
      openai-api-key:    { required: false }
      xai-api-key:       { required: false }
```
Keep the three skip/run `if:` conditions (`merge_group` → "reviewed at PR level"; draft → skipped; non-draft `pull_request` → run). Add the forge-ci checkout step (`repository: NetNerd-Ventures/forge-ci`, `ref: ${{ inputs.forge-ci-ref }}`, `path: .forge-ci`) after the consumer checkout. Change the run step to:
```yaml
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          ANTHROPIC_API_KEY: ${{ secrets.anthropic-api-key }}
          OPENAI_API_KEY: ${{ secrets.openai-api-key }}
          XAI_API_KEY: ${{ secrets.xai-api-key }}
          PR_NUMBER: ${{ github.event.pull_request.number }}
          PR_TITLE: ${{ github.event.pull_request.title }}
          PR_BODY: ${{ github.event.pull_request.body }}
          PR_HEAD_REF: ${{ github.event.pull_request.head.ref }}
          PR_BASE_REF: ${{ github.event.pull_request.base.ref }}
          PR_LABELS: ${{ toJSON(github.event.pull_request.labels.*.name) }}
          EVENT_NAME: ${{ github.event.action }}
          ACTOR: ${{ github.actor }}
          REQUIRED: ${{ inputs.required }}
          CONFIG_PATH: ${{ inputs.config-path }}
        run: |
          set -euo pipefail
          git fetch origin "$PR_BASE_REF" --depth=200
          args=(--base "origin/$PR_BASE_REF")
          [ "$REQUIRED" = "true" ] || args+=(--advisory)
          [ -z "$CONFIG_PATH" ] || args+=(--config "$CONFIG_PATH")
          node .forge-ci/scripts/cross-model-review.mjs "${args[@]}"
```
(Keep whatever `git fetch` the source already does instead of the line above if it differs; the point is the base ref must exist locally.)

- [x] **Step 2: Fixture caller**

```yaml
name: cross-model-review
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review, labeled, unlabeled]
    branches: [staging]
  merge_group:
permissions:
  contents: read
  pull-requests: write
jobs:
  review:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/cross-model-review.yml@v1
    with:
      forge-ci-ref: v1
      required: true
    secrets:
      openai-api-key: ${{ secrets.FORGE_REVIEW_OPENAI_API_KEY }}
      xai-api-key: ${{ secrets.FORGE_REVIEW_XAI_API_KEY }}
      anthropic-api-key: ${{ secrets.FORGE_REVIEW_ANTHROPIC_API_KEY }}
```

- [x] **Step 3: Lint**

Run: `actionlint .github/workflows/cross-model-review.yml test/fixtures/consumer-two-tier/.github/workflows/cross-model-review.yml && echo OK`

- [x] **Step 4: Commit**

```bash
git add .github/workflows/cross-model-review.yml test/fixtures
git commit -m "ci: cross-model-review reusable workflow; advisory when required=false"
```

**Gate:** `cd ~/Development/js/forge-ci && actionlint .github/workflows/cross-model-review.yml test/fixtures/consumer-two-tier/.github/workflows/cross-model-review.yml && echo GATE-OK`

---

### Task 9: `migrate.yml` reusable workflow

**Files:**
- Create: `.github/workflows/migrate.yml` (from `andy/pipeline:.github/workflows/migrate.yml`), `test/fixtures/consumer-two-tier/.github/workflows/migrate.yml`

**Interfaces:**
- Produces: inputs `forge-ci-ref`, `integration-branch` (required), `production-branch` (default `main`), `migrations-dir` (default `supabase/migrations`), `ledger-table` (default `_migration_log`), `runbook-path` (default `docs/runbooks/developer-workflow.md`). No declared secrets: the job selects the `staging-db`/`production-db` environment and reads the environment-scoped `secrets.DATABASE_URL` directly, which only works when the caller uses `secrets: inherit` (a caller job has no environment, so it cannot forward an environment secret). The "Check DATABASE_URL is configured" step's message says so. The job uses `environment:` `production-db` when `github.ref_name == inputs.production-branch`, else `staging-db`; in single-tier mode integration == production so only `production-db` is ever used. Job name `migrate`.

- [x] **Step 1: Extract**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:.github/workflows/migrate.yml > .github/workflows/migrate.yml
grep -n "staging\|main\|platform/supabase\|_migration_log\|developer-workflow\|MIGRATIONS.md\|scripts/migrate.sh\|check-migration-drift" .github/workflows/migrate.yml
```

- [x] **Step 2: Rewrite the header and substitutions**

`on:` becomes:
```yaml
on:
  workflow_call:
    inputs:
      forge-ci-ref:       { type: string, required: true }
      integration-branch: { type: string, required: true }
      production-branch:  { type: string, default: main }
      migrations-dir:     { type: string, default: supabase/migrations }
      ledger-table:       { type: string, default: _migration_log }
      runbook-path:       { type: string, default: docs/runbooks/developer-workflow.md }
```
No `secrets:` block: `secrets.DATABASE_URL` stays as in the source and is resolved from the job's environment; the caller must use `secrets: inherit`. Change the failing message in "Check DATABASE_URL is configured" to `DATABASE_URL is not set: the <environment> environment has no such secret, or the caller did not use secrets: inherit.`
Job-level:
```yaml
    environment: ${{ github.ref_name == inputs.production-branch && 'production-db' || 'staging-db' }}
    concurrency:
      group: migrate-${{ github.ref_name == inputs.production-branch && 'production' || 'staging' }}
```
"Resolve target" step: `env: REF_NAME: ${{ github.ref_name }}`, `INTEGRATION: ${{ inputs.integration-branch }}`, `PRODUCTION: ${{ inputs.production-branch }}`; body:
```bash
set -euo pipefail
if [ "$REF_NAME" = "$PRODUCTION" ]; then target=production
elif [ "$REF_NAME" = "$INTEGRATION" ]; then target=staging
else
  echo "Refusing to migrate from $REF_NAME: only $INTEGRATION and $PRODUCTION map to a database." >&2
  exit 1
fi
echo "name=$target" >> "$GITHUB_OUTPUT"
```
`dorny/paths-filter` filter: `- '${{ inputs.migrations-dir }}/**'` (this is inside `with:`, not `run:`, so the expression is allowed).
Add the forge-ci checkout step after the consumer checkout. Every `scripts/migrate.sh` → `.forge-ci/scripts/migrate.sh`, every `scripts/check-migration-drift.cjs` → `.forge-ci/scripts/check-migration-drift.cjs`, and add to those steps' `env:`: `REPO_ROOT: ${{ github.workspace }}`, `MIGRATIONS_DIR: ${{ inputs.migrations-dir }}`, `MIGRATION_LEDGER_TABLE: ${{ inputs.ledger-table }}`. `secrets.DATABASE_URL` stays. The failure-issue `github-script` text: `Runbook: ${process.env.RUNBOOK}` with `RUNBOOK: ${{ inputs.runbook-path }}` in `env:`; drop the `platform/supabase/MIGRATIONS.md` reference.

- [x] **Step 3: Fixture caller**

```yaml
name: migrate
on:
  push:
    branches: [staging, main]
permissions:
  contents: read
  issues: write
jobs:
  migrate:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/migrate.yml@v1
    with:
      forge-ci-ref: v1
      integration-branch: staging
    secrets: inherit
```

- [x] **Step 4: Lint and hygiene**

Run: `actionlint .github/workflows/migrate.yml test/fixtures/consumer-two-tier/.github/workflows/migrate.yml && ! grep -nE 'platform/supabase|refs/heads/(staging|main)|MIGRATIONS\.md' .github/workflows/migrate.yml && echo OK`

- [x] **Step 5: Commit**

```bash
git add .github/workflows/migrate.yml test/fixtures
git commit -m "ci: migrate reusable workflow; branches, migrations dir and ledger table as inputs"
```

**Gate:** `cd ~/Development/js/forge-ci && actionlint .github/workflows/migrate.yml test/fixtures/consumer-two-tier/.github/workflows/migrate.yml && ! grep -nE 'platform/supabase|refs/heads/(staging|main)|MIGRATIONS\.md' .github/workflows/migrate.yml && echo GATE-OK`

---

### Task 10: `deploy-status.yml` reusable workflow

**Files:**
- Create: `.github/workflows/deploy-status.yml` (from `andy/pipeline:.github/workflows/deploy-status.yml`), `test/fixtures/consumer-two-tier/.github/workflows/deploy-status.yml`

**Interfaces:**
- Produces: inputs `forge-ci-ref`, `integration-branch` (required), `production-branch` (default `main`), `vercel-team-id` (required), `vercel-projects` (required; JSON string array of `{ "name": "...", "id": "prj_...", "paths": "apps/web/,package.json" }` — `paths` is the comma-separated list whose changes mean the project must have rebuilt). Secret `vercel-token` (required). Matrix over `fromJSON(inputs.vercel-projects)`; job name `deploy status (<name>)`.

- [x] **Step 1: Extract and rewrite**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:.github/workflows/deploy-status.yml > .github/workflows/deploy-status.yml
```
`on:`:
```yaml
on:
  workflow_call:
    inputs:
      forge-ci-ref:       { type: string, required: true }
      integration-branch: { type: string, required: true }
      production-branch:  { type: string, default: main }
      vercel-team-id:     { type: string, required: true }
      vercel-projects:    { type: string, required: true }
    secrets:
      vercel-token: { required: true }
```
Matrix, as a block mapping (a flow mapping cannot hold the `${{` braces):
```yaml
    strategy:
      fail-fast: false
      matrix:
        project: ${{ fromJSON(inputs.vercel-projects) }}
```
Job `name: deploy status (${{ matrix.project.name }})`. "Resolve target" step uses `REF_NAME`/`INTEGRATION`/`PRODUCTION` env exactly as Task 9 but maps production → `production`, integration → `preview`. Add the forge-ci checkout. "Wait for Vercel" step:
```yaml
        env:
          VERCEL_TOKEN: ${{ secrets.vercel-token }}
          PROJECT_NAME: ${{ matrix.project.name }}
          PROJECT_ID: ${{ matrix.project.id }}
          PROJECT_PATHS: ${{ matrix.project.paths }}
          REPO_ROOT: ${{ github.workspace }}
          TEAM_ID: ${{ inputs.vercel-team-id }}
          SHA: ${{ github.sha }}
          BASE: ${{ github.event.before }}
          TARGET: ${{ steps.target.outputs.name }}
        run: |
          set -uo pipefail
          out="$RUNNER_TEMP/wait-$PROJECT_NAME.txt"
          node .forge-ci/scripts/wait-for-vercel-deploy.cjs --sha "$SHA" --project-id "$PROJECT_ID" --team-id "$TEAM_ID" --paths "$PROJECT_PATHS" --target "$TARGET" --base "$BASE" 2>&1 | tee "$out"
          status="${PIPESTATUS[0]}"
          line="$(tail -n 1 "$out")"
          echo "- \`$PROJECT_NAME\` at \`${SHA:0:7}\`: $line" >> "$GITHUB_STEP_SUMMARY"
          echo "line=$line" >> "$GITHUB_OUTPUT"
          exit "$status"
```
Failure-issue step `if:` → `failure() && github.ref_name == inputs.production-branch`. Remove the "P3 prerequisite" wording from the token check message; say `Secret vercel-token was not passed by the caller.`

- [x] **Step 2: Fixture caller**

```yaml
name: deploy-status
on:
  push:
    branches: [staging, main]
permissions:
  contents: read
  issues: write
jobs:
  status:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/deploy-status.yml@v1
    with:
      forge-ci-ref: v1
      integration-branch: staging
      vercel-team-id: team_example
      vercel-projects: '[{"name":"web","id":"prj_example","paths":"apps/web/,package.json"}]'
    secrets:
      vercel-token: ${{ secrets.VERCEL_TOKEN }}
```

- [x] **Step 3: Lint and hygiene**

Run: `actionlint .github/workflows/deploy-status.yml test/fixtures/consumer-two-tier/.github/workflows/deploy-status.yml && ! grep -nE 'agency-|refs/heads/(staging|main)|--project ' .github/workflows/deploy-status.yml && echo OK`

- [x] **Step 4: Commit**

```bash
git add .github/workflows/deploy-status.yml test/fixtures
git commit -m "ci: deploy-status reusable workflow over a JSON list of Vercel projects"
```

**Gate:** `cd ~/Development/js/forge-ci && actionlint .github/workflows/deploy-status.yml test/fixtures/consumer-two-tier/.github/workflows/deploy-status.yml && ! grep -nE 'agency-|refs/heads/(staging|main)|--project ' .github/workflows/deploy-status.yml && echo GATE-OK`

---

### Task 11: `promote.yml` reusable workflow

**Files:**
- Create: `.github/workflows/promote.yml` (from `andy/pipeline:.github/workflows/promote.yml`), `test/fixtures/consumer-two-tier/.github/workflows/promote.yml`

**Interfaces:**
- Produces: inputs `forge-ci-ref`, `integration-branch` (required), `production-branch` (default `main`), `migrations-dir` (default `supabase/migrations`), `pr-title` (default `Promote staging to production`). Secrets `app-id`, `app-private-key` (required). Job name `refresh the promote PR`. The job refuses (exit 1, message) when `integration-branch == production-branch`, so a single-tier caller that installs it by mistake fails loudly.

- [x] **Step 1: Extract and rewrite**

```bash
cd ~/Development/js/forge-ci; LF=~/Development/js/lolliforce/platform
git -C "$LF" show andy/pipeline:.github/workflows/promote.yml > .github/workflows/promote.yml
grep -n "staging\|main\|LF_CI_APP\|platform/supabase\|Promote staging" .github/workflows/promote.yml
```
`on:`:
```yaml
on:
  workflow_call:
    inputs:
      forge-ci-ref:       { type: string, required: true }
      integration-branch: { type: string, required: true }
      production-branch:  { type: string, default: main }
      migrations-dir:     { type: string, default: supabase/migrations }
      pr-title:           { type: string, default: Promote staging to production }
    secrets:
      app-id:          { required: true }
      app-private-key: { required: true }
```
First step after checkout:
```yaml
      - name: Refuse single-tier
        env:
          INTEGRATION: ${{ inputs.integration-branch }}
          PRODUCTION: ${{ inputs.production-branch }}
        run: |
          set -euo pipefail
          if [ "$INTEGRATION" = "$PRODUCTION" ]; then
            echo "promote.yml needs two branches; integration and production are both '$PRODUCTION'. Remove this caller in single-tier mode." >&2
            exit 1
          fi
```
Substitutions: `secrets.LF_CI_APP_*` → `secrets.app-id` / `secrets.app-private-key`; every `origin/main`/`origin/staging` inside `run:` → `origin/$PRODUCTION` / `origin/$INTEGRATION` with both in `env:`; `--base main --head staging` → `--base "$PRODUCTION" --head "$INTEGRATION"`; the PR title literal → `env: PR_TITLE: ${{ inputs.pr-title }}`; the migration-file listing path `platform/supabase/migrations` → `$MIGRATIONS_DIR` from `env: MIGRATIONS_DIR: ${{ inputs.migrations-dir }}`. The concurrency group stays `promote`.

- [x] **Step 2: Fixture caller**

```yaml
name: promote
on:
  push:
    branches: [staging]
permissions:
  contents: read
jobs:
  promote:
    uses: NetNerd-Ventures/forge-ci/.github/workflows/promote.yml@v1
    with:
      forge-ci-ref: v1
      integration-branch: staging
    secrets:
      app-id: ${{ secrets.FORGE_CI_APP_ID }}
      app-private-key: ${{ secrets.FORGE_CI_APP_PRIVATE_KEY }}
```

- [x] **Step 3: Lint and hygiene**

Run: `actionlint .github/workflows/promote.yml test/fixtures/consumer-two-tier/.github/workflows/promote.yml && ! grep -nE 'LF_CI_APP|origin/(staging|main)|platform/supabase' .github/workflows/promote.yml && echo OK`

- [x] **Step 4: Commit**

```bash
git add .github/workflows/promote.yml test/fixtures
git commit -m "ci: promote reusable workflow; refuses when integration equals production"
```

**Gate:** `cd ~/Development/js/forge-ci && actionlint .github/workflows/promote.yml test/fixtures/consumer-two-tier/.github/workflows/promote.yml && ! grep -nE 'LF_CI_APP|origin/(staging|main)|platform/supabase' .github/workflows/promote.yml && echo GATE-OK`

---

### Task 12: Ruleset templates and `apply-rulesets.sh`

**Files:**
- Create: `rulesets/integration.json`, `rulesets/production.json`, `scripts/apply-rulesets.sh`, `test/test_apply_rulesets.sh`, `test/fixtures/fake-gh/gh`

**Interfaces:**
- Produces: `scripts/apply-rulesets.sh --repo <owner/name> --mode <two-tier|single-tier> --integration <branch> --production <branch> [--extra-gate <job name>]... [--dry-run]`. Renders the templates with `jq`, replacing `__BRANCH__` and injecting the required-check contexts (base list `gates / typecheck`, `gates / unit tests`, `gates / migration drift`, `gates / gitleaks`, `gates / actionlint`, plus `review / cross-model review` only in two-tier, plus each `--extra-gate` verbatim — the `<caller job id> / ` prefix is how GitHub names check-runs from called workflows), then `POST repos/<repo>/rulesets` or `PUT repos/<repo>/rulesets/<id>` when a ruleset of that name exists. `--dry-run` prints the rendered JSON and the API calls it would make, calls nothing. Single-tier renders only `production.json` (with the queue enabled on it, since it is the only integration point); two-tier renders both. Ruleset names: `forge-ci: <branch>`.

- [x] **Step 1: Write the templates**

`rulesets/integration.json` (the LolliForce plan's `staging` ruleset):
```json
{
  "name": "forge-ci: __BRANCH__",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/heads/__BRANCH__"], "exclude": [] } },
  "bypass_actors": [],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false,
        "allowed_merge_methods": ["merge"] } },
    { "type": "required_status_checks", "parameters": {
        "strict_required_status_checks_policy": false,
        "required_status_checks": [] } },
    { "type": "merge_queue", "parameters": {
        "merge_method": "MERGE",
        "grouping_strategy": "ALLGREEN",
        "min_entries_to_merge": 1,
        "max_entries_to_merge": 5,
        "max_entries_to_build": 5,
        "min_entries_to_merge_wait_minutes": 0,
        "check_response_timeout_minutes": 30 } }
  ]
}
```
`rulesets/production.json`: same shape with `required_approving_review_count: 1`, `dismiss_stale_reviews_on_push: true`, `require_last_push_approval: true`, and **no** `merge_queue` rule. The script adds the `merge_queue` rule to production in single-tier mode (Step 3).

- [x] **Step 2: Failing shell test with a fake `gh`**

`test/fixtures/fake-gh/gh`:
```bash
#!/usr/bin/env bash
# Records every invocation; answers `gh api repos/*/rulesets` with an empty list
# unless FAKE_GH_EXISTING names a ruleset, in which case it returns id 42 for it.
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
case "$*" in
  "api repos/"*"/rulesets --paginate -q "*)
    if [ -n "${FAKE_GH_EXISTING:-}" ]; then printf '42\t%s\n' "$FAKE_GH_EXISTING"; fi ;;
  "api -X POST "*|"api -X PUT "*) cat > /dev/null; echo '{"id":99}' ;;
esac
exit 0
```
`chmod +x test/fixtures/fake-gh/gh`.

`test/test_apply_rulesets.sh` (sourced by `test/run.sh`):
```bash
# apply-rulesets.sh renders the right contexts per mode and talks to gh correctly.
_ar() { PATH="$PWD/test/fixtures/fake-gh:$PATH" FAKE_GH_LOG="$1" bash scripts/apply-rulesets.sh "${@:2}"; }

log=$(mktemp)
out=$(_ar "$log" --repo o/r --mode two-tier --integration staging --production main --extra-gate "build gates" --dry-run)
assert_contains "$out" '"forge-ci: staging"' "two-tier renders integration ruleset"
assert_contains "$out" '"forge-ci: main"' "two-tier renders production ruleset"
assert_contains "$out" '"gates / typecheck"' "contexts carry the caller job prefix"
assert_contains "$out" '"review / cross-model review"' "two-tier requires cross-model review"
assert_contains "$out" '"build gates"' "extra gate is a required context"
assert_eq "0" "$(wc -l < "$log" | tr -d ' ')" "dry-run calls gh zero times"

log=$(mktemp)
out=$(_ar "$log" --repo o/r --mode single-tier --integration main --production main --dry-run)
assert_eq "1" "$(grep -c '"name": "forge-ci: main"' <<<"$out")" "single-tier renders one ruleset"
assert_eq "0" "$(grep -c 'cross-model review' <<<"$out")" "single-tier does not require cross-model review"
assert_contains "$out" '"merge_queue"' "single-tier production ruleset has the merge queue"
assert_contains "$out" '"required_approving_review_count": 1' "single-tier production still needs an approval"

log=$(mktemp)
_ar "$log" --repo o/r --mode two-tier --integration staging --production main >/dev/null
assert_eq "2" "$(grep -c 'api -X POST' "$log")" "fresh repo: two POSTs"

log=$(mktemp)
FAKE_GH_EXISTING="forge-ci: main" _ar "$log" --repo o/r --mode two-tier --integration staging --production main >/dev/null
assert_eq "1" "$(grep -c 'api -X PUT repos/o/r/rulesets/42' "$log")" "existing ruleset: PUT by id"
assert_eq "1" "$(grep -c 'api -X POST' "$log")" "the other one is still POSTed"

out=$(_ar "$(mktemp)" --repo o/r --mode single-tier --integration staging --production main --dry-run 2>&1 || true)
assert_contains "$out" "single-tier needs integration == production" "mode/branch mismatch is rejected"
```
Run: `bash test/run.sh; echo "exit=$?"` — expected: the apply-rulesets assertions fail (script missing), exit 1.

- [x] **Step 3: Write `scripts/apply-rulesets.sh`**

```bash
#!/usr/bin/env bash
# Renders rulesets/*.json for a consumer repo and applies them with gh.
# Idempotent: a ruleset named "forge-ci: <branch>" is updated in place.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TEMPLATES="$HERE/../rulesets"
REPO="" MODE="" INTEGRATION="" PRODUCTION="" DRY_RUN=false
EXTRA=()

usage() {
  echo "Usage: apply-rulesets.sh --repo owner/name --mode two-tier|single-tier --integration <branch> --production <branch> [--extra-gate <job name>]... [--dry-run]" >&2
}
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --mode) MODE="$2"; shift 2 ;;
    --integration) INTEGRATION="$2"; shift 2 ;;
    --production) PRODUCTION="$2"; shift 2 ;;
    --extra-gate) EXTRA+=("$2"); shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    *) usage; exit 1 ;;
  esac
done
[ -n "$REPO" ] && [ -n "$MODE" ] && [ -n "$INTEGRATION" ] && [ -n "$PRODUCTION" ] || { usage; exit 1; }

case "$MODE" in
  two-tier)
    [ "$INTEGRATION" != "$PRODUCTION" ] || { echo "two-tier needs integration != production" >&2; exit 1; } ;;
  single-tier)
    [ "$INTEGRATION" = "$PRODUCTION" ] || { echo "single-tier needs integration == production" >&2; exit 1; } ;;
  *) echo "unknown mode: $MODE" >&2; exit 1 ;;
esac

# Check-runs from a called workflow are named "<caller job id> / <callee job name>";
# the caller job ids are fixed to `gates` and `review` by the forge templates.
contexts=("gates / typecheck" "gates / unit tests" "gates / migration drift" "gates / gitleaks" "gates / actionlint")
[ "$MODE" = "two-tier" ] && contexts+=("review / cross-model review")
contexts+=("${EXTRA[@]+"${EXTRA[@]}"}")
contexts_json=$(printf '%s\n' "${contexts[@]}" | jq -R '{context: .}' | jq -s .)

render() { # template branch add_queue
  local tpl="$1" branch="$2" add_queue="$3"
  jq --arg branch "$branch" --argjson checks "$contexts_json" --argjson add_queue "$add_queue" '
    .name = ("forge-ci: " + $branch)
    | .conditions.ref_name.include = ["refs/heads/" + $branch]
    | (.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks) = $checks
    | if $add_queue and ([.rules[].type] | index("merge_queue") == null) then
        .rules += [{type: "merge_queue", parameters: {merge_method: "MERGE", grouping_strategy: "ALLGREEN",
          min_entries_to_merge: 1, max_entries_to_merge: 5, max_entries_to_build: 5,
          min_entries_to_merge_wait_minutes: 0, check_response_timeout_minutes: 30}}]
      else . end
  ' "$tpl"
}

apply() { # rendered_json
  local body="$1" name id
  name=$(jq -r .name <<<"$body")
  if [ "$DRY_RUN" = true ]; then
    printf '%s\n' "$body"
    echo "# would apply ruleset '$name' to $REPO"
    return
  fi
  id=$(gh api "repos/$REPO/rulesets" --paginate -q '.[] | [.id, .name] | @tsv' | awk -F'\t' -v n="$name" '$2 == n {print $1; exit}')
  if [ -n "$id" ]; then
    gh api -X PUT "repos/$REPO/rulesets/$id" --input - <<<"$body" > /dev/null
    echo "updated ruleset '$name' ($id) on $REPO"
  else
    gh api -X POST "repos/$REPO/rulesets" --input - <<<"$body" > /dev/null
    echo "created ruleset '$name' on $REPO"
  fi
}

if [ "$MODE" = "two-tier" ]; then
  apply "$(render "$TEMPLATES/integration.json" "$INTEGRATION" false)"
  apply "$(render "$TEMPLATES/production.json" "$PRODUCTION" false)"
else
  apply "$(render "$TEMPLATES/production.json" "$PRODUCTION" true)"
fi
```
`chmod +x scripts/apply-rulesets.sh`.

- [x] **Step 4: Run**

Run: `bash test/run.sh && shellcheck -x scripts/apply-rulesets.sh test/test_apply_rulesets.sh && echo OK`
Expected: all assertions pass, `0 failed`, `OK`.

- [x] **Step 5: Commit**

```bash
git add rulesets scripts/apply-rulesets.sh test/test_apply_rulesets.sh test/fixtures/fake-gh
git commit -m "feat: ruleset templates and idempotent apply-rulesets.sh for both modes"
```

**Gate:** `cd ~/Development/js/forge-ci && bash test/run.sh && shellcheck -x scripts/apply-rulesets.sh && echo GATE-OK`

---

### Task 13: Single-tier fixture, hygiene test, README, publish `v1.0.0`

**Files:**
- Create: `test/fixtures/consumer-single-tier/.github/workflows/{gates,open-pr,cross-model-review,migrate,deploy-status}.yml`, `test/test_hygiene.sh`
- Modify: `README.md`, `CHANGELOG.md`, `.github/workflows/self-test.yml` (already lints `test/fixtures/*/.github/workflows/*.yml`)

**Interfaces:**
- Produces: tag `v1.0.0` and moving major tag `v1` on `NetNerd-Ventures/forge-ci`; README with one inputs/secrets table per workflow, the two modes, the `forge-ci-ref` rule, the public-repo rationale, and the rotation runbook (org secrets `FORGE_CI_APP_ID`, `FORGE_CI_APP_PRIVATE_KEY`, `FORGE_REVIEW_OPENAI_API_KEY`, `FORGE_REVIEW_XAI_API_KEY`, `FORGE_REVIEW_ANTHROPIC_API_KEY`; per-repo `DATABASE_URL` in environments `staging-db`/`production-db`, `VERCEL_TOKEN`).

- [x] **Step 1: Single-tier fixture callers**

Copy the five two-tier callers (not `promote.yml`) into `test/fixtures/consumer-single-tier/.github/workflows/` and change: `integration-branch: main`; `open-pr.yml` adds `auto-merge: false`; `cross-model-review.yml` has `required: false` and `branches: [main]`; `migrate.yml` and `deploy-status.yml` trigger on `branches: [main]`.

- [x] **Step 2: Hygiene test**

`test/test_hygiene.sh` (this file is excluded from its own scan, and its comment and labels must not contain the forbidden strings either):
```bash
# No source-project-specific value may survive extraction (CHANGELOG.md excepted).
hits=$(grep -rniE 'lolliforce|LF_CI_APP|agency-admin|agency-portal|jr-law|platform/supabase|@lolliforce/ui' \
  --exclude=CHANGELOG.md --exclude=test_hygiene.sh --exclude-dir=.git --exclude-dir=node_modules . || true)
assert_eq "" "$hits" "no source-project-specific strings remain"

for wf in gates open-pr cross-model-review migrate deploy-status promote; do
  assert_file ".github/workflows/$wf.yml" "workflow $wf exists"
  assert_contains "$(cat ".github/workflows/$wf.yml")" "forge-ci-ref:" "$wf declares forge-ci-ref"
done
for wf in gates open-pr cross-model-review migrate deploy-status; do
  assert_file "test/fixtures/consumer-single-tier/.github/workflows/$wf.yml" "single-tier caller $wf"
done
assert_eq "" "$(ls test/fixtures/consumer-single-tier/.github/workflows/promote.yml 2>/dev/null)" "single-tier has no promote caller"

# No ${{ }} inside any run: block (event data must arrive through env:).
bad=$(awk '/^[[:space:]]+run: \|/{inrun=1; next} /^[[:space:]]+- /{inrun=0} inrun && /\$\{\{/{print FILENAME": "$0}' .github/workflows/*.yml || true)
assert_eq "" "$bad" "no expression interpolation inside run blocks"
```

- [x] **Step 3: README**

Write the full README: purpose; the "public repo" decision and why; the `forge-ci-ref` rule; per-workflow tables built by reading each workflow's `inputs`/`secrets` (`for f in .github/workflows/*.yml; do echo "## $f"; yq '.on.workflow_call' "$f"; done` if `yq` is present, else by hand); the two modes with the fixture callers as the canonical examples; the ruleset script usage; the secrets list above; tag policy (`v1` moves, `v1.x.y` never); rotation steps (`gh secret set <NAME> --org NetNerd-Ventures --visibility selected --repos <list>`; list per-repo fallbacks by grepping `deviations` in each consumer's `.forge/config.json`).
Update `CHANGELOG.md`: `## 1.0.0 — 2026-09-18` with one line per workflow and script.

- [x] **Step 4: Full local gate**

Run: `cd ~/Development/js/forge-ci && bash test/run.sh && actionlint .github/workflows/*.yml test/fixtures/*/.github/workflows/*.yml && shellcheck -x scripts/*.sh test/*.sh && echo GATE-OK`
Expected: all harnesses pass, `0 failed`, no lint output, `GATE-OK`.

- [x] **Step 5: Commit, create the remote, push** (each external action prompts; stop if declined)

```bash
git add -A && git commit -m "docs: README, single-tier fixture and hygiene test for v1.0.0"
gh repo create NetNerd-Ventures/forge-ci --public --source . --remote origin --description "Reusable GitHub Actions workflows for the forge deploy pipeline"
git push -u origin main
```
Confirm the self-test ran green: `gh run watch -R NetNerd-Ventures/forge-ci` on the newest run until it reports success. Paste the run URL and conclusion.

- [x] **Step 6: Probe the live check-run names with a throwaway consumer** (prompts; the probe repo is deleted at the end)

The ruleset contexts in Task 12 assume GitHub names called-workflow jobs `<caller job id> / <callee job name>`. Prove it before tagging:
```bash
git tag -a v1.0.0-rc.1 -m "probe" && git push origin v1.0.0-rc.1
probe=$(mktemp -d) && cd "$probe" && git init -q -b main
mkdir -p .github/workflows supabase/migrations
printf '{"name":"probe","private":true,"scripts":{"typecheck":"true","test":"true"}}\n' > package.json
npm install --package-lock-only --silent
sed 's/@v1$/@v1.0.0-rc.1/; s/forge-ci-ref: v1$/forge-ci-ref: v1.0.0-rc.1/' ~/Development/js/forge-ci/test/fixtures/consumer-single-tier/.github/workflows/gates.yml > .github/workflows/gates.yml
git add -A && git commit -qm "probe"
gh repo create andybass/forge-ci-probe --private --source . --remote origin --push
sleep 90
gh api "repos/andybass/forge-ci-probe/commits/$(git rev-parse HEAD)/check-runs" -q '.check_runs[].name' | sort
```
Expected output, exactly: `gates / actionlint`, `gates / gitleaks`, `gates / migration drift`, `gates / typecheck`, `gates / unit tests` (`migration drift` may be red on the empty probe; only the names matter). If the names differ, fix the contexts in `scripts/apply-rulesets.sh` and its test to match what GitHub printed, then re-run this step. Finally:
```bash
gh repo delete andybass/forge-ci-probe --yes
cd ~/Development/js/forge-ci && git push --delete origin v1.0.0-rc.1 && git tag -d v1.0.0-rc.1
```
Paste the sorted name list into the commit body of Step 7.

- [x] **Step 7: Tag `v1.0.0`**

```bash
cd ~/Development/js/forge-ci
git tag -a v1.0.0 -m "forge-ci 1.0.0" && git tag -f v1 v1.0.0 && git push origin v1.0.0 v1
```

**Gate:** `cd ~/Development/js/forge-ci && bash test/run.sh && actionlint .github/workflows/*.yml test/fixtures/*/.github/workflows/*.yml && shellcheck -x scripts/*.sh test/*.sh && gh run list -R NetNerd-Ventures/forge-ci --limit 1 --json conclusion -q '.[0].conclusion' | grep -x success && echo GATE-OK`

---

## Post-merge verification (human)

- In GitHub, `NetNerd-Ventures/forge-ci` → Settings → Actions → General: confirm "Accessible from repositories" is not needed (public repo) and that the `v1` tag resolves in a scratch caller (`uses: NetNerd-Ventures/forge-ci/.github/workflows/gates.yml@v1`) in any test repo.
- Create the `FORGE_CI_APP` GitHub App under `NetNerd-Ventures` (permissions: contents write, pull requests write, metadata read, actions read) and the five org secrets listed in Task 13, visibility "selected repositories". Nothing in this plan reads their values.
- Plan 2 (forge plugin: config schema, caller generation, guard rules, adopt/init/promote) starts only after this plan's gate is green and the App exists.
