# shellcheck shell=bash
R=README.md
assert_eq "1" "$([ -f AGENTS.md ] && echo 1 || echo 0)" "repo has AGENTS.md"
assert_eq "1" "$(head -1 CLAUDE.md | grep -c '^@AGENTS.md$')" "repo CLAUDE.md starts with @AGENTS.md"
assert_eq "1" "$([ -f brain/STATE.md ] && echo 1 || echo 0)" "repo has brain/STATE.md"
assert_contains "$(cat AGENTS.md)" "## Context & handoff" "repo AGENTS.md has Context & handoff"
assert_contains "$(cat brain/STATE.md)" "Last updated:" "STATE.md has Last updated"
for c in forge-init forge-adopt wrap promote; do
  assert_contains "$(cat "$R")" "/$c" "README documents /$c"
done
for a in spec-interviewer supabase-guardian deploy-verifier vault-librarian; do
  assert_contains "$(cat "$R")" "$a" "README documents the $a agent"
done
assert_contains "$(cat "$R")" "free tier" "README carries the Supabase cost warning"
assert_eq "2.1.1" "$(jq -r '.version' forge/.claude-plugin/plugin.json)" "version is 2.1.1"

# Every skill and agent on disk, in both plugins, must be documented
for f in forge/agents/*.md forge-vault/agents/*.md; do
  n="$(basename "$f" .md)"
  assert_contains "$(cat "$R")" "$n" "README documents the $n agent file"
done
assert_contains "$(cat "$R")" "## forge-vault" "README has a forge-vault section"
assert_contains "$(cat "$R")" "/vault-wrap" "README documents /vault-wrap"
assert_contains "$(cat "$R")" "forge-vault@netnerd-forge" "README says how to install forge-vault"
assert_contains "$(cat docs/runbooks/forge-maintenance.md)" "forge-vault@netnerd-forge" "runbook installs forge-vault"
assert_contains "$(cat docs/runbooks/forge-maintenance.md)" "stops archiving prompts" "runbook warns 2.0.0 stops prompt capture without forge-vault"
assert_contains "$(cat AGENTS.md)" "forge-vault/" "AGENTS.md layout lists forge-vault/"
for f in forge/skills/*/SKILL.md forge-vault/skills/*/SKILL.md; do
  n="$(basename "$(dirname "$f")")"
  assert_contains "$(cat "$R")" "$n" "README documents the $n skill"
done
# Every hook event must be documented
for e in PreToolUse UserPromptSubmit SessionStart PostToolUse SubagentStop Stop; do
  assert_contains "$(cat "$R")" "$e" "README documents the $e hook"
done
# The maintenance runbook must cover the two-level cache that bit us
M=docs/runbooks/forge-maintenance.md
assert_eq "1" "$([ -f "$M" ] && echo 1 || echo 0)" "maintenance runbook exists"
assert_contains "$(cat "$M")" "marketplace" "runbook covers the marketplace clone"
assert_contains "$(cat "$M")" "install.sh" "runbook covers re-running the statusline installer"
# The /factory rollout runbook names every per-repo prerequisite
F=docs/runbooks/factory-rollout.md
for k in factory-machine-setup.sh apply-rulesets.sh PIPELINE_ENABLED "--merge" "factory:approved-merge" "marketplace update"; do
  assert_contains "$(cat "$F" 2>/dev/null)" "$k" "factory rollout runbook covers $k"
done

# AGENTS.md is canonical; CLAUDE.md is an @AGENTS.md pointer.
AM=forge/templates/repo/AGENTS.md
CM=forge/templates/repo/CLAUDE.md
assert_eq "1" "$(head -1 "$CM" | grep -c '^@AGENTS.md$')" "CLAUDE.md template starts with @AGENTS.md"
assert_eq "0" "$(grep -c 'deploy-production.yml' "$AM")" "AGENTS.md template no longer mentions deploy-production.yml"
assert_contains "$(cat "$AM")" "developer-workflow.md" "AGENTS.md template points at the developer-workflow runbook"
assert_contains "$(cat "$AM")" "## Context & handoff" "AGENTS.md has Context & handoff"
assert_contains "$(cat "$AM")" "## Hard constraints" "AGENTS.md has Hard constraints"
assert_contains "$(cat "$AM")" "## Required skills" "AGENTS.md has Required skills"
assert_contains "$(cat "$AM")" "same PR" "AGENTS.md handoff updates STATE.md in the same PR"

## Pipeline section, hooks and knowledge-layers rows the pipeline work adds
assert_contains "$(cat "$R")" "## Pipeline" "README has a Pipeline section"
assert_contains "$(cat "$R")" "two-tier" "README names the two-tier mode"
assert_contains "$(cat "$R")" "single-tier" "README names the single-tier mode"
assert_contains "$(cat "$R")" "NetNerd-Ventures/forge-ci" "README names the forge-ci repo the callers pin a tag from"
assert_contains "$(cat "$R")" "Opening a PR is never blocked" "README says the guard never blocks opening a PR"
assert_eq "0" "$(grep -c 'gh pr create. (the pipeline opens PRs on push)' "$R" || true)" "README no longer claims gh pr create is blocked"
# Install covers prerequisites, the status line clone, upgrading and /factory machine setup
for k in "### Prerequisites" "gh repo clone NetNerd-Ventures/forge" "/plugin marketplace update netnerd-forge" "factory-machine-setup.sh" "LINEAR_API_KEY" "FOUNDRY_URL" "FOUNDRY_REPORTING_TOKEN"; do
  assert_contains "$(cat "$R")" "$k" "README install covers $k"
done
# The documentation index links every runbook and spec that exists
assert_contains "$(cat "$R")" "## Documentation" "README has a Documentation section"
for f in docs/runbooks/*.md docs/specs/*.md; do
  # /factory writes one spec per item (factory-run.js spec_path); those stay out of the index.
  case "$f" in docs/specs/factory-*) continue ;; esac
  assert_contains "$(cat "$R")" "($f)" "README links $f"
done
assert_contains "$(cat "$R")" "supabase db push" "README's hooks table names the supabase db push guard"
assert_contains "$(cat "$R")" "developer-workflow.md" "README's knowledge-layers table has the runbook row"
assert_eq "0" "$(grep -c 'deploy-production.yml\|deploy-staging.yml\|supabase migration list\|production environment approval' "$R" || true)" "README no longer describes the old direct-deploy flow"

# The Database section must be mode-neutral: parameterised, no bare branch names
DB_SECTION="$(awk '/^## Database/{f=1;next} /^## /{f=0} f' "$AM")"
assert_contains "$DB_SECTION" "{{PRODUCTION}}" "AGENTS.md Database section is parameterised with {{PRODUCTION}}"
assert_eq "0" "$(printf '%s' "$DB_SECTION" | grep -ocE '\bstaging\b|\bmain\b')" "AGENTS.md Database section has no bare staging/main words"

# Onboarding a new GitHub organization (fsmgmt first)
O=docs/runbooks/org-onboarding.md
assert_eq "1" "$([ -f "$O" ] && echo 1 || echo 0)" "org onboarding runbook exists"
for term in FORGE_CI_APP_ID extraKnownMarketplaces GITHUB_TOKEN PIPELINE_ENABLED forge-adopt; do
  assert_contains "$(cat "$O" 2>/dev/null)" "$term" "org onboarding runbook covers $term"
done
assert_contains "$(cat "$O" 2>/dev/null)" "Actions policy" "org onboarding runbook covers the org's Actions policy"
assert_contains "$(cat "$O" 2>/dev/null)" "GitHub Team" "org onboarding runbook covers the GitHub plan needed for private repos"

# Public repo: MIT license, declared in the manifest and the README
assert_eq "MIT License" "$(head -1 LICENSE 2>/dev/null)" "LICENSE is MIT"
assert_eq "MIT" "$(jq -r '.license // empty' forge/.claude-plugin/plugin.json)" "plugin.json declares the MIT license"
assert_contains "$(cat "$R")" "## License" "README has a License section"

# Marketplace renamed to netnerd-forge (1.7.0). The old name survives only in
# the migration section of forge-maintenance.md (and in dated history).
old_hits="$(grep -n 'andybass-forge' AGENTS.md CLAUDE.md docs/runbooks/*.md 2>/dev/null \
  | grep -v '^docs/runbooks/forge-maintenance.md:' || true)"
assert_eq "" "$old_hits" "user-facing docs use netnerd-forge"
mig="$(awk '/^## Migrating from the old marketplace name/{f=1} f' docs/runbooks/forge-maintenance.md)"
assert_contains "$mig" "/plugin marketplace remove andybass-forge" "migration removes the old marketplace"
assert_contains "$mig" "/plugin install forge@netnerd-forge" "migration installs forge@netnerd-forge"
assert_eq "" "$(awk '/^## Migrating from the old marketplace name/{exit} {print}' docs/runbooks/forge-maintenance.md | grep -n 'andybass-forge' || true)" "forge-maintenance.md names andybass-forge only in its migration section"
assert_eq "" "$(grep -n 'andybass-forge' README.md | grep -v 'Installed before 1.7.0' || true)" "README names the old marketplace only in its upgrade pointer"
assert_contains "$(cat README.md)" "Installed before 1.7.0 (marketplace \`andybass-forge\`)" "README upgrade pointer names the old marketplace plainly"
# This repo's own project settings follow the rename too (guard-protected: edited by hand).
assert_eq "0" "$(grep -c 'andybass-forge' .claude/settings.json || true)" "repo project settings use netnerd-forge"
# Migration order: projects before the machine, so an unmigrated project cannot
# re-add the old marketplace next to the new one (forge would load twice).
proj_line="$(printf '%s\n' "$mig" | grep -n 'Each existing project' | head -1 | cut -d: -f1)"
mach_line="$(printf '%s\n' "$mig" | grep -n 'Each machine' | head -1 | cut -d: -f1)"
assert_eq "1" "$([ -n "$proj_line" ] && [ -n "$mach_line" ] && [ "$proj_line" -lt "$mach_line" ] && echo 1 || echo 0)" "migration does projects before the machine"
assert_contains "$mig" "settings.local.json" "migration leftover check covers local-scope settings"
assert_eq "0" "$(printf '%s' "$mig" | grep -c '[~]/Development' || true)" "migration names no personal folder layout"
assert_contains "$mig" "two forge entries" "migration says how to spot forge loaded twice"

# forge works without Obsidian: only the forge-vault pointer lines in init and adopt
# may name the vault layer. Plain "vault" is allowed (project-brain/audit.sh uses it
# for the repo's own brain/ folder).
VAULT_RE='obsidian|forge-vault|vault-(bootstrap|sync|librarian)|\.vault\b|forge_hook_vault|Prompts/'
assert_eq "forge/skills/forge-adopt/SKILL.md forge/skills/forge-init/SKILL.md" \
  "$(grep -rliE "$VAULT_RE" forge/ | sort | tr '\n' ' ' | sed 's/ $//')" "only init and adopt mention the vault layer"
for f in forge/skills/forge-init/SKILL.md forge/skills/forge-adopt/SKILL.md; do
  assert_eq "1" "$(grep -ciE "$VAULT_RE" "$f")" "$f names the vault layer on one pointer line"
done
