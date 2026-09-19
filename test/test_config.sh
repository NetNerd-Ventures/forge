# shellcheck shell=bash
# shellcheck source=forge/lib/config.sh
. forge/lib/config.sh

FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/.forge"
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

# Validation must name what is missing, not just fail
forge_config_set "$FIX" '.vercel.project' ""
assert_contains "$(forge_config_validate "$FIX" 2>&1)" "vercel.project" "validation names the missing key"

# A corrupt config must not be silently overwritten
echo 'not json' > "$FIX/.forge/config.json"
assert_eq "1" "$(forge_config_set "$FIX" '.project' "x" >/dev/null 2>&1; echo $?)" "set refuses an unparseable config"
assert_eq "not json" "$(cat "$FIX/.forge/config.json")" "unparseable config is left untouched"

# Single-tier mode does not require supabase.staging
ST="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$ST/.forge"
cp forge/templates/repo/.forge/config.json "$ST/.forge/config.json"
jq '.pipeline.mode="single-tier" | .branches.integration="main" | .branches.production="main" |
    .project="acme" | .supabase.staging="" | .supabase.prod="klmnopqrst" |
    .github.owner="andybass" | .github.repo="acme" | .vercel.project="acme"' \
  "$ST/.forge/config.json" > "$ST/x" && mv "$ST/x" "$ST/.forge/config.json"
assert_eq "0" "$(forge_config_validate "$ST" >/dev/null 2>&1; echo $?)" "single-tier config validates with empty supabase.staging"
rm -rf "$ST"

rm -rf "$FIX"
