# shellcheck shell=bash
for s in project-brain forge-init; do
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
assert_eq "6" "$(find forge/skills/project-brain/templates -name '*.md' 2>/dev/null | wc -l | tr -d ' ')" "project-brain ships 6 templates"

assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "provision-github.sh" "forge-init references the provisioning scripts"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "vault-bootstrap.sh" "forge-init references vault bootstrap"
assert_contains "$(sed -n '1,20p' forge/commands/forge-init.md)" "description:" "the command has frontmatter"
# The skill must not promise anything Phase 2 does not build
assert_eq "0" "$(grep -c 'forge-adopt' forge/skills/forge-init/SKILL.md || true)" "forge-init does not reference the unbuilt adopt skill"
# The cost warning has to reach the operator through the skill, not only the script
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "free tier" "forge-init surfaces the supabase cost warning"
assert_contains "$(cat forge/skills/forge-init/SKILL.md)" "never print" "forge-init restates the no-secrets rule"
