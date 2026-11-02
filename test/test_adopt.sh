# shellcheck shell=bash
A=forge/scripts/adopt-audit.sh
FIX="$(cd "$(mktemp -d)" && pwd)"
printf '# Existing\n\nDo not overwrite me.\n' > "$FIX/CLAUDE.md"
mkdir -p "$FIX/docs/plans"

OUT="$(bash "$A" "$FIX")"
assert_contains "$OUT" "present: entry point (CLAUDE.md)" "detects an existing CLAUDE.md"
assert_contains "$OUT" "present: docs/plans"    "detects an existing docs/plans"
assert_contains "$OUT" "missing: brain/CONTEXT.md" "detects a missing brain"
assert_contains "$OUT" "missing: .forge/config.json" "detects a missing forge config"

# The audit must be strictly read-only
BEFORE="$(cksum < "$FIX/CLAUDE.md")"
bash "$A" "$FIX" >/dev/null
assert_eq "$BEFORE" "$(cksum < "$FIX/CLAUDE.md")" "audit never modifies a file"
assert_eq "0" "$([ -d "$FIX/brain" ] && echo 1 || echo 0)" "audit never creates a directory"

# It must report a count so a human can see the size of the job
assert_contains "$OUT" "summary=" "reports a summary line"

# A fully adopted project should report nothing missing
FULL="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$FULL/.forge" "$FULL/.claude/rules" "$FULL/brain/Decisions" "$FULL/brain/Technical" \
         "$FULL/docs/specs" "$FULL/docs/plans" "$FULL/docs/runbooks" "$FULL/supabase" "$FULL/.github/workflows"
jq -n '{project:"x", pipeline:{mode:"single-tier", packageManager:"pnpm", forgeCi:"v1"}}' > "$FULL/.forge/config.json"
jq -n '{vault:"/tmp/v"}' > "$FULL/.forge/local.json"
cp forge/templates/repo/.claude/settings.json "$FULL/.claude/settings.json"
printf '.claude/worktrees/\n' > "$FULL/.gitignore"
touch "$FULL/.worktreeinclude"
touch "$FULL/CLAUDE.md" "$FULL/brain/CONTEXT.md" "$FULL/brain/STATE.md" \
      "$FULL/.claude/rules/supabase.md" "$FULL/docs/plans/_template.md" \
      "$FULL/.github/workflows/ci.yml" \
      "$FULL/.github/workflows/gates.yml" "$FULL/.github/workflows/open-pr.yml" \
      "$FULL/.github/workflows/cross-model-review.yml" \
      "$FULL/.github/pull_request_template.md" "$FULL/docs/runbooks/developer-workflow.md"
printf '{"scripts":{"verify":"x","typecheck":"x","lint":"x","test":"x","test:db":"x","test:e2e":"x"}}' > "$FULL/package.json"
OUTF="$(bash "$A" "$FULL")"
assert_eq "0" "$(printf '%s' "$OUTF" | grep -c '^missing:' || true)" "a fully adopted project reports nothing missing"
assert_contains "$OUTF" "present: pipeline: .forge/config.json pipeline block" "a fully adopted single-tier project has the pipeline block"
assert_contains "$OUTF" "present: pipeline: caller .github/workflows/gates.yml" "a fully adopted project has the gates caller"
# gates.yml in this fixture is empty — it carries no forge-ci marker, so it is the
# consumer's own workflow, not the caller. The audit says so rather than counting it.
assert_contains "$OUTF" "present: pipeline: caller .github/workflows/gates.yml (not a forge-ci caller)" "a same-named workflow without the forge-ci marker is flagged as not a forge-ci caller"
assert_contains "$OUTF" "legacy: .github/workflows/ci.yml" "the pre-pipeline ci.yml is reported as a legacy row"
printf 'jobs:\n  gates:\n    uses: NetNerd-Ventures/forge-ci/.github/workflows/gates.yml@v1\n' > "$FULL/.github/workflows/gates.yml"
OUTF2="$(bash "$A" "$FULL")"
assert_eq "0" "$(printf '%s' "$OUTF2" | grep -c 'gates.yml (not a forge-ci caller)' || true)" "a real forge-ci caller is not flagged"
assert_contains "$OUTF2" "present: pipeline: caller .github/workflows/gates.yml" "a real forge-ci caller is still present"

