# shellcheck shell=bash
S=forge/scripts/deploy-facts.sh
assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "deploy-facts.sh is executable"
assert_contains "$(cat "$S")" "FORGE_FAKE_CLI" "supports a stub mode for testing"

# --- forge_ledger_summary: parses check-migration-drift.cjs's real --check-db
# summary lines (plain text, not JSON) ------------------------------------------
# shellcheck disable=SC1091
. forge/lib/ledger.sh
DRIFT_TEXT=$'Checked 12 migration files (highest number: 12).\nLedger _migration_log: 3 orphans, 2 unapplied.'
LEDGER_LINE="$(forge_ledger_summary staging <<< "$DRIFT_TEXT")"
assert_eq "ledger staging: 10 applied, 2 unapplied, 3 orphans" "$LEDGER_LINE" \
  "parses check-migration-drift.cjs's Checked/Ledger summary lines"

BAD_TEXT="some unrelated output"
BAD_LINE="$(forge_ledger_summary production <<< "$BAD_TEXT")"; BAD_RC=$?
assert_eq "1" "$BAD_RC" "returns non-zero when the summary lines are not found"
assert_eq "ledger production: unavailable (unexpected check-migration-drift output)" "$BAD_LINE" \
  "reports unavailable when the output does not match"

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

# With the env file present, FAKE mode still stubs the actual node call
mkdir -p "$FIX/scripts"; echo "DATABASE_URL=postgres://fake" > "$FIX/scripts/.env.staging"
OUTENV="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" staging)"
assert_contains "$OUTENV" "orphans" "the ledger line reports orphans alongside applied/unapplied"
rm -rf "$FIX/scripts"

OUT2="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" production)"
assert_contains "$OUT2" "supabase_ref=bbb" "uses the prod ref for production"

assert_eq "1" "$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" nonsense >/dev/null 2>&1; echo $?)" "rejects an unknown environment"
assert_eq "1" "$(FORGE_FAKE_CLI=1 bash "$S" /nonexistent staging >/dev/null 2>&1; echo $?)" "refuses a non-forge directory"

# An unconfigured environment must say so, not silently report on the wrong one
jq '.supabase.prod=""' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"
OUT3="$(FORGE_FAKE_CLI=1 bash "$S" "$FIX" production 2>&1)"
assert_contains "$OUT3" "not_provisioned" "an unprovisioned environment is reported as such"

rm -rf "$FIX"
