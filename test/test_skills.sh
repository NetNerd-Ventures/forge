# shellcheck shell=bash
for s in project-brain forge-init factory; do
  f="forge/skills/$s/SKILL.md"
  assert_eq "1" "$([ -f "$f" ] && echo 1 || echo 0)" "$s SKILL.md exists"
  if head -1 "$f" 2>/dev/null | grep -q '^---$'; then
    assert_eq "1" "1" "$s SKILL.md opens with frontmatter"
  else
    assert_eq "1" "0" "$s SKILL.md opens with frontmatter"
  fi
  assert_contains "$(sed -n '1,20p' "$f" 2>/dev/null)" "name: $s" "$s frontmatter declares name: $s"
  assert_contains "$(sed -n '1,20p' "$f" 2>/dev/null)" "description:" "$s frontmatter has a description"
done
assert_eq "7" "$(find forge/skills/project-brain/templates -name '*.md' 2>/dev/null | wc -l | tr -d ' ')" "project-brain ships 7 templates"
assert_eq "1" "$([ -f forge/skills/project-brain/templates/AGENTS.md ] && echo 1 || echo 0)" "project-brain ships an AGENTS.md template"
assert_eq "1" "$(head -1 forge/skills/project-brain/templates/CLAUDE.md | grep -c '^@AGENTS.md$')" "project-brain CLAUDE.md is an @AGENTS.md pointer"

assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "provision-github.sh" "forge-init references the provisioning scripts"
for s in forge-init forge-adopt; do
  assert_eq "0" "$(grep -c 'vault-bootstrap.sh' "forge/skills/$s/SKILL.md")" "$s does not bootstrap a vault"
  assert_contains "$(cat "forge/skills/$s/SKILL.md")" "forge-vault" "$s points at forge-vault for a vault"
done
assert_contains "$(sed -n '1,20p' forge/commands/forge-init.md)" "description:" "the command has frontmatter"
# forge-adopt now exists (built in this phase) — forge-init may cross-reference it
# for the bootstrap-dispatch distinction, but stays greenfield-only otherwise.
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "Greenfield only" "forge-init still states it is greenfield-only"
# The cost warning has to reach the operator through the skill, not only the script
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "free tier" "forge-init surfaces the supabase cost warning"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "never print" "forge-init restates the no-secrets rule"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "single-tier" "forge-init names the single-tier mode a declined second Supabase project sets"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "render-callers.sh" "forge-init re-renders callers when the mode is decided"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "PIPELINE_ENABLED" "forge-init hands off PIPELINE_ENABLED"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "bootstrap=true" "forge-init names the adopted-repo bootstrap dispatch"

A=forge-vault/agents/vault-librarian.md
assert_eq "1" "$([ -f "$A" ] && echo 1 || echo 0)" "vault-librarian agent exists"
assert_contains "$(sed -n '1,20p' "$A")" "description:" "agent has a description"
assert_contains "$(sed -n '1,20p' "$A")" "tools:" "agent declares its tools"
assert_contains "$(cat forge-vault/templates/vault/session-note.md)" "Decisions" "session note template has a decisions section"
assert_contains "$(cat "$A")" "never invent" "the librarian is told not to invent decisions"
# STATE.md pruning and ADR promotion are forge's /wrap; the librarian keeps to the vault.
assert_eq "0" "$(grep -c 'Prune STATE.md\|brain/Decisions' "$A" 2>/dev/null || true)" "the librarian leaves STATE.md and ADRs to /wrap"
assert_contains "$(cat "$A" 2>/dev/null)" "/wrap" "the librarian points at /wrap for the repo side"

# forge-vault ships the vault skill and its own command; forge has neither.
V=forge-vault/skills/vault-sync/SKILL.md
assert_contains "$(sed -n '1,20p' "$V" 2>/dev/null)" "name: vault-sync" "forge-vault ships the vault-sync skill"
assert_contains "$(cat forge-vault/commands/vault-wrap.md 2>/dev/null)" "vault-sync" "/vault-wrap invokes vault-sync"
assert_contains "$(sed -n '1,10p' forge-vault/commands/vault-wrap.md 2>/dev/null)" "description:" "/vault-wrap has frontmatter"
assert_eq "1" "$([ -x forge-vault/scripts/vault-bootstrap.sh ] && echo 1 || echo 0)" "forge-vault ships the bootstrap script"
assert_eq "1" "$([ -f forge/commands/wrap.md ] && echo 1 || echo 0)" "/wrap command exists"
assert_contains "$(sed -n '1,10p' forge/commands/wrap.md)" "description:" "/wrap has frontmatter"

# forge's /wrap is the repo side only: STATE.md, Session-Log, ADRs. No vault.
W=forge/skills/wrap/SKILL.md
assert_contains "$(sed -n '1,10p' "$W" 2>/dev/null)" "name: wrap" "forge ships a wrap skill"
for k in "brain/STATE.md" "Session-Log.md" "brain/Decisions/" "Do not commit" "## YYYY-MM-DD"; do
  assert_contains "$(cat "$W" 2>/dev/null)" "$k" "wrap skill covers $k"
done
assert_eq "0" "$(grep -ci 'vault' "$W" forge/commands/wrap.md 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')" "wrap skill and command never mention a vault"
assert_contains "$(cat forge/commands/wrap.md)" "wrap" "/wrap invokes the wrap skill"
assert_eq "0" "$(grep -rl 'vault-sync' forge/commands forge/skills 2>/dev/null | wc -l | tr -d ' ')" "nothing in forge invokes vault-sync"