# Legacy deploy workflows from forge 1.1.0 are named, never touched.
LEG="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$LEG/.github/workflows"
printf 'name: deploy\n' > "$LEG/.github/workflows/deploy-production.yml"
OUTL="$(bash "$A" "$LEG")"
assert_contains "$OUTL" "legacy: .github/workflows/deploy-production.yml" "a 1.1.0 deploy-production workflow is reported as a legacy row"
assert_eq "1" "$([ -f "$LEG/.github/workflows/deploy-production.yml" ] && echo 1 || echo 0)" "the audit never deletes a legacy workflow"
assert_eq "0" "$(printf '%s' "$OUTL" | grep -c '^legacy: .github/workflows/deploy-staging.yml' || true)" "an absent legacy workflow gets no row"
rm -rf "$LEG"

# A two-tier config with no caller workflows yet lists them missing, and the derived
# mode line names the branches it came from.
TWO="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$TWO/.forge"
jq -n '{branches:{integration:"staging", production:"main"}, pipeline:{mode:"two-tier", packageManager:"pnpm", forgeCi:"v1"}}' > "$TWO/.forge/config.json"
OUT2="$(bash "$A" "$TWO")"
assert_contains "$OUT2" "missing: pipeline: caller .github/workflows/gates.yml" "two-tier repo with no workflows reports the gates caller missing"
assert_contains "$OUT2" "missing: pipeline: caller .github/workflows/open-pr.yml" "two-tier repo with no workflows reports the open-pr caller missing"
assert_contains "$OUT2" "missing: pipeline: caller .github/workflows/cross-model-review.yml" "two-tier repo with no workflows reports the cross-model-review caller missing"
assert_contains "$OUT2" "missing: pipeline: caller .github/workflows/promote.yml" "two-tier repo with no workflows reports the promote caller missing"
assert_contains "$OUT2" "pipeline: mode = two-tier (branches.integration=staging, branches.production=main)" "the mode line names the branches it came from"
rm -rf "$TWO"

# A proposed caller (an earlier /forge-adopt run left a .forge-proposed file) is
# reported distinctly from missing.
PROP="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$PROP/.forge" "$PROP/.github/workflows"
jq -n '{pipeline:{mode:"single-tier", packageManager:"pnpm", forgeCi:"v1"}}' > "$PROP/.forge/config.json"
touch "$PROP/.github/workflows/gates.yml.forge-proposed"
OUTP="$(bash "$A" "$PROP")"
assert_contains "$OUTP" "proposed: pipeline: caller .github/workflows/gates.yml" "a .forge-proposed caller is reported as proposed, not missing"
assert_eq "0" "$(printf '%s' "$OUTP" | grep -c '^missing: pipeline: caller .github/workflows/gates.yml$' || true)" "a proposed caller is not also counted as missing"
rm -rf "$PROP"

assert_eq "1" "$(bash "$A" /nonexistent >/dev/null 2>&1; echo $?)" "refuses a directory that does not exist"

rm -rf "$FIX" "$FULL"

# An AGENTS.md is an entry point too. council uses one (CLEO-managed) and the audit
# reported "missing: CLAUDE.md", which reads as "no entry point at all" — it would have
# created a second, competing entry point next to a file another tool manages.
AG="$(cd "$(mktemp -d)" && pwd)"
printf '# Agents\n' > "$AG/AGENTS.md"
OUTA="$(bash "$A" "$AG")"
assert_contains "$OUTA" "present: entry point (AGENTS.md)" "AGENTS.md counts as an entry point"
assert_eq "0" "$(printf '%s' "$OUTA" | grep -c 'missing: entry point' || true)" "AGENTS.md is not reported as a missing entry point"

NEITHER="$(cd "$(mktemp -d)" && pwd)"
OUTN="$(bash "$A" "$NEITHER")"
assert_contains "$OUTN" "missing: entry point (CLAUDE.md or AGENTS.md)" "names both options when neither exists"
rm -rf "$AG" "$NEITHER"

# The parallel-work layer: worktree env carry-over, the ignore line, the deny baseline.
assert_contains "$OUT" "missing: .worktreeinclude" "detects a missing .worktreeinclude"
assert_contains "$OUT" "missing: gitignore: .claude/worktrees/" "detects .claude/worktrees/ not ignored"
assert_contains "$OUT" "missing: permissions: deny baseline in .claude/settings.json" "detects a missing deny baseline"
assert_contains "$OUTF" "present: permissions: deny baseline in .claude/settings.json" "a repo carrying the template deny rules has the baseline"
PW="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$PW/.claude"
printf '.claude/\n' > "$PW/.gitignore"
jq -n '{permissions:{deny:["Bash(sudo *)"]}}' > "$PW/.claude/settings.json"
OUTPW="$(bash "$A" "$PW")"
assert_contains "$OUTPW" "present: gitignore: .claude/worktrees/" "ignoring all of .claude/ counts as ignoring its worktrees"
assert_contains "$OUTPW" "missing: permissions: deny baseline in .claude/settings.json" "a settings file without the baseline rules is reported missing"
rm -rf "$PW"
