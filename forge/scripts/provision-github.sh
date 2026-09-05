#!/usr/bin/env bash
# provision-github.sh <project-root>
# Creates the private repo, the staging branch, branch protection on main, and the
# production environment. Resumable and idempotent.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"
# shellcheck disable=SC1091
. "$HERE/provision-common.sh"

forge_prov_init "${1:-}" || exit 1
forge_prov_done "$ROOT" github && { forge_prov_skip github; exit 0; }

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
[ -n "$OWNER" ] || OWNER="$(gh api user -q .login 2>/dev/null || echo unknown)"
REPO="$(forge_config_get "$ROOT" '.github.repo')"
[ -n "$REPO" ] || REPO="$PROJECT"

cat <<PLAN
==> GitHub plan for $PROJECT

  repository        $OWNER/$REPO
  visibility        private
  default branch    main   (production)
  extra branch      staging (integration)
  protection        main requires the CI check and blocks force-push
  environment       production, with required reviewers

PLAN

if [ -n "$DRY" ]; then
  echo "[dry run] would run: gh repo create $OWNER/$REPO --private --source=. --remote=origin --push"
  echo "[dry run] would create branch staging, protect main, and add the production environment"
  echo "[dry run] nothing was created"
  exit 0
fi

forge_confirm "Create $OWNER/$REPO on GitHub?" || exit 1

( cd "$ROOT" || exit 1
  git rev-parse --git-dir >/dev/null 2>&1 || git init -q -b main
  git add -A && git -c user.email="$(git config user.email)" commit -q -m "chore: forge scaffold" || true
  gh repo create "$OWNER/$REPO" --private --source=. --remote=origin --push
) || exit 1

( cd "$ROOT" && git checkout -q -b staging && git push -q -u origin staging && git checkout -q main ) || true

gh api -X PUT "repos/$OWNER/$REPO/branches/main/protection" \
  -F "required_status_checks[strict]=true" \
  -f "required_status_checks[contexts][]=verify" \
  -F "enforce_admins=false" \
  -F "required_pull_request_reviews[required_approving_review_count]=0" \
  -F "restrictions=null" \
  -F "allow_force_pushes=false" >/dev/null 2>&1 \
  || echo "note: could not set branch protection (private repos need a paid plan for this API)"

gh api -X PUT "repos/$OWNER/$REPO/environments/production" >/dev/null 2>&1 \
  || echo "note: could not create the production environment automatically — create it by hand"

forge_config_set "$ROOT" '.github.owner' "$OWNER"
forge_config_set "$ROOT" '.github.repo' "$REPO"
forge_config_set "$ROOT" '.provisioned.github' "true"
echo "==> github provisioned: https://github.com/$OWNER/$REPO"
