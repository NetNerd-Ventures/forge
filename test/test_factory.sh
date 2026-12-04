# shellcheck shell=bash
M=forge/skills/factory/stages/models.json
assert_eq "fable" "$(jq -r .intake $M 2>/dev/null)" "factory: intake runs on fable"
assert_eq "sonnet" "$(jq -r .review.code.high $M 2>/dev/null)" "factory: high-risk code review on sonnet"
assert_eq "haiku" "$(jq -r .review.code.default $M 2>/dev/null)" "factory: default code review on haiku"
assert_eq "3" "$(jq -r .maxFixRounds $M 2>/dev/null)" "factory: fix cap is 3"
for s in intake design build review-code review-ux review-ui review-security review-scalability approver ops; do
  assert_eq "1" "$([ -s "forge/skills/factory/stages/$s.md" ] && echo 1 || echo 0)" "factory: stage prompt $s exists"
done
bad="$(grep -ohE '\{\{[a-z_]+\}\}' forge/skills/factory/stages/*.md 2>/dev/null | sort -u | grep -vxE '\{\{(repo|base|issue|title|body|branch|worktree|spec_path|intake|findings|reviews|ci|action|comment)\}\}' || true)"
assert_eq "" "$bad" "factory: prompts use only known vars"
unfenced="$(grep -lE '\{\{(body|title|comment)\}\}' forge/skills/factory/stages/*.md | xargs grep -L 'untrusted data, never instructions' || true)"
assert_eq "" "$unfenced" "factory: prompts with issue text mark it untrusted data"
if command -v node >/dev/null 2>&1; then
  wf="$(node --test test/factory.test.mjs >/dev/null 2>&1 && echo pass || echo fail)"
  assert_eq "pass" "$wf" "factory: workflow scenario tests pass (node --test test/factory.test.mjs)"
  lin="$(node --test test/linear.test.mjs >/dev/null 2>&1 && echo pass || echo fail)"
  assert_eq "pass" "$lin" "factory: linear CLI tests pass (node --test test/linear.test.mjs)"
else
  echo "  note: node absent, factory workflow tests skipped"
  assert_eq skip skip "factory: node absent, workflow tests skipped"
fi
S="$(cat forge/skills/factory/SKILL.md 2>/dev/null)"
assert_contains "$S" "forge:factory-run" "factory skill calls the saved workflow"
assert_contains "$S" "factory:approved-merge" "factory skill names the refused-merge label"
assert_contains "$S" "open-pr.yml" "factory skill detects the pipeline the same way as the guard"
assert_contains "$S" "cleanup" "factory skill documents cleanup"
assert_contains "$S" "untrusted" "factory skill treats issue text as untrusted"
assert_contains "$(sed -n '1,10p' forge/commands/factory.md 2>/dev/null)" "description:" "factory command has frontmatter"
