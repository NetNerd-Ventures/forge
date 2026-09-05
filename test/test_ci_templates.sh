# shellcheck shell=bash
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
assert_contains "$(cat "$T/.github/workflows/deploy-production.yml")" "branches:" "production deploy is branch-filtered"
# The production workflow must never carry a staging ref, or a copy-paste error ships to prod
assert_eq "0" "$(grep -c 'SUPABASE_STAGING_REF' "$T/.github/workflows/deploy-production.yml" || true)" "production workflow never references the staging ref"
assert_eq "0" "$(grep -c 'SUPABASE_PROD_REF' "$T/.github/workflows/deploy-staging.yml" || true)" "staging workflow never references the prod ref"
