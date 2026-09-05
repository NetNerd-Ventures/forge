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
BEFORE="$(md5 -q "$FIX/CLAUDE.md")"
bash "$A" "$FIX" >/dev/null
assert_eq "$BEFORE" "$(md5 -q "$FIX/CLAUDE.md")" "audit never modifies a file"
assert_eq "0" "$([ -d "$FIX/brain" ] && echo 1 || echo 0)" "audit never creates a directory"

# It must report a count so a human can see the size of the job
assert_contains "$OUT" "summary=" "reports a summary line"

# A fully adopted project should report nothing missing
FULL="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$FULL/.forge" "$FULL/.claude/rules" "$FULL/brain/Decisions" "$FULL/brain/Technical" \
         "$FULL/docs/specs" "$FULL/docs/plans" "$FULL/docs/runbooks" "$FULL/supabase" "$FULL/.github/workflows"
jq -n '{project:"x"}' > "$FULL/.forge/config.json"
jq -n '{vault:"/tmp/v"}' > "$FULL/.forge/local.json"
jq -n '{}' > "$FULL/.claude/settings.json"
touch "$FULL/CLAUDE.md" "$FULL/brain/CONTEXT.md" "$FULL/brain/STATE.md" \
      "$FULL/.claude/rules/supabase.md" "$FULL/docs/plans/_template.md" \
      "$FULL/.github/workflows/ci.yml"
printf '{"scripts":{"verify":"x","typecheck":"x","lint":"x","test":"x","test:db":"x","test:e2e":"x"}}' > "$FULL/package.json"
OUTF="$(bash "$A" "$FULL")"
assert_eq "0" "$(printf '%s' "$OUTF" | grep -c '^missing:' || true)" "a fully adopted project reports nothing missing"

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
