# shellcheck shell=bash
S=forge/scripts/scaffold.sh
assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "scaffold.sh is executable"
assert_contains "$(cat "$S")" "create-next-app" "scaffold runs the real Next.js CLI"
assert_contains "$(cat "$S")" "supabase init" "scaffold runs supabase init"
assert_contains "$(cat "$S")" "FORGE_SKIP_CLI" "scaffold supports a CLI-skip mode for testing"

# Overlay-only mode must work without touching the network
# FORGE_GITHUB_OWNER keeps the suite off the network (no gh api orgs/user probe).
FIX="$(cd "$(mktemp -d)" && pwd)"
FORGE_SKIP_CLI=1 FORGE_GITHUB_OWNER=acme-org bash "$S" "$FIX" acme >/dev/null 2>&1
assert_eq "1" "$([ -f "$FIX/AGENTS.md" ] && echo 1 || echo 0)" "overlay writes AGENTS.md"
assert_eq "1" "$([ -f "$FIX/CLAUDE.md" ] && echo 1 || echo 0)" "overlay writes CLAUDE.md"
assert_eq "1" "$([ -f "$FIX/.cursor/rules/context.mdc" ] && echo 1 || echo 0)" "overlay writes Cursor rules"
assert_eq "1" "$([ -f "$FIX/.codex/config.toml" ] && echo 1 || echo 0)" "overlay writes Codex config"
assert_eq "1" "$([ -f "$FIX/.forge/config.json" ] && echo 1 || echo 0)" "overlay writes .forge/config.json"
assert_eq "acme" "$(jq -r '.project' "$FIX/.forge/config.json")" "project name is substituted into config"
assert_eq "0" "$(grep -rl '{{PROJECT}}' "$FIX" 2>/dev/null | wc -l | tr -d ' ')" "no unsubstituted placeholders remain"
assert_eq "1" "$([ -f "$FIX/brain/CONTEXT.md" ] && echo 1 || echo 0)" "overlay writes the brain"
assert_contains "$(cat "$FIX/.gitignore")" ".forge/local.json" "gitignore was appended, not replaced"

# The forge AGENTS.md must win over project-brain's generic one
assert_contains "$(cat "$FIX/AGENTS.md")" "pnpm verify" "the forge AGENTS.md template is the one installed"
assert_eq "1" "$(head -1 "$FIX/CLAUDE.md" | grep -c '^@AGENTS.md$')" "CLAUDE.md is an @AGENTS.md pointer"
# The forge plan template must win over project-brain's
assert_contains "$(cat "$FIX/docs/plans/_template.md")" "Post-merge verification" "the forge plan template is the one installed"
# Dated-note directories must exist or the layer map is a lie
assert_eq "1" "$([ -d "$FIX/brain/Decisions" ] && echo 1 || echo 0)" "brain/Decisions/ exists"

# Refuses to scaffold over an existing forge project
OUT="$(FORGE_SKIP_CLI=1 FORGE_GITHUB_OWNER=acme-org bash "$S" "$FIX" acme 2>&1; echo "exit=$?")"
assert_contains "$OUT" "exit=1" "refuses to scaffold over an existing forge project"

# An existing .gitignore is appended to, never clobbered
FIX2="$(cd "$(mktemp -d)" && pwd)"
printf 'my-existing-rule\n' > "$FIX2/.gitignore"
FORGE_SKIP_CLI=1 FORGE_GITHUB_OWNER=acme-org bash "$S" "$FIX2" beta >/dev/null 2>&1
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
assert_contains "$(cat "$S")" "-name '*.mdc'" "substitution covers Cursor rule files"
assert_contains "$(cat "$S")" "prettier --write" "scaffold formats the baseline so the first verify is green"

