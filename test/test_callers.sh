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
assert_eq "0" "$(actionlint "$T"/.github/workflows/*.yml >/dev/null 2>&1; echo $?)" "two-tier callers pass actionlint"

S="$(mktemp -d)"; _cfg "$S" main main prd ""
bash "$RC" "$S" >/dev/null
assert_eq "0" "$([ -f "$S/.github/workflows/promote.yml" ] && echo 1 || echo 0)" "single-tier has no promote caller"
assert_eq "0" "$([ -f "$S/.github/workflows/deploy-status.yml" ] && echo 1 || echo 0)" "no vercel team -> no deploy-status caller"
assert_contains "$(cat "$S/.github/workflows/open-pr.yml")" "auto-merge: false" "single-tier auto-merge off"
assert_contains "$(cat "$S/.github/workflows/cross-model-review.yml")" "required: false" "single-tier review advisory"
assert_contains "$(cat "$S/.github/workflows/migrate.yml")" "branches: [main]" "single-tier deploy branches"
assert_eq "0" "$(actionlint "$S"/.github/workflows/*.yml >/dev/null 2>&1; echo $?)" "single-tier callers pass actionlint"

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
