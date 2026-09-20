# shellcheck shell=bash
. forge/lib/config.sh
. forge/lib/pipeline.sh

_mk() { # _mk <integration> <production> [mode]
  local d; d="$(mktemp -d)"; mkdir -p "$d/.forge"
  jq -n --arg i "$1" --arg p "$2" --arg m "${3:-}" '{
    project:"t", branches:{integration:$i, production:$p},
    supabase:{staging:"stg", prod:"prd"},
    pipeline:{mode:$m, forgeCi:"v1", reviewRequired:true, packageManager:"npm",
      migrationsDir:"supabase/migrations",
      vercel:{teamId:"team_1", projects:[{name:"web", id:"prj_1", paths:"src/,package.json"}]},
      extraGates:["build gates"]}}' > "$d/.forge/config.json"
  echo "$d"
}

R="$(_mk staging main)"
assert_eq "two-tier" "$(forge_pipeline_mode "$R")" "mode derived from distinct branches"
R2="$(_mk main main)"
assert_eq "single-tier" "$(forge_pipeline_mode "$R2")" "mode derived from equal branches"
R3="$(_mk staging main single-tier)"
assert_contains "$(forge_pipeline_validate "$R3" 2>&1)" "error: pipeline.mode single-tier but branches differ" "mode/branch mismatch is an error"
assert_eq "1" "$(forge_pipeline_validate "$R3" >/dev/null 2>&1; echo $?)" "validate returns 1 on error"
assert_eq "0" "$(forge_pipeline_validate "$R" >/dev/null 2>&1; echo $?)" "validate returns 0 on a good config"
assert_contains "$(forge_pipeline_contexts "$R")" "review / cross-model review" "two-tier requires the review context"
assert_contains "$(forge_pipeline_contexts "$R")" "build gates" "extra gates are contexts"
assert_eq "0" "$(forge_pipeline_contexts "$R2" | grep -c 'cross-model')" "single-tier has no review context"
assert_eq "5" "$(forge_pipeline_contexts "$R2" | grep -c 'gates / ')" "five gates contexts"
assert_eq "[staging, main]" "$(forge_pipeline_deploy_branches "$R")" "two-tier deploy branches"
assert_eq "[main]" "$(forge_pipeline_deploy_branches "$R2")" "single-tier deploy branches"
assert_eq '[{"name":"web","id":"prj_1","paths":"src/,package.json"}]' "$(forge_pipeline_vercel_projects_json "$R")" "vercel projects JSON"
assert_eq "npm" "$(forge_pipeline_get "$R" packageManager)" "pipeline_get reads a key"
jq '.pipeline.packageManager="yarn"' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_contains "$(forge_pipeline_validate "$R" 2>&1)" "error: pipeline.packageManager must be npm, pnpm or bun" "package manager validated"
jq '.pipeline.packageManager="npm" | .supabase.staging=""' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_eq "0" "$(forge_pipeline_validate "$R" >/dev/null 2>&1; echo $?)" "empty supabase.staging is NOT a validate error (scaffold renders before provisioning)"
assert_contains "$(forge_pipeline_warnings "$R" 2>&1)" "warning: two-tier without supabase.staging" "but it is a warning"
jq '.pipeline.vercel.projects[0].paths="a/|b/"' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_contains "$(forge_pipeline_validate "$R" 2>&1)" "error: pipeline.vercel.projects fields must not contain | & or \\" "sed metacharacters rejected"
jq '.pipeline.hasMigrations=false' "$R/.forge/config.json" > "$R/x" && mv "$R/x" "$R/.forge/config.json"
assert_eq "false" "$(forge_pipeline_get "$R" hasMigrations)" "hasMigrations readable"
forge_config_set_json "$R" '.deviations' '[{"secrets":"per-repo"}]'
assert_eq "per-repo" "$(jq -r '.deviations[0].secrets' "$R/.forge/config.json")" "forge_config_set_json writes JSON values"
forge_config_set_json "$R" '.pipeline.reviewRequired' false
assert_eq "false" "$(jq -r '.pipeline.reviewRequired' "$R/.forge/config.json")" "forge_config_set_json accepts a bare false (jq -e would have rejected it)"
assert_eq "1" "$(forge_config_set_json "$R" '.x' '{not json' >/dev/null 2>&1; echo $?)" "forge_config_set_json still rejects invalid JSON"
