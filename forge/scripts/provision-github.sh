#!/usr/bin/env bash
# provision-github.sh <project-root>
# Creates the private repo and, in two-tier mode, the staging branch. Branch
# protection and the environments are no longer set here — pipeline-github.sh
# (rulesets + deployment-scoped environments) runs at the end. Resumable and
# idempotent.
#
# .provisioned.github (repo/branch creation) and .provisioned.pipeline (the
# pipeline-github.sh step) are tracked separately: pipeline-github.sh can fail
# partway (admin:org, a private repo owned by a personal account) after the repo already
# exists, and a re-run must retry the pipeline step rather than skip everything
# because the repo itself is done.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/pipeline.sh"
# shellcheck disable=SC1091
. "$HERE/provision-common.sh"

forge_prov_init "${1:-}" || exit 1

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
[ -n "$OWNER" ] || OWNER="$(gh api user -q .login 2>/dev/null || echo unknown)"
REPO="$(forge_config_get "$ROOT" '.github.repo')"
[ -n "$REPO" ] || REPO="$PROJECT"
MODE="$(forge_pipeline_mode "$ROOT")"

PIPELINE_DONE="$(forge_config_get "$ROOT" '.provisioned.pipeline')"

if forge_prov_done "$ROOT" github; then
  if [ "$PIPELINE_DONE" = "true" ]; then
    forge_prov_skip github
    exit 0
  fi

  echo "github repo already provisioned for $PROJECT — resuming the pipeline step"
  if [ -n "$DRY" ]; then
    echo "[dry run] would run: pipeline-github.sh $ROOT --dry-run"
    echo "[dry run] nothing was created"
    exit 0
  fi

  bash "$HERE/pipeline-github.sh" "$ROOT" || exit 1
  echo "==> github provisioned: https://github.com/$OWNER/$REPO"
  exit 0
fi

cat <<PLAN
==> GitHub plan for $PROJECT

  repository        $OWNER/$REPO
  visibility        private
  default branch    main   (production)
PLAN
if [ "$MODE" = "two-tier" ]; then
  echo "  extra branch      staging (integration)"
fi
cat <<PLAN
  pipeline setup    auto-merge, deployment environments, PIPELINE_ENABLED,
                    secret scoping and rulesets (via pipeline-github.sh)

PLAN

if [ -n "$DRY" ]; then
  echo "[dry run] would run: gh repo create $OWNER/$REPO --private --source=. --remote=origin --push"
  if [ "$MODE" = "two-tier" ]; then
    echo "[dry run] would create branch staging"
  fi
  echo "[dry run] would run: pipeline-github.sh $ROOT --dry-run"
  echo "[dry run] nothing was created"
  exit 0
fi

forge_confirm "Create $OWNER/$REPO on GitHub?" || exit 1

( cd "$ROOT" || exit 1
  git rev-parse --git-dir >/dev/null 2>&1 || git init -q -b main
  git add -A && git -c user.email="$(git config user.email)" commit -q -m "chore: forge scaffold" || true
  gh repo create "$OWNER/$REPO" --private --source=. --remote=origin --push
) || exit 1

if [ "$MODE" = "two-tier" ]; then
  ( cd "$ROOT" && git checkout -q -b staging && git push -q -u origin staging && git checkout -q main ) || true
fi

forge_config_set "$ROOT" '.github.owner' "$OWNER"
forge_config_set "$ROOT" '.github.repo' "$REPO"
forge_config_set "$ROOT" '.provisioned.github' "true"

bash "$HERE/pipeline-github.sh" "$ROOT" || exit 1

echo "==> github provisioned: https://github.com/$OWNER/$REPO"
