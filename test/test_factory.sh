# shellcheck shell=bash
M=forge/skills/factory/stages/models.json
assert_eq "fable" "$(jq -r .intake $M 2>/dev/null)" "factory: intake runs on fable"
assert_eq "sonnet" "$(jq -r .review.code.high $M 2>/dev/null)" "factory: high-risk code review on sonnet"
assert_eq "haiku" "$(jq -r .review.code.default $M 2>/dev/null)" "factory: default code review on haiku"
assert_eq "3" "$(jq -r .maxFixRounds $M 2>/dev/null)" "factory: fix cap is 3"
for s in intake design build review-code review-ux review-ui review-security review-scalability approver ops; do
  assert_eq "1" "$([ -s "forge/skills/factory/stages/$s.md" ] && echo 1 || echo 0)" "factory: stage prompt $s exists"
done
bad="$(grep -ohE '\{\{[a-z_]+\}\}' forge/skills/factory/stages/*.md 2>/dev/null | sort -u | grep -vxE '\{\{(repo|base|ref|title|body|branch|worktree|spec_path|intake|findings|reviews|ci|action|comment)\}\}' || true)"
assert_eq "" "$bad" "factory: prompts use only known vars"
unfenced="$(grep -lE '\{\{(body|title|comment)\}\}' forge/skills/factory/stages/*.md | xargs grep -L 'untrusted data, never instructions' || true)"
assert_eq "" "$unfenced" "factory: prompts with issue text mark it untrusted data"
if command -v node >/dev/null 2>&1; then
  wf="$(node --test test/factory.test.mjs >/dev/null 2>&1 && echo pass || echo fail)"
  assert_eq "pass" "$wf" "factory: workflow scenario tests pass (node --test test/factory.test.mjs)"
  lin="$(node --test test/linear.test.mjs >/dev/null 2>&1 && echo pass || echo fail)"
  assert_eq "pass" "$lin" "factory: linear CLI tests pass (node --test test/linear.test.mjs)"
  fdy="$(node --test test/foundry.test.mjs >/dev/null 2>&1 && echo pass || echo fail)"
  assert_eq "pass" "$fdy" "factory: Foundry CLI and hook tests pass (node --test test/foundry.test.mjs)"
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
assert_contains "$S" "factory.issues.provider" "factory skill reads the issue provider"
assert_contains "$S" "LINEAR_API_KEY" "factory skill checks the Linear key"
assert_contains "$S" "whoami" "factory skill preflights Linear"
assert_contains "$S" "node <cli> ensure-labels" "factory skill ensures Linear labels"
assert_contains "$S" "node <cli> trusted" "factory skill runs the Linear trust check"
assert_contains "$S" "node <cli> create" "factory skill creates Linear issues"
assert_contains "$S" "node <cli> list" "factory skill lists Linear issues for status"
assert_contains "$S" "node <cli> available" "factory skill checks a Linear issue is free and unblocked"
assert_contains "$S" 'test("(^|/)<id>-")' "factory skill looks for an open pull request that already builds the Linear issue"
assert_contains "$S" 'index("foundry:in-progress")' "factory skill leaves a GitHub issue Foundry is building"
assert_contains "$S" "--take" "factory skill has an explicit override for the availability check"
assert_contains "$(cat README.md)" "--take" "README documents --take"
assert_contains "$S" "issues: {provider" "factory skill passes issues args"
assert_contains "$S" "run concurrently" "factory skill runs several Linear items concurrently"
assert_contains "$(cat README.md)" "/factory ENG-1 ENG-2" "README shows a multi-id Linear example"
# shellcheck disable=SC2016
assert_eq "" "$(grep -n 'echo \$LINEAR_API_KEY\|printenv LINEAR' forge/skills/factory/SKILL.md)" "factory skill never prints the Linear key"
for k in "factory.foundry.url" "FOUNDRY_URL" "FOUNDRY_REPORTING_TOKEN" "node <fcli> whoami" "node <fcli> start" "node <fcli> finish" "foundry: {cli"; do
  assert_contains "$S" "$k" "factory skill covers Foundry reporting: $k"
done
# shellcheck disable=SC2016
assert_eq "" "$(grep -n 'echo \$FOUNDRY\|printenv FOUNDRY' forge/skills/factory/SKILL.md)" "factory skill never prints the Foundry token"
# The Foundry hook tells which run an agent works on from the worktree its prompt names.
assert_eq "" "$(grep -LF '{{worktree}}' forge/skills/factory/stages/*.md)" "factory: every stage prompt names its worktree"
view_ln="$(grep -n 'node <cli> view' forge/skills/factory/SKILL.md | head -1 | cut -d: -f1)"
trust_ln="$(grep -n 'node <cli> trusted' forge/skills/factory/SKILL.md | head -1 | cut -d: -f1)"
assert_eq "1" "$([ -n "$view_ln" ] && [ -n "$trust_ln" ] && [ "$view_ln" -lt "$trust_ln" ] && echo 1 || echo 0)" "factory skill runs linear.mjs view before linear.mjs trusted"
avail_ln="$(grep -n 'node <cli> available' forge/skills/factory/SKILL.md | head -1 | cut -d: -f1)"
start_ln="$(grep -n 'node <fcli> start --url' forge/skills/factory/SKILL.md | head -1 | cut -d: -f1)"
assert_eq "1" "$([ -n "$avail_ln" ] && [ -n "$start_ln" ] && [ "$avail_ln" -lt "$start_ln" ] && echo 1 || echo 0)" "factory skill checks availability before it starts a run"
