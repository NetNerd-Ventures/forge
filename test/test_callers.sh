# shellcheck shell=bash
. forge/lib/config.sh
. forge/lib/pipeline.sh
RC=forge/scripts/render-callers.sh

_cfg() { # _cfg <dir> <integration> <production> <prod-supabase> <teamId>
  mkdir -p "$1/.forge"
  jq -n --arg i "$2" --arg p "$3" --arg s "$4" --arg t "$5" '{
    project:"t", branches:{integration:$i, production:$p}, supabase:{staging:"stg", prod:$s},
    pipeline:{mode:"", forgeCi:"v1", reviewRequired:($i != $p), packageManager:"pnpm",
      migrationsDir:"supabase/migrations",
      vercel:{teamId:$t, projects:(if $t == "" then [] else [{name:"web", id:"prj_1", paths:"src/,package.json"}] end)},
      extraGates:[]}}' > "$1/.forge/config.json"
}

T="$(mktemp -d)"; _cfg "$T" staging main prd team_1
out="$(bash "$RC" "$T")"
for f in gates open-pr cross-model-review migrate deploy-status promote; do
  assert_eq "1" "$([ -f "$T/.github/workflows/$f.yml" ] && echo 1 || echo 0)" "two-tier writes $f.yml"
done
assert_contains "$(cat "$T/.github/workflows/gates.yml")" "package-manager: pnpm" "pkg manager substituted"
assert_contains "$(cat "$T/.github/workflows/gates.yml")" "typecheck-command: pnpm run typecheck" "commands use the package manager"
assert_contains "$(cat "$T/.github/workflows/gates.yml")" "has-migrations: true" "has-migrations rendered"
assert_contains "$(cat "$T/.github/workflows/migrate.yml")" "workflow_dispatch:" "migrate caller declares the bootstrap dispatch"
assert_contains "$(cat "$T/.github/workflows/open-pr.yml")" "auto-merge: true" "two-tier auto-merge on"
assert_contains "$(cat "$T/.github/workflows/cross-model-review.yml")" "required: true" "two-tier review required"
assert_contains "$(cat "$T/.github/workflows/migrate.yml")" "branches: [staging, main]" "deploy branches list"
assert_contains "$(cat "$T/.github/workflows/deploy-status.yml")" 'vercel-projects: '"'"'[{"name":"web","id":"prj_1","paths":"src/,package.json"}]'"'" "vercel projects JSON inlined"
assert_eq "0" "$(grep -rEc '\{\{[A-Z_]+\}\}' "$T/.github/workflows" | awk -F: '{s+=$2} END{print s+0}')" "no placeholders remain"
if command -v actionlint >/dev/null 2>&1; then
  assert_eq "0" "$(actionlint "$T"/.github/workflows/*.yml >/dev/null 2>&1; echo $?)" "two-tier callers pass actionlint"
else
  # ponytail: install actionlint in gates or add a forge-ci input to make this assertion mandatory.
  printf '  skip (actionlint not installed)\n'
fi

S="$(mktemp -d)"; _cfg "$S" main main prd ""
bash "$RC" "$S" >/dev/null
assert_eq "0" "$([ -f "$S/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "single-tier has no promote caller"
assert_eq "0" "$([ -f "$S/.github/workflows/deploy-status.yml" ] && echo 1 || echo 0)" "no vercel team -> no deploy-status caller"
assert_contains "$(cat "$S/.github/workflows/open-pr.yml")" "auto-merge: false" "single-tier auto-merge off"
assert_contains "$(cat "$S/.github/workflows/cross-model-review.yml")" "required: false" "single-tier review advisory"
assert_contains "$(cat "$S/.github/workflows/migrate.yml")" "branches: [main]" "single-tier deploy branches"
if command -v actionlint >/dev/null 2>&1; then
  assert_eq "0" "$(actionlint "$S"/.github/workflows/*.yml >/dev/null 2>&1; echo $?)" "single-tier callers pass actionlint"
else
  printf '  skip (actionlint not installed)\n'
fi

# never overwrite: a differing existing file lands as .forge-proposed
echo "name: mine" > "$S/.github/workflows/gates.yml"
out="$(bash "$RC" "$S")"
assert_contains "$out" "proposed: .github/workflows/gates.yml" "conflict is reported as proposed"
assert_eq "name: mine" "$(cat "$S/.github/workflows/gates.yml")" "existing file untouched"
assert_eq "1" "$([ -f "$S/.github/workflows/gates.yml.forge-proposed" ] && echo 1 || echo 0)" "proposal written"
assert_contains "$out" "unchanged: .github/workflows/open-pr.yml" "identical file reported unchanged"
bash "$RC" "$S" --force >/dev/null
assert_contains "$(cat "$S/.github/workflows/gates.yml")" "forge-ci" "--force overwrites"