# scaffold.sh renders the forge-ci caller workflows and the mode runbook
FIX="$(cd "$(mktemp -d)" && pwd)"
OUT_TT="$(FORGE_SKIP_CLI=1 FORGE_GITHUB_OWNER=acme-org bash "$S" "$FIX" acme 2>&1)"
assert_eq "acme-org" "$(jq -r '.github.owner' "$FIX/.forge/config.json")" "FORGE_GITHUB_OWNER lands in github.owner"
assert_contains "$OUT_TT" "acme-org/acme (two-tier)" "the summary names the owner and the mode"
# shellcheck disable=SC2016  # literal source snippet
assert_contains "$(cat "$S")" 'gh api "orgs/$FORGE_ORG"' "scaffold probes the org before falling back to the personal login"
assert_eq "1" "$([ -f "$FIX/supabase/migrations/00000000000000_baseline.sql" ] && echo 1 || echo 0)" "scaffold ships the baseline migration so the drift gate has a directory"
assert_eq "1" "$([ -f "$FIX/docs/runbooks/promote-to-production.md" ] && echo 1 || echo 0)" "two-tier keeps the promote runbook"
assert_eq "" "$(jq -r '.pipeline.reviewRequired // ""' "$FIX/.forge/config.json")" "two-tier leaves reviewRequired absent (derived from mode)"
assert_contains "$(cat "$FIX/.github/workflows/cross-model-review.yml")" "required: true" "two-tier review gates by default"
assert_contains "$(cat "$FIX/AGENTS.md")" "Nobody pushes to \`staging\` or \`main\`" "two-tier AGENTS.md keeps both branches"
assert_eq "1" "$([ -f "$FIX/.github/workflows/gates.yml" ] && echo 1 || echo 0)" "scaffold renders the gates caller"
assert_eq "1" "$([ -f "$FIX/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "scaffold default is two-tier (promote caller present)"
assert_eq "0" "$([ -f "$FIX/.github/workflows/ci.yml" ] && echo 1 || echo 0)" "old ci.yml template is gone"
assert_eq "1" "$([ -f "$FIX/.github/pull_request_template.md" ] && echo 1 || echo 0)" "PR template overlaid"
assert_contains "$(cat "$FIX/docs/runbooks/developer-workflow.md")" "origin/staging" "runbook rendered for two-tier"
assert_eq "0" "$(jq '[.permissions.deny[] | select(test("gh pr create"))] | length' "$FIX/.claude/settings.json")" "scaffolded settings never deny opening a PR"
assert_contains "$(jq -c '.permissions.deny' "$FIX/.claude/settings.json")" "--admin" "scaffolded settings deny --admin merges"
rm -rf "$FIX"

# --single-tier decides everything before the first render: no promote caller, no
# promote runbook, advisory review, single-tier runbook, main for both branches.
ST="$(cd "$(mktemp -d)" && pwd)"
OUT_ST="$(FORGE_SKIP_CLI=1 FORGE_GITHUB_OWNER=acme-org bash "$S" "$ST" acme --single-tier 2>&1)"
assert_eq "single-tier" "$(jq -r '.pipeline.mode' "$ST/.forge/config.json")" "--single-tier sets pipeline.mode"
assert_eq "main" "$(jq -r '.branches.integration' "$ST/.forge/config.json")" "--single-tier sets branches.integration=main"
assert_eq "main" "$(jq -r '.branches.production' "$ST/.forge/config.json")" "--single-tier sets branches.production=main"
assert_eq "false" "$(jq -r '.pipeline.reviewRequired' "$ST/.forge/config.json")" "--single-tier sets reviewRequired=false"
assert_eq "0" "$([ -f "$ST/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "single-tier scaffold has no promote caller"
assert_eq "0" "$([ -f "$ST/docs/runbooks/promote-to-production.md" ] && echo 1 || echo 0)" "single-tier scaffold has no promote runbook"
assert_contains "$(cat "$ST/.github/workflows/cross-model-review.yml")" "required: false" "single-tier review is advisory"
assert_contains "$(cat "$ST/.github/workflows/open-pr.yml")" "auto-merge: false" "single-tier auto-merge off"
assert_eq "0" "$(grep -c 'origin/staging' "$ST/docs/runbooks/developer-workflow.md")" "single-tier runbook never mentions a staging branch"
assert_contains "$(cat "$ST/docs/runbooks/developer-workflow.md")" "the PR into
\`main\` is the approval" "single-tier runbook is the single-tier text (PR into main is the approval)"
assert_eq "0" "$(grep -c 'promote PR' "$ST/docs/runbooks/developer-workflow.md")" "single-tier runbook never mentions the promote PR"
assert_contains "$(cat "$ST/AGENTS.md")" "branch from \`origin/main\`" "single-tier AGENTS.md branches from main"
# shellcheck disable=SC2016  # backticks are literal markdown, not a command substitution
assert_eq "0" "$(grep -cF 'to `main` or `main`' "$ST/AGENTS.md")" "single-tier AGENTS.md does not say 'main or main'"
assert_eq "0" "$(grep -c 'two-tier only' "$ST/AGENTS.md")" "single-tier AGENTS.md has no integration tier row"
assert_eq "0" "$(grep -c 'promote PR' "$ST/AGENTS.md")" "single-tier AGENTS.md never mentions the promote PR"
assert_eq "1" "$(head -1 "$ST/CLAUDE.md" | grep -c '^@AGENTS.md$')" "single-tier CLAUDE.md stays an @AGENTS.md pointer"
assert_eq "0" "$(grep -c 'removed:' <<< "$OUT_ST")" "single-tier scaffold never has to remove a caller (nothing two-tier was rendered first)"
assert_eq "0" "$(grep -rl '{{[A-Z_]*}}' "$ST" 2>/dev/null | wc -l | tr -d ' ')" "single-tier scaffold leaves no placeholders"
assert_eq "0" "$(find "$ST" -name '*.bak' -not -path '*/node_modules/*' | wc -l | tr -d ' ')" "in-place edits leave no backup files"
assert_eq "1" "$(FORGE_SKIP_CLI=1 bash "$S" "$(mktemp -d)/x" acme --bogus >/dev/null 2>&1; echo $?)" "an unknown third argument is rejected"
rm -rf "$ST"
