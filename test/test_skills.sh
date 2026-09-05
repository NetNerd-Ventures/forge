# shellcheck shell=bash
# shellcheck disable=SC2043  # one entry today; Phase 2 and 3 add forge-init, forge-adopt, vault-sync
for s in project-brain; do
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
