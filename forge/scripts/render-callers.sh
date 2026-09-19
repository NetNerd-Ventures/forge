#!/usr/bin/env bash
# Renders the forge-ci caller workflows for a project from .forge/config.json.
# Never overwrites a differing file unless --force: it writes <file>.forge-proposed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/config.sh"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/pipeline.sh"

ROOT="${1:-}"; FORCE="${2:-}"
[ -n "$ROOT" ] && [ -f "$ROOT/.forge/config.json" ] || { echo "not a forge project: ${ROOT:-<none>}" >&2; exit 1; }
ROOT="$(cd "$ROOT" && pwd)"
if ! forge_pipeline_validate "$ROOT"; then echo "fix .forge/config.json first" >&2; exit 1; fi

MODE="$(forge_pipeline_mode "$ROOT")"
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"
FORGE_CI="$(forge_pipeline_get "$ROOT" forgeCi)"
PKG="$(forge_pipeline_get "$ROOT" packageManager)"
MIGRATIONS_DIR="$(forge_pipeline_get "$ROOT" migrationsDir)"; [ -n "$MIGRATIONS_DIR" ] || MIGRATIONS_DIR=supabase/migrations
HAS_MIGRATIONS="$(forge_pipeline_get "$ROOT" hasMigrations)"; [ "$HAS_MIGRATIONS" = "false" ] || HAS_MIGRATIONS=true
forge_pipeline_warnings "$ROOT"
REVIEW_REQUIRED="$(forge_pipeline_get "$ROOT" reviewRequired)"; [ "$REVIEW_REQUIRED" = "true" ] || REVIEW_REQUIRED=false
AUTO_MERGE=true; [ "$MODE" = "two-tier" ] || AUTO_MERGE=false
DEPLOY_BRANCHES="$(forge_pipeline_deploy_branches "$ROOT")"
VERCEL_TEAM="$(forge_pipeline_get "$ROOT" 'vercel.teamId')"
VERCEL_PROJECTS="$(forge_pipeline_vercel_projects_json "$ROOT")"
SUPABASE_PROD="$(forge_config_get "$ROOT" '.supabase.prod')"

wanted="gates open-pr cross-model-review"
[ -n "$SUPABASE_PROD" ] && [ "$HAS_MIGRATIONS" = "true" ] && wanted="$wanted migrate"
[ -n "$VERCEL_TEAM" ] && wanted="$wanted deploy-status"
[ "$MODE" = "two-tier" ] && wanted="$wanted promote"

mkdir -p "$ROOT/.github/workflows"
render() {
  sed -e "s|{{FORGE_CI}}|$FORGE_CI|g" -e "s|{{INTEGRATION}}|$INTEGRATION|g" -e "s|{{PRODUCTION}}|$PRODUCTION|g" \
      -e "s|{{PKG}}|$PKG|g" -e "s|{{HAS_MIGRATIONS}}|$HAS_MIGRATIONS|g" -e "s|{{MIGRATIONS_DIR}}|$MIGRATIONS_DIR|g" -e "s|{{REVIEW_REQUIRED}}|$REVIEW_REQUIRED|g" \
      -e "s|{{AUTO_MERGE}}|$AUTO_MERGE|g" -e "s|{{DEPLOY_BRANCHES}}|$DEPLOY_BRANCHES|g" -e "s|{{VERCEL_TEAM}}|$VERCEL_TEAM|g" \
      -e "s|{{VERCEL_PROJECTS}}|$VERCEL_PROJECTS|g" "$FORGE_ROOT/templates/callers/$1.yml"
}
for name in $wanted; do
  rel=".github/workflows/$name.yml"; dest="$ROOT/$rel"; tmp="$(mktemp)"
  render "$name" > "$tmp"
  if [ ! -f "$dest" ] || [ "$FORCE" = "--force" ]; then mv "$tmp" "$dest"; echo "written: $rel"
  elif cmp -s "$tmp" "$dest"; then rm -f "$tmp"; echo "unchanged: $rel"
  else mv "$tmp" "$dest.forge-proposed"; echo "proposed: $rel"; fi
done
for name in promote deploy-status migrate; do
  case " $wanted " in *" $name "*) ;; *) echo "skipped: .github/workflows/$name.yml (not needed in this configuration)" ;; esac
done
