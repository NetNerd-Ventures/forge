# shellcheck shell=bash
P=forge/scripts/promote-preflight.sh
FAKE_GH_DIR="$(cd test/fixtures/fake-gh && pwd)"
ORIG_PATH="$PATH"

_env() {
  export PATH="$FAKE_GH_DIR:$ORIG_PATH"
  export XDG_CACHE_HOME; XDG_CACHE_HOME="$(mktemp -d)"
  export FAKE_GH_LOG; FAKE_GH_LOG="$(mktemp)"
  unset FAKE_GH_TAG_SHA FAKE_GH_TAG_TYPE FAKE_GH_DEREF_SHA FAKE_GH_LIVE_CONTEXTS \
    FAKE_GH_CHECK_RUNS FAKE_GH_PR_LIST FAKE_GH_FAIL
  # Two-tier: rulesets.sh's --check renders one ruleset per branch, so the live
  # listing needs both — the fake's default has only "forge-ci: main".
  export FAKE_GH_RULESETS_TSV
  FAKE_GH_RULESETS_TSV="$(printf '1\tforge-ci: staging\n2\tforge-ci: main\n')"
}

# _mk <dir> <integration> <production> — a two-tier fixture wired for the
# fake gh: github.owner/repo and pipeline.forgeCi so rulesets.sh and the
# gate/PR checks all have what they need.
_mk() {
  local d="$1"
  mkdir -p "$d/.forge" "$d/docs/plans" "$d/src"
  jq -n --arg i "$2" --arg p "$3" '{
    project: "acme", branches: {integration: $i, production: $p},
    github: {owner: "o", repo: "r"},
    pipeline: {mode: "", forgeCi: "v1", reviewRequired: true, packageManager: "npm",
      migrationsDir: "supabase/migrations", vercel: {teamId: "", projects: []}, extraGates: []}
  }' > "$d/.forge/config.json"
  printf '.forge/last-verify\n.forge/local.json\n' > "$d/.gitignore"
  git -C "$d" init -q -b "$2"
  git -C "$d" add -A
  git -C "$d" -c user.email=t@t -c user.name=t commit -q -m init
}

# --- single-tier: promote refuses outright -------------------------------------
_env
D1="$(mktemp -d)"; _mk "$D1" main main
OUT1="$(bash "$P" "$D1" 2>&1)"; RC1=$?
assert_eq "2" "$RC1" "single-tier exits 2"
assert_contains "$OUT1" "promote is not a step in single-tier mode: the PR into main is the approval" \
  "single-tier prints the refusal message naming production"
rm -rf "$D1"

# --- two-tier: everything green and the standing PR is present -----------------
_env
D2="$(mktemp -d)"; _mk "$D2" staging main
OUT2="$(bash "$P" "$D2" 2>&1)"; RC2=$?
assert_eq "0" "$RC2" "passes when every two-tier precondition holds"
assert_contains "$OUT2" "preflight passed" "prints the pass banner"
assert_contains "$OUT2" "promote PR: https://github.com/o/r/pull/42" "prints the standing PR's URL"
assert_eq "0" "$(printf '%s' "$OUT2" | grep -c 'FAIL:' || true)" "reports no failures when green"
rm -rf "$D2"

# --- a failing gate ---------------------------------------------------------
_env
D3="$(mktemp -d)"; _mk "$D3" staging main
export FAKE_GH_CHECK_RUNS
FAKE_GH_CHECK_RUNS="$(printf 'gates / typecheck\tfailure\t1\ngates / unit tests\tsuccess\t2\ngates / migration drift\tsuccess\t3\ngates / gitleaks\tsuccess\t4\ngates / actionlint\tsuccess\t5\nreview / cross-model review\tsuccess\t6\n')"
OUT3="$(bash "$P" "$D3" 2>&1)"; RC3=$?
assert_eq "1" "$RC3" "fails when a gate concluded failure"
assert_contains "$OUT3" "FAIL: gate 'gates / typecheck' concluded failure" "names the failing gate and its conclusion"
rm -rf "$D3"

