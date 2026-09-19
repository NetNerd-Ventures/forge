#!/usr/bin/env bash
# provision-vercel.sh <project-root>
# Links the Vercel project, sets the public Supabase env vars for production and
# the staging-scoped preview, and records pipeline.vercel.teamId/projects so
# render-callers.sh can emit deploy-status.yml. Resumable and idempotent.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"
# shellcheck disable=SC1091
. "$HERE/provision-common.sh"

forge_prov_init "${1:-}" || exit 1
forge_prov_done "$ROOT" vercel && { forge_prov_skip vercel; exit 0; }

cat <<PLAN
==> Vercel plan for $PROJECT

  project             $PROJECT
  production branch   main
  preview branch      staging (branch-scoped environment variables)
  variables set       NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_ANON_KEY
                      in both the production and preview scopes

  Values are read from the terminal and passed to the Vercel CLI on stdin.
  They are never echoed, logged, or written to a file.

PLAN

if [ -n "$DRY" ]; then
  echo "[dry run] would run: vercel link --project $PROJECT"
  echo "[dry run] would run: vercel env add NEXT_PUBLIC_SUPABASE_URL production|preview"
  echo "[dry run] would run: vercel env add NEXT_PUBLIC_SUPABASE_ANON_KEY production|preview"
  echo "[dry run] would write pipeline.vercel.teamId and pipeline.vercel.projects[0].id, .name, .paths"
  echo "[dry run] nothing was created"
  exit 0
fi

forge_confirm "Link the Vercel project $PROJECT?" || exit 1

( cd "$ROOT" && vercel link --project "$PROJECT" --yes ) || exit 1

for scope in production preview; do
  for var in NEXT_PUBLIC_SUPABASE_URL NEXT_PUBLIC_SUPABASE_ANON_KEY; do
    printf 'Paste %s for %s (input hidden): ' "$var" "$scope" > /dev/tty
    read -rs value < /dev/tty; printf '\n' > /dev/tty
    printf '%s' "$value" | (cd "$ROOT" && vercel env add "$var" "$scope") >/dev/null 2>&1 \
      || echo "note: could not set $var for $scope — set it in the Vercel dashboard"
    unset value
  done
done

ORG="$(cd "$ROOT" && vercel project ls --json 2>/dev/null | jq -r '.[0].accountId // ""' 2>/dev/null || echo "")"
forge_config_set "$ROOT" '.vercel.project' "$PROJECT"
[ -n "$ORG" ] && forge_config_set "$ROOT" '.vercel.org' "$ORG"

# .vercel/project.json is written by `vercel link` above; it carries the ids the
# forge-ci deploy-status caller needs (never the tokens — those stay in Vercel env vars).
LINK_FILE="$ROOT/.vercel/project.json"
if [ -f "$LINK_FILE" ]; then
  TEAM_ID="$(jq -r '.orgId // ""' "$LINK_FILE")"
  PROJECT_ID="$(jq -r '.projectId // ""' "$LINK_FILE")"
  if [ -n "$TEAM_ID" ] && [ -n "$PROJECT_ID" ]; then
    forge_config_set "$ROOT" '.pipeline.vercel.teamId' "$TEAM_ID"
    PROJECTS_JSON="$(jq -n --arg name "$PROJECT" --arg id "$PROJECT_ID" --arg paths "src/,package.json" \
      '[{name: $name, id: $id, paths: $paths}]')"
    forge_config_set_json "$ROOT" '.pipeline.vercel.projects' "$PROJECTS_JSON"
  else
    echo "note: .vercel/project.json is missing orgId/projectId — set pipeline.vercel.teamId and .projects by hand"
  fi
else
  echo "note: no .vercel/project.json after linking — set pipeline.vercel.teamId and .projects by hand"
fi

forge_config_set "$ROOT" '.provisioned.vercel' "true"

bash "$HERE/render-callers.sh" "$ROOT" --force

echo "==> vercel provisioned: $PROJECT"
