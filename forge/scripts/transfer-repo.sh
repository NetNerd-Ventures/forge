#!/usr/bin/env bash
# transfer-repo.sh <project-root> <new-owner> [--yes]
#
# Transfers a GitHub repo to a new owner (typically NetNerd-Ventures, so the
# org-scoped secrets and merge queue pipeline-github.sh sets up become usable).
# Requires the literal word "yes" on stdin unless --yes is passed. Updates
# .forge/config.json and the git remote afterwards.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/config.sh"

_gh() { gh "$@"; }

ROOT="${1:-}"; NEW_OWNER="${2:-}"; FLAG="${3:-}"
if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2; exit 1
fi
[ -n "$NEW_OWNER" ] || { echo "usage: transfer-repo.sh <root> <new-owner> [--yes]" >&2; exit 1; }
case "$FLAG" in
  "" | --yes) ;;
  *) echo "usage: transfer-repo.sh <root> <new-owner> [--yes]" >&2; exit 1 ;;
esac
ROOT="$(cd "$ROOT" && pwd)"

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
REPO="$(forge_config_get "$ROOT" '.github.repo')"
if [ -z "$OWNER" ] || [ -z "$REPO" ]; then
  echo "missing github.owner/github.repo in .forge/config.json" >&2; exit 1
fi
SLUG="$OWNER/$REPO"

if [ "$OWNER" = "$NEW_OWNER" ]; then
  echo "already owned by $NEW_OWNER — nothing to transfer"
  exit 0
fi

cat <<PLAN
==> transferring $SLUG to $NEW_OWNER

  GitHub redirects the old URL, but:
    - repo secrets and variables do NOT move — re-set them under the new owner
    - GitHub App installations (FORGE_CI_APP) do NOT move — reinstall it there
    - Actions run history stays with the repo, but org-scoped resources
      (secrets, rulesets, the merge queue) must be redone by hand

PLAN

if [ "$FLAG" != "--yes" ]; then
  printf 'Type "yes" to transfer %s to %s: ' "$SLUG" "$NEW_OWNER"
  reply=""
  read -r reply || true
  if [ "$reply" != "yes" ]; then
    echo "declined — nothing was transferred"
    exit 1
  fi
fi

_gh api -X POST "repos/$SLUG/transfer" -f "new_owner=$NEW_OWNER" || exit 1

forge_config_set "$ROOT" '.github.owner' "$NEW_OWNER"

NEW_URL="https://github.com/$NEW_OWNER/$REPO"
( cd "$ROOT" && git remote set-url origin "$NEW_URL.git" ) >/dev/null 2>&1 || true

echo "==> transferred: $NEW_URL"
