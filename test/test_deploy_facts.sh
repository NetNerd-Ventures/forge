# shellcheck shell=bash
S=forge/scripts/deploy-facts.sh
assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "deploy-facts.sh is executable"
assert_contains "$(cat "$S")" "FORGE_FAKE_CLI" "supports a stub mode for testing"

FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/.forge"
jq -n '{project:"acme",supabase:{staging:"aaa",prod:"bbb"},vercel:{project:"acme"}}' > "$FIX/.forge/config.json"

OUT="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" staging)"
assert_contains "$OUT" "environment=staging" "names the environment"
assert_contains "$OUT" "supabase_ref=aaa" "uses the staging ref"
assert_contains "$OUT" "deployment_state=" "reports a deployment state"
assert_contains "$OUT" "health_status=" "reports a health check status"

# The old `supabase migration list` count is gone; the ledger line from
# check-migration-drift.cjs replaces it.
assert_eq "0" "$(printf '%s' "$OUT" | grep -c 'applied_migrations=' || true)" "no longer reports applied_migrations"
assert_contains "$OUT" "ledger staging:" "reports the migration ledger"

# No scripts/.env.<target> on disk (real, not FAKE-stubbed check) must say so
# rather than silently reporting nothing.
OUTNOENV="$(unset FORGE_FAKE_CLI; bash "$S" "$FIX" staging 2>&1)"
assert_contains "$OUTNOENV" "ledger staging: unavailable (no scripts/.env.staging)" \
  "the ledger check says it could not find scripts/.env.staging"

OUT2="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" production)"
assert_contains "$OUT2" "supabase_ref=bbb" "uses the prod ref for production"

assert_eq "1" "$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" nonsense >/dev/null 2>&1; echo $?)" "rejects an unknown environment"
assert_eq "1" "$(FORGE_FAKE_CLI=1 bash "$S" /nonexistent staging >/dev/null 2>&1; echo $?)" "refuses a non-forge directory"

# An unconfigured environment must say so, not silently report on the wrong one
jq '.supabase.prod=""' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"
OUT3="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" production 2>&1)"
assert_contains "$OUT3" "not_provisioned" "an unprovisioned environment is reported as such"

rm -rf "$FIX"