# --- a gate that has not reported -------------------------------------------
_env
D4="$(mktemp -d)"; _mk "$D4" staging main
export FAKE_GH_CHECK_RUNS
FAKE_GH_CHECK_RUNS="$(printf 'gates / typecheck\tsuccess\t1\ngates / unit tests\tsuccess\t2\ngates / migration drift\tsuccess\t3\ngates / gitleaks\tsuccess\t4\ngates / actionlint\tsuccess\t5\n')"
OUT4="$(bash "$P" "$D4" 2>&1)"; RC4=$?
assert_eq "1" "$RC4" "fails when a required context has not reported"
assert_contains "$OUT4" "FAIL: gate 'review / cross-model review' has not reported" \
  "names the missing context"
rm -rf "$D4"

# --- a re-run: stale failure at a lower id, fresh success at a higher id -------
# GitHub lists both check-runs under the same name after a re-run, in no
# documented order. The newest (highest id) conclusion must win.
_env
D7="$(mktemp -d)"; _mk "$D7" staging main
export FAKE_GH_CHECK_RUNS
FAKE_GH_CHECK_RUNS="$(printf 'gates / typecheck\tfailure\t1\ngates / typecheck\tsuccess\t7\ngates / unit tests\tsuccess\t2\ngates / migration drift\tsuccess\t3\ngates / gitleaks\tsuccess\t4\ngates / actionlint\tsuccess\t5\nreview / cross-model review\tsuccess\t6\n')"
OUT7="$(bash "$P" "$D7" 2>&1)"; RC7=$?
assert_eq "0" "$RC7" "a fresh success at a higher id overrides a stale failure at a lower id"
assert_eq "0" "$(printf '%s' "$OUT7" | grep -c "FAIL: gate 'gates / typecheck'" || true)" \
  "the stale failure is not reported once the newer run succeeded"
rm -rf "$D7"

# --- the reverse: stale success at a lower id, fresh failure at a higher id ----
_env
D8="$(mktemp -d)"; _mk "$D8" staging main
export FAKE_GH_CHECK_RUNS
FAKE_GH_CHECK_RUNS="$(printf 'gates / typecheck\tsuccess\t1\ngates / typecheck\tfailure\t7\ngates / unit tests\tsuccess\t2\ngates / migration drift\tsuccess\t3\ngates / gitleaks\tsuccess\t4\ngates / actionlint\tsuccess\t5\nreview / cross-model review\tsuccess\t6\n')"
OUT8="$(bash "$P" "$D8" 2>&1)"; RC8=$?
assert_eq "1" "$RC8" "a fresh failure at a higher id overrides a stale success at a lower id"
assert_contains "$OUT8" "FAIL: gate 'gates / typecheck' concluded failure" \
  "reports the newer (failing) conclusion, not the stale success"
rm -rf "$D8"

# --- a context present but still in progress (empty conclusion) ---------------
_env
D9="$(mktemp -d)"; _mk "$D9" staging main
export FAKE_GH_CHECK_RUNS
FAKE_GH_CHECK_RUNS="$(printf 'gates / typecheck\t\t1\ngates / unit tests\tsuccess\t2\ngates / migration drift\tsuccess\t3\ngates / gitleaks\tsuccess\t4\ngates / actionlint\tsuccess\t5\nreview / cross-model review\tsuccess\t6\n')"
OUT9="$(bash "$P" "$D9" 2>&1)"; RC9=$?
assert_eq "1" "$RC9" "fails when a context is present but still in progress"
assert_contains "$OUT9" "FAIL: gate 'gates / typecheck' has not reported" \
  "an in-progress (empty-conclusion) run reads the same as not reported"
rm -rf "$D9"

