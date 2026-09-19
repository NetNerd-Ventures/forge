# shellcheck shell=bash
S=forge/scripts/scaffold.sh
assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "scaffold.sh is executable"
assert_contains "$(cat "$S")" "create-next-app" "scaffold runs the real Next.js CLI"
assert_contains "$(cat "$S")" "supabase init" "scaffold runs supabase init"
assert_contains "$(cat "$S")" "FORGE_SKIP_CLI" "scaffold supports a CLI-skip mode for testing"

# Overlay-only mode must work without touching the network
FIX="$(cd "$(mktemp -d)" && pwd)"
FORGE_SKIP_CLI=1 bash "$S" "$FIX" acme >/dev/null 2>&1
assert_eq "1" "$([ -f "$FIX/CLAUDE.md" ] && echo 1 || echo 0)" "overlay writes CLAUDE.md"
assert_eq "1" "$([ -f "$FIX/.forge/config.json" ] && echo 1 || echo 0)" "overlay writes .forge/config.json"
assert_eq "acme" "$(jq -r '.project' "$FIX/.forge/config.json")" "project name is substituted into config"
assert_eq "0" "$(grep -rl '{{PROJECT}}' "$FIX" 2>/dev/null | wc -l | tr -d ' ')" "no unsubstituted placeholders remain"
assert_eq "1" "$([ -f "$FIX/brain/CONTEXT.md" ] && echo 1 || echo 0)" "overlay writes the brain"
assert_contains "$(cat "$FIX/.gitignore")" ".forge/local.json" "gitignore was appended, not replaced"

# The forge CLAUDE.md must win over project-brain's generic one
assert_contains "$(cat "$FIX/CLAUDE.md")" "pnpm verify" "the forge CLAUDE.md template is the one installed"
# The forge plan template must win over project-brain's
assert_contains "$(cat "$FIX/docs/plans/_template.md")" "Post-merge verification" "the forge plan template is the one installed"
# Dated-note directories must exist or the layer map is a lie
assert_eq "1" "$([ -d "$FIX/brain/Decisions" ] && echo 1 || echo 0)" "brain/Decisions/ exists"

# Refuses to scaffold over an existing forge project
OUT="$(FORGE_SKIP_CLI=1 bash "$S" "$FIX" acme 2>&1; echo "exit=$?")"
assert_contains "$OUT" "exit=1" "refuses to scaffold over an existing forge project"

# An existing .gitignore is appended to, never clobbered
FIX2="$(cd "$(mktemp -d)" && pwd)"
printf 'my-existing-rule\n' > "$FIX2/.gitignore"
FORGE_SKIP_CLI=1 bash "$S" "$FIX2" beta >/dev/null 2>&1
assert_contains "$(cat "$FIX2/.gitignore")" "my-existing-rule" "pre-existing gitignore rules survive"
assert_contains "$(cat "$FIX2/.gitignore")" ".forge/last-verify" "forge rules were appended"

rm -rf "$FIX" "$FIX2"

# Gate tooling must be installed, or `pnpm lint` fails on a fresh project.
# (Regression guard: the first smoke test failed with "prettier: command not found".)
assert_contains "$(cat "$S")" "pnpm add -D prettier vitest @playwright/test" "scaffold installs the gate tooling"
for f in .prettierrc .prettierignore vitest.config.ts playwright.config.ts e2e/smoke.spec.ts src/lib/example.test.ts; do
  assert_eq "1" "$([ -f "forge/templates/repo/$f" ] && echo 1 || echo 0)" "gate config template $f exists"
done
assert_contains "$(cat forge/templates/repo/.prettierignore)" "*.md" "prettier ignores prose"
# .ts must be in the substitution set or example tests keep their placeholders
assert_contains "$(cat "$S")" "-name '*.ts'" "substitution covers TypeScript files"
assert_contains "$(cat "$S")" "prettier --write" "scaffold formats the baseline so the first verify is green"

# scaffold.sh renders the forge-ci caller workflows and the mode runbook
FIX="$(cd "$(mktemp -d)" && pwd)"
FORGE_SKIP_CLI=1 bash "$S" "$FIX" acme >/dev/null 2>&1
assert_eq "1" "$([ -f "$FIX/.github/workflows/gates.yml" ] && echo 1 || echo 0)" "scaffold renders the gates caller"
assert_eq "1" "$([ -f "$FIX/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "scaffold default is two-tier (promote caller present)"
assert_eq "0" "$([ -f "$FIX/.github/workflows/ci.yml" ] && echo 1 || echo 0)" "old ci.yml template is gone"
assert_eq "1" "$([ -f "$FIX/.github/pull_request_template.md" ] && echo 1 || echo 0)" "PR template overlaid"
assert_contains "$(cat "$FIX/docs/runbooks/developer-workflow.md")" "origin/staging" "runbook rendered for two-tier"
assert_contains "$(jq -c '.permissions.deny' "$FIX/.claude/settings.json")" "gh pr create" "settings deny gh pr create"
rm -rf "$FIX"
