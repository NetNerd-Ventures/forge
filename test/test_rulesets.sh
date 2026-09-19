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
args_line="$(grep '^ARGS:' <<<"$out")"
assert_contains "$args_line" "--mode single-tier" "dry-run passes --mode single-tier"
assert_contains "$args_line" "--integration main" "dry-run passes --integration main"
assert_contains "$args_line" "--production main" "dry-run passes --production main"
assert_contains "$args_line" "--extra-gate build gates" "dry-run passes extraGates entries"
assert_contains "$out" "# would apply ruleset 'forge-ci: main' to o/r" "dry-run renders the ruleset name"

assert_eq "2" "$(grep -c 'git/ref/tags/v1 -q .object' "$FAKE_GH_LOG")" "tag resolved via two -q calls (sha, type)"
assert_eq "3" "$(grep -c 'contents/' "$FAKE_GH_LOG")" "first run fetches all three cached files"
assert_eq "1" "$([ -f "$XDG_CACHE_HOME/forge-ci/1111111111111111111111111111111111aaaa/scripts/apply-rulesets.sh" ] && echo 1 || echo 0)" "script cached under the resolved sha"

: > "$FAKE_GH_LOG"
bash "$RS" "$D" --dry-run > /dev/null
assert_eq "2" "$(grep -c 'git/ref/tags/v1 -q .object' "$FAKE_GH_LOG")" "tag is re-resolved on every run"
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