A2=forge/agents/spec-interviewer.md
assert_eq "1" "$([ -f "$A2" ] && echo 1 || echo 0)" "spec-interviewer agent exists"
assert_contains "$(cat "$A2")" "docs/specs/" "writes specs to docs/specs/"
assert_contains "$(cat "$A2")" "-dialogue.md" "writes the dialogue next to the spec"
assert_eq "0" "$(grep -ci 'vault\|Thinking/' "$A2")" "the interviewer never writes to a vault"
assert_contains "$(cat "$A2")" "writing-plans" "hands off to writing-plans"
assert_contains "$(cat "$A2")" "CONTEXT.md" "reads the project brain before interviewing"

A3=forge/agents/supabase-guardian.md
assert_eq "1" "$([ -f "$A3" ] && echo 1 || echo 0)" "supabase-guardian agent exists"
assert_contains "$(cat "$A3")" "migration-facts.sh" "guardian uses the fact extractor"
assert_contains "$(cat "$A3")" "read-only" "guardian is declared read-only"
assert_contains "$(cat "$A3")" "VERDICT:" "guardian ends with an explicit verdict"
# Every mention of an applying command must sit inside a prohibition, not an instruction.
assert_eq "0" "$(grep -i 'db push' "$A3" | grep -vic 'never' || true)" "every db push mention in the guardian is a prohibition"

A4=forge/agents/deploy-verifier.md
assert_eq "1" "$([ -f "$A4" ] && echo 1 || echo 0)" "deploy-verifier agent exists"
assert_contains "$(cat "$A4")" "deploy-facts.sh" "verifier uses the fact extractor"
assert_contains "$(cat "$A4")" "VERDICT:" "verifier ends with an explicit verdict"
assert_contains "$(cat "$A4")" "never adjectives" "verifier is told to report values, not adjectives"
assert_contains "$(cat "$A4")" "Absence of evidence" "verifier treats an unrunnable check as a failure"

assert_eq "1" "$([ -f forge/skills/promote/SKILL.md ] && echo 1 || echo 0)" "promote skill exists"
assert_contains "$(cat forge/skills/promote/SKILL.md)" "promote-preflight.sh" "promote runs the preflight"
assert_contains "$(cat forge/skills/promote/SKILL.md)" "deploy-verifier" "promote consults deploy-verifier"
assert_contains "$(cat forge/skills/promote/SKILL.md)" "supabase-guardian" "promote consults supabase-guardian"
assert_contains "$(cat forge/skills/promote/SKILL.md)" "origin/<production>" "the guardian is given the production base, not the integration branch"
assert_eq "0" "$(grep -c 'origin/main' forge/skills/promote/SKILL.md)" "promote never hardcodes main — branches come from config"
assert_contains "$(cat forge/skills/promote/SKILL.md)" "Never merge the PR yourself" "promote does not merge"
assert_contains "$(cat forge/skills/promote/SKILL.md)" "gh pr comment" "promote comments verdicts on the standing PR"
assert_eq "0" "$(grep -c 'gh pr create' forge/skills/promote/SKILL.md)" "promote never opens a new PR"
assert_eq "1" "$([ -f forge/commands/promote.md ] && echo 1 || echo 0)" "/promote command exists"

assert_eq "1" "$([ -f forge/skills/forge-adopt/SKILL.md ] && echo 1 || echo 0)" "forge-adopt skill exists"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "adopt-audit.sh" "adopt runs the audit"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "AUDIT" "adopt uses project-brain in audit mode"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" ".forge-proposed" "conflicts land as proposed files"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "never overwrite" "adopt states the no-overwrite rule"
assert_eq "1" "$([ -f forge/commands/forge-adopt.md ] && echo 1 || echo 0)" "/forge-adopt command exists"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "render-callers.sh" "adopt renders the pipeline callers"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "pipeline-github.sh" "adopt provisions the pipeline"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "transfer-repo.sh" "adopt names the org-transfer script"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "--bootstrap" "adopt names the migrations bootstrap flag"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "bootstrap=true" "adopt names the one-off bootstrap dispatch"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "hasMigrations=false" "adopt states the no-migrations ledger case"
assert_contains "$(cat forge/skills/forge-adopt/SKILL.md)" "owned by an organization" "adopt states the merge queue and org secrets need an org owner"
assert_contains "$(cat README.md)" "/plugin marketplace add NetNerd-Ventures/forge" "README install line names the current repo"

assert_eq "1" "$([ -f forge/skills/catchup/SKILL.md ] && echo 1 || echo 0)" "catchup skill exists"
assert_contains "$(cat forge/skills/catchup/SKILL.md)" "forge_recall" "catchup uses the recall lib"
assert_contains "$(cat forge/skills/catchup/SKILL.md)" "any git repo" "catchup states it works outside forge projects"
assert_eq "0" "$(grep -ci 'session note' forge/skills/catchup/SKILL.md)" "catchup describes Session-Log entries, not vault session notes"
assert_contains "$(cat forge/skills/catchup/SKILL.md)" "Session-Log" "catchup names the Session-Log as its session source"
assert_contains "$(cat forge/skills/catchup/SKILL.md)" "One concrete next action" "catchup commits to one next action"
assert_eq "1" "$([ -f forge/commands/catchup.md ] && echo 1 || echo 0)" "/catchup command exists"
assert_contains "$(cat forge-vault/agents/vault-librarian.md)" "Right now" "the librarian maintains the Right now block"
assert_contains "$(cat forge-vault/agents/vault-librarian.md)" "rendered view, not a source" "the Right now block is not a second source of truth"

assert_eq "2.0.0" "$(jq -r '.version' forge/.claude-plugin/plugin.json)" "plugin version is 2.0.0"
assert_eq "2.0.0" "$(jq -r '.plugins[0].version // empty' .claude-plugin/marketplace.json)" "marketplace entry pins forge 2.0.0"
assert_contains "$(cat README.md)" "NetNerd-Ventures/forge-ci" "README names the forge-ci repo"