N="$(mktemp -d)"; _cfg "$N" main main "" ""
bash "$RC" "$N" >/dev/null
assert_eq "0" "$([ -f "$N/.github/workflows/migrate.yml" ] && echo 1 || echo 0)" "no supabase.prod -> no migrate caller"
H="$(mktemp -d)"; _cfg "$H" main main prd ""; jq '.pipeline.hasMigrations=false' "$H/.forge/config.json" > "$H/x" && mv "$H/x" "$H/.forge/config.json"
bash "$RC" "$H" >/dev/null
assert_eq "0" "$([ -f "$H/.github/workflows/migrate.yml" ] && echo 1 || echo 0)" "hasMigrations=false -> no migrate caller"
assert_contains "$(cat "$H/.github/workflows/gates.yml")" "has-migrations: false" "hasMigrations=false rendered into gates"

B="$(mktemp -d)"; _cfg "$B" staging main prd ""; jq '.pipeline.mode="single-tier"' "$B/.forge/config.json" > "$B/x" && mv "$B/x" "$B/.forge/config.json"
assert_eq "1" "$(bash "$RC" "$B" >/dev/null 2>&1; echo $?)" "invalid config exits 1"

A="$(mktemp -d)"; _cfg "$A" staging main prd team_1
jq '.pipeline.vercel.projects[0].paths="src/&evil"' "$A/.forge/config.json" > "$A/x" && mv "$A/x" "$A/.forge/config.json"
assert_eq "1" "$(bash "$RC" "$A" >/dev/null 2>&1; echo $?)" "vercel paths containing & is rejected by validate"

# reviewRequired absent -> derived from the mode (two-tier gates, single-tier advisory)
RA="$(mktemp -d)"; _cfg "$RA" staging main prd ""; jq 'del(.pipeline.reviewRequired)' "$RA/.forge/config.json" > "$RA/x" && mv "$RA/x" "$RA/.forge/config.json"
bash "$RC" "$RA" >/dev/null
assert_contains "$(cat "$RA/.github/workflows/cross-model-review.yml")" "required: true" "two-tier with reviewRequired absent -> required: true"
RB="$(mktemp -d)"; _cfg "$RB" main main prd ""; jq 'del(.pipeline.reviewRequired)' "$RB/.forge/config.json" > "$RB/x" && mv "$RB/x" "$RB/.forge/config.json"
bash "$RC" "$RB" >/dev/null
assert_contains "$(cat "$RB/.github/workflows/cross-model-review.yml")" "required: false" "single-tier with reviewRequired absent -> required: false"
RCX="$(mktemp -d)"; _cfg "$RCX" staging main prd ""; jq '.pipeline.reviewRequired=false' "$RCX/.forge/config.json" > "$RCX/x" && mv "$RCX/x" "$RCX/.forge/config.json"
bash "$RC" "$RCX" >/dev/null
assert_contains "$(cat "$RCX/.github/workflows/cross-model-review.yml")" "required: false" "an explicit reviewRequired=false overrides the two-tier default"
rm -rf "$RA" "$RB" "$RCX"

# a caller the new configuration no longer wants: stale without --force, removed with
# --force — but only when it is a forge-ci caller (a hand-written workflow of the same
# name is never deleted).
F="$(mktemp -d)"; _cfg "$F" staging main prd ""
bash "$RC" "$F" >/dev/null
assert_eq "1" "$([ -f "$F/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "two-tier render wrote promote.yml"
jq '.branches.integration="main" | .pipeline.mode="single-tier"' "$F/.forge/config.json" > "$F/x" && mv "$F/x" "$F/.forge/config.json"
out="$(bash "$RC" "$F")"
assert_contains "$out" "stale: .github/workflows/promote.yml" "flipping to single-tier reports the forge-ci promote caller stale without --force"
assert_eq "1" "$([ -f "$F/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "without --force the stale caller is kept"
out="$(bash "$RC" "$F" --force)"
assert_contains "$out" "removed: .github/workflows/promote.yml" "--force removes the stale forge-ci promote caller and says so"
assert_eq "0" "$([ -f "$F/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "--force deleted promote.yml"
printf 'name: my own promote\non: push\njobs: {}\n' > "$F/.github/workflows/promote.yml"
out="$(bash "$RC" "$F" --force)"
assert_contains "$out" "stale: .github/workflows/promote.yml" "a hand-written promote.yml without the forge-ci marker is reported stale"
assert_eq "0" "$(grep -c 'removed: .github/workflows/promote.yml' <<< "$out")" "a hand-written promote.yml is never reported removed"
assert_eq "name: my own promote" "$(head -1 "$F/.github/workflows/promote.yml")" "a hand-written promote.yml survives --force"
rm -rf "$F"

# ledgerTable: schema-qualified ledger for repos that share a database.
L="$(mktemp -d)"; _cfg "$L" main main prd ""
bash "$RC" "$L" >/dev/null
assert_contains "$(cat "$L/.github/workflows/migrate.yml")" "ledger-table: _migration_log" "default ledger table"
jq '.pipeline.ledgerTable="aiplatform._migration_log"' "$L/.forge/config.json" > "$L/x" && mv "$L/x" "$L/.forge/config.json"
bash "$RC" "$L" --force >/dev/null
assert_contains "$(cat "$L/.github/workflows/migrate.yml")" "ledger-table: aiplatform._migration_log" "custom ledger table rendered"
