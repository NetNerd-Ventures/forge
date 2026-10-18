#!/usr/bin/env bash
# Renders the forge-ci caller workflows for a project from .forge/config.json.
# Never overwrites a differing file unless --force: it writes <file>.forge-proposed.
# A caller the current configuration no longer wants (promote.yml after a switch to
# single-tier, migrate.yml after hasMigrations=false, ...) is reported `stale:`, and
# removed under --force — but only when the file is a forge-ci caller (it contains
# the NetNerd-Ventures/forge-ci/ marker). A consumer's own workflow that happens to
# share the name is never deleted.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/config.sh"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/pipeline.sh"

ROOT="${1:-}"; FORCE="${2:-}"
if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2; exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"
if ! forge_pipeline_validate "$ROOT"; then echo "fix .forge/config.json first" >&2; exit 1; fi

MODE="$(forge_pipeline_mode "$ROOT")"
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"
FORGE_CI="$(forge_pipeline_get "$ROOT" forgeCi)"
PKG="$(forge_pipeline_get "$ROOT" packageManager)"
MIGRATIONS_DIR="$(forge_pipeline_get "$ROOT" migrationsDir)"; [ -n "$MIGRATIONS_DIR" ] || MIGRATIONS_DIR=supabase/migrations
# Ledger table: default forge-ci's _migration_log; schema-qualify it (e.g. app._migration_log)
# when several repos share one database, so their ledgers never collide.
LEDGER_TABLE="$(forge_pipeline_get "$ROOT" ledgerTable)"; [ -n "$LEDGER_TABLE" ] || LEDGER_TABLE=_migration_log
HAS_MIGRATIONS="$(forge_pipeline_get "$ROOT" hasMigrations)"; [ "$HAS_MIGRATIONS" = "false" ] || HAS_MIGRATIONS=true
forge_pipeline_warnings "$ROOT"
# reviewRequired defaults from the mode: two-tier gates on the cross-model review,
# single-tier treats it as advisory. An explicit true/false in config wins.
REVIEW_REQUIRED="$(forge_pipeline_get "$ROOT" reviewRequired)"
case "$REVIEW_REQUIRED" in
  true|false) ;;
  *) if [ "$MODE" = "two-tier" ]; then REVIEW_REQUIRED=true; else REVIEW_REQUIRED=false; fi ;;
esac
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
      -e "s|{{PKG}}|$PKG|g" -e "s|{{HAS_MIGRATIONS}}|$HAS_MIGRATIONS|g" -e "s|{{MIGRATIONS_DIR}}|$MIGRATIONS_DIR|g" -e "s|{{LEDGER_TABLE}}|$LEDGER_TABLE|g" -e "s|{{REVIEW_REQUIRED}}|$REVIEW_REQUIRED|g" \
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
FORGE_CI_MARKER="NetNerd-Ventures/forge-ci/"
for name in promote deploy-status migrate; do
  case " $wanted " in *" $name "*) continue ;; esac
  rel=".github/workflows/$name.yml"; dest="$ROOT/$rel"
  if [ -f "$dest" ] && grep -qF "$FORGE_CI_MARKER" "$dest"; then
    if [ "$FORCE" = "--force" ]; then rm -f "$dest"; echo "removed: $rel (not needed in this configuration)"
    else echo "stale: $rel (not needed in this configuration; --force removes it)"; fi
  elif [ -f "$dest" ]; then
    echo "stale: $rel (not needed in this configuration, but it is not a forge-ci caller — left alone)"
  else
    echo "skipped: $rel (not needed in this configuration)"
  fi
done
