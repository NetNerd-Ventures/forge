# shellcheck shell=bash
T=forge/templates/callers
for f in gates open-pr cross-model-review migrate deploy-status promote; do
  assert_eq "1" "$([ -f "$T/$f.yml" ] && echo 1 || echo 0)" "caller template $f.yml exists"
  assert_contains "$(cat "$T/$f.yml")" "NetNerd-Ventures/forge-ci/.github/workflows/$f.yml@{{FORGE_CI}}" "$f.yml calls the matching forge-ci reusable workflow"
done
assert_contains "$(cat "$T/gates.yml")" "  gates:" "gates.yml job id is gates"
assert_contains "$(cat "$T/cross-model-review.yml")" "  review:" "cross-model-review.yml job id is review"
assert_contains "$(cat "$T/migrate.yml")" "secrets: inherit" "migrate.yml inherits secrets"
