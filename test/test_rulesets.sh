# shellcheck shell=bash
RS=forge/scripts/rulesets.sh
FAKE_GH_DIR="$(cd test/fixtures/fake-gh && pwd)"

_mk() { # _mk <dir> <integration> <production> [extraGates-json]
  local d="$1"
  mkdir -p "$d/.forge"
  jq -n --arg i "$2" --arg p "$3" --argjson eg "${4:-[\"build gates\"]}" '{
    project: "t", branches: {integration: $i, production: $p},
    github: {owner: "o", repo: "r"},
    supabase: {staging: "stg", prod: "prd"},
    pipeline: {mode: "", forgeCi: "v1", reviewRequired: false, packageManager: "npm",
      migrationsDir: "supabase/migrations", vercel: {teamId: "", projects: []},
      extraGates: $eg}
  }' > "$d/.forge/config.json"
}

_env() {
  export PATH="$FAKE_GH_DIR:$PATH"
  export XDG_CACHE_HOME; XDG_CACHE_HOME="$(mktemp -d)"
  export FAKE_GH_LOG; FAKE_GH_LOG="$(mktemp)"
  unset FAKE_GH_TAG_SHA FAKE_GH_TAG_TYPE FAKE_GH_DEREF_SHA FAKE_GH_RULESETS_TSV FAKE_GH_LIVE_CONTEXTS
}

# --- single-tier apply: args, tag resolution, caching -------------------------
_env
D="$(mktemp -d)"; _mk "$D" main main

out="$(bash "$RS" "$D" --dry-run 2>&1)"
assert_contains "$out" "ARG: --mode" "dry-run passes --mode"
assert_contains "$out" "ARG: single-tier" "dry-run passes single-tier as its own argv element"
assert_contains "$out" "ARG: --integration" "dry-run passes --integration"
assert_contains "$out" "ARG: main" "dry-run passes main as its own argv element"
# Argv-boundary check for --extra-gate: the value must be ONE argv element
# ("build gates"), not two ("build" then "gates") -- an unquoted `$gate` in
# the implementation would produce two ARG: lines instead of one and this
# assertion would fail (verified by temporarily unquoting `$gate` below).
extra_gate_value="$(grep -A1 '^ARG: --extra-gate$' <<<"$out" | tail -1)"
assert_eq "ARG: build gates" "$extra_gate_value" "--extra-gate value stays one argv element, not split on the space"
assert_eq "0" "$(grep -c '^ARG: gates$' <<<"$out")" "no stray argv element named just 'gates' (would indicate unquoted splitting)"
assert_contains "$out" "# would apply ruleset 'forge-ci: main' to o/r" "dry-run renders the ruleset name"

assert_eq "1" "$(grep -c 'git/ref/tags/v1 -q .object.sha + . . + .object.type' "$FAKE_GH_LOG")" "tag resolved via one combined -q call (sha and type together)"
assert_eq "3" "$(grep -c 'contents/' "$FAKE_GH_LOG")" "first run fetches all three cached files"
assert_eq "1" "$([ -f "$XDG_CACHE_HOME/forge-ci/1111111111111111111111111111111111aaaa/scripts/apply-rulesets.sh" ] && echo 1 || echo 0)" "script cached under the resolved sha"

: > "$FAKE_GH_LOG"
bash "$RS" "$D" --dry-run > /dev/null
assert_eq "1" "$(grep -c 'git/ref/tags/v1 -q .object.sha + . . + .object.type' "$FAKE_GH_LOG")" "tag is re-resolved on every run"
assert_eq "0" "$(grep -c 'contents/' "$FAKE_GH_LOG")" "second run makes no contents calls (cache hit)"

: > "$FAKE_GH_LOG"
export FAKE_GH_TAG_SHA="2222222222222222222222222222222222bbbb"
bash "$RS" "$D" --dry-run > /dev/null
assert_eq "3" "$(grep -c 'contents/' "$FAKE_GH_LOG")" "a changed sha refetches all three files"
unset FAKE_GH_TAG_SHA

# --- --dry-run never touches the rulesets endpoint -----------------------------
: > "$FAKE_GH_LOG"
bash "$RS" "$D" --dry-run > /dev/null
assert_eq "0" "$(grep -c '/rulesets' "$FAKE_GH_LOG")" "--dry-run calls no rulesets endpoint"

