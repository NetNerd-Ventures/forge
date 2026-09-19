#!/usr/bin/env bash
# Pipeline-mode accessors over .forge/config.json. Pure reads; no git, no network.
# Requires lib/config.sh to be sourced first.

forge_pipeline_get() { forge_config_get "$1" ".pipeline.$2"; }

forge_pipeline_mode() {
  local root="$1" mode integration production
  mode="$(forge_pipeline_get "$root" mode)"
  if [ -n "$mode" ]; then printf '%s\n' "$mode"; return 0; fi
  integration="$(forge_config_get "$root" '.branches.integration')"
  production="$(forge_config_get "$root" '.branches.production')"
  [ -n "$production" ] || production=main
  [ -n "$integration" ] || integration="$production"
  if [ "$integration" = "$production" ]; then echo single-tier; else echo two-tier; fi
}

forge_pipeline_validate() {
  local root="$1" bad=0 mode integration production pm teamId n
  mode="$(forge_pipeline_mode "$root")"
  integration="$(forge_config_get "$root" '.branches.integration')"
  production="$(forge_config_get "$root" '.branches.production')"
  [ -n "$production" ] || production=main
  [ -n "$integration" ] || integration="$production"
  case "$mode" in
    two-tier)
      if [ "$integration" = "$production" ]; then echo "error: pipeline.mode two-tier but branches are equal ($production)"; bad=1; fi
      ;;
    single-tier)
      if [ "$integration" != "$production" ]; then echo "error: pipeline.mode single-tier but branches differ ($integration != $production)"; bad=1; fi ;;
    *) echo "error: pipeline.mode must be two-tier or single-tier (got '$mode')"; bad=1 ;;
  esac
  pm="$(forge_pipeline_get "$root" packageManager)"
  case "$pm" in npm|pnpm|bun) ;; *) echo "error: pipeline.packageManager must be npm, pnpm or bun (got '$pm')"; bad=1 ;; esac
  [ -n "$(forge_pipeline_get "$root" forgeCi)" ] || { echo "error: pipeline.forgeCi is empty"; bad=1; }
  teamId="$(forge_pipeline_get "$root" 'vercel.teamId')"
  if [ -n "$teamId" ]; then
    n="$(jq -r '[.pipeline.vercel.projects[]? | select((.name // "") == "" or (.id // "") == "" or (.paths // "") == "")] | length' "$root/.forge/config.json" 2>/dev/null || echo 0)"
    [ "${n:-0}" -eq 0 ] || { echo "error: every pipeline.vercel.projects entry needs name, id and paths"; bad=1; }
  fi
  # The renderer substitutes these with sed; | is its delimiter, & and \ are replacement metacharacters.
  n="$(jq -r '[.pipeline.vercel.projects[]? | (.name, .id, .paths) | select(test("[|&\\\\]"))] | length' "$root/.forge/config.json" 2>/dev/null || echo 0)"
  [ "${n:-0}" -eq 0 ] || { echo "error: pipeline.vercel.projects fields must not contain | & or \\"; bad=1; }
  return "$bad"
}

# Non-fatal advice; render-callers prints it, pipeline-github.sh turns the first one into an error.
forge_pipeline_warnings() {
  local root="$1"
  if [ "$(forge_pipeline_mode "$root")" = "two-tier" ] && [ -z "$(forge_config_get "$root" '.supabase.staging')" ]; then
    echo "warning: two-tier without supabase.staging — provision it before pipeline-github.sh"
  fi
  return 0
}

forge_pipeline_contexts() {
  local root="$1"
  printf '%s\n' "gates / typecheck" "gates / unit tests" "gates / migration drift" "gates / gitleaks" "gates / actionlint"
  [ "$(forge_pipeline_mode "$root")" = "two-tier" ] && printf '%s\n' "review / cross-model review"
  jq -r '.pipeline.extraGates[]? // empty' "$root/.forge/config.json" 2>/dev/null
  return 0
}

forge_pipeline_deploy_branches() {
  local root="$1" integration production
  integration="$(forge_config_get "$root" '.branches.integration')"
  production="$(forge_config_get "$root" '.branches.production')"
  [ -n "$production" ] || production=main
  if [ -z "$integration" ] || [ "$integration" = "$production" ]; then printf '[%s]\n' "$production"
  else printf '[%s, %s]\n' "$integration" "$production"; fi
}

forge_pipeline_vercel_projects_json() {
  jq -c '.pipeline.vercel.projects // []' "$1/.forge/config.json" 2>/dev/null || echo '[]'
}