# --- rulesets have drifted from forge-ci ---------------------------------------
_env
D10="$(cd "$(mktemp -d)" && pwd)"; _mk "$D10" staging main
export FAKE_GH_LIVE_CONTEXTS="gates / typecheck,gates / unit tests,gates / migration drift,gates / gitleaks,gates / actionlint"
OUT10="$(bash "$P" "$D10" 2>&1)"; RC10=$?
assert_eq "1" "$RC10" "fails when rulesets.sh --check reports drift"
assert_contains "$OUT10" \
  "FAIL: rulesets have drifted from forge-ci — run: bash \"\${CLAUDE_PLUGIN_ROOT}/scripts/rulesets.sh\" $D10" \
  "names the drift and how to see it, the way the promote skill invokes scripts"
rm -rf "$D10"

# --- no open promote PR -----------------------------------------------------
_env
D5="$(mktemp -d)"; _mk "$D5" staging main
export FAKE_GH_PR_LIST='[]'
OUT5="$(bash "$P" "$D5" 2>&1)"; RC5=$?
assert_eq "1" "$RC5" "fails when there is no open promote PR"
assert_contains "$OUT5" "FAIL: no open promote PR" "says the promote PR is missing"
rm -rf "$D5"

# --- auto-merge enabled on the promote PR -----------------------------------
_env
D6="$(mktemp -d)"; _mk "$D6" staging main
export FAKE_GH_PR_LIST='[{"number":9,"url":"https://github.com/o/r/pull/9","autoMergeRequest":{"enabledBy":{"login":"someone"}}}]'
OUT6="$(bash "$P" "$D6" 2>&1)"; RC6=$?
assert_eq "1" "$RC6" "fails when auto-merge is enabled on the promote PR"
assert_contains "$OUT6" "FAIL: auto-merge is enabled on the promote PR" "says auto-merge is on"
rm -rf "$D6"

export PATH="$ORIG_PATH"

# --- local-only checks (branch, dirty tree, plan), CI checks bypassed ----------
FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/.forge" "$FIX/docs/plans" "$FIX/src"
jq -n '{project:"acme",branches:{integration:"staging",production:"main"}}' > "$FIX/.forge/config.json"
# Real forge projects gitignore the verify stamp (it is in .gitignore.append). Without
# this the fixture's own stamp makes the tree dirty and the green case can never pass.
printf '.forge/last-verify\n.forge/local.json\n' > "$FIX/.gitignore"
git -C "$FIX" init -q -b feature/x
git -C "$FIX" add -A
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m init

OUT="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"; RC=$?
assert_eq "1" "$RC" "fails when not on staging"
assert_contains "$OUT" "FAIL: branch" "says which check failed"

git -C "$FIX" checkout -q -b staging
printf -- '- [ ] unfinished\n' > "$FIX/docs/plans/2026-01-01-x.md"
git -C "$FIX" add -A; git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m plan
OUT2="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_contains "$OUT2" "FAIL: plan" "fails on an unfinished plan"

printf -- '- [x] finished\n' > "$FIX/docs/plans/2026-01-01-x.md"
git -C "$FIX" add -A; git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m "done"
OUT3="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"; RC3=$?
assert_eq "0" "$RC3" "passes when local preconditions hold and CI checks are bypassed"
assert_eq "0" "$(printf '%s' "$OUT3" | grep -c 'FAIL:' || true)" "reports no failures when green"

echo "x" > "$FIX/src/dirty.ts"
OUT4="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_contains "$OUT4" "FAIL: working tree" "fails on a dirty tree"

# Every check must run, so one invocation lists everything that is wrong
git -C "$FIX" checkout -q -b feature/y
printf -- '- [ ] again unfinished\n' > "$FIX/docs/plans/2026-01-02-y.md"
OUT5="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_eq "1" "$(printf '%s' "$OUT5" | grep -c 'FAIL: branch' || true)" "reports the branch failure"
assert_eq "1" "$(printf '%s' "$OUT5" | grep -c 'FAIL: working tree' || true)" "reports the dirty-tree failure in the same run"
assert_eq "1" "$(printf '%s' "$OUT5" | grep -c 'FAIL: plan' || true)" "reports the plan failure in the same run"

# Read-only
assert_eq "1" "$(bash "$P" /nonexistent >/dev/null 2>&1; echo $?)" "refuses a non-forge directory"

rm -rf "$FIX"