# --- annotated tag is dereferenced ---------------------------------------------
_env
D2="$(mktemp -d)"; _mk "$D2" main main
export FAKE_GH_TAG_TYPE="tag"
export FAKE_GH_TAG_SHA="3333333333333333333333333333333333cccc"
export FAKE_GH_DEREF_SHA="4444444444444444444444444444444444dddd"
: > "$FAKE_GH_LOG"
bash "$RS" "$D2" --dry-run > /dev/null
assert_eq "1" "$(grep -c 'git/tags/3333333333333333333333333333333333cccc' "$FAKE_GH_LOG")" "annotated tag is dereferenced via git/tags"
assert_eq "1" "$([ -f "$XDG_CACHE_HOME/forge-ci/4444444444444444444444444444444444dddd/scripts/apply-rulesets.sh" ] && echo 1 || echo 0)" "cache is keyed by the dereferenced commit sha"
unset FAKE_GH_TAG_TYPE FAKE_GH_TAG_SHA FAKE_GH_DEREF_SHA

# --- --check: ok when live matches ----------------------------------------------
_env
D3="$(mktemp -d)"; _mk "$D3" main main
rc=0
out="$(bash "$RS" "$D3" --check)" || rc=$?
assert_eq "0" "$rc" "--check exits 0 when live matches rendered"
assert_contains "$out" "ok: ruleset forge-ci: main" "--check reports ok on match"

# --- --check: DRIFT when a required context is missing live --------------------
_env
D4="$(mktemp -d)"; _mk "$D4" main main
export FAKE_GH_LIVE_CONTEXTS="gates / typecheck,gates / unit tests,gates / migration drift,gates / gitleaks,gates / actionlint"
rc=0
out="$(bash "$RS" "$D4" --check)" || rc=$?
assert_eq "1" "$rc" "--check exits 1 on drift"
assert_contains "$out" "DRIFT: ruleset forge-ci: main" "--check reports DRIFT on a missing context"
unset FAKE_GH_LIVE_CONTEXTS

# --- --check: missing live ruleset ----------------------------------------------
_env
D5="$(mktemp -d)"; _mk "$D5" main main
export FAKE_GH_RULESETS_TSV="99	some-other-ruleset"
rc=0
out="$(bash "$RS" "$D5" --check)" || rc=$?
assert_eq "1" "$rc" "--check exits 1 when the live ruleset is absent"
assert_contains "$out" "missing: ruleset forge-ci: main" "--check reports a missing ruleset by name"
unset FAKE_GH_RULESETS_TSV

# --- --check: rulesets-list API failure is reported as an error, not drift -----
_env
D6="$(mktemp -d)"; _mk "$D6" main main
export FAKE_GH_FAIL="rulesets-list"
rc=0
out="$(bash "$RS" "$D6" --check 2>&1)" || rc=$?
assert_eq "2" "$rc" "--check exits 2 (infrastructure) when the rulesets listing call fails"
assert_contains "$out" "error: could not read rulesets for o/r" "--check reports the API failure"
assert_eq "0" "$(grep -c '^missing:' <<<"$out")" "an API failure is never reported as missing:"
assert_eq "0" "$(grep -c '^DRIFT:' <<<"$out")" "an API failure is never reported as DRIFT:"
unset FAKE_GH_FAIL

# --- private repos get --no-merge-queue; public ones do not ------------------
_env
P="$(mktemp -d)"; _mk "$P" main main
out="$(FAKE_GH_VISIBILITY=PRIVATE bash "$RS" "$P" --dry-run 2>&1)"
assert_contains "$out" "ARG: --no-merge-queue" "private repo passes --no-merge-queue"
assert_contains "$out" "merge queue omitted" "private repo explains the omission"
_env
Q="$(mktemp -d)"; _mk "$Q" main main
out="$(FAKE_GH_VISIBILITY=PUBLIC bash "$RS" "$Q" --dry-run 2>&1)"
assert_eq "0" "$(grep -c '^ARG: --no-merge-queue$' <<<"$out")" "public repo keeps the merge queue"
