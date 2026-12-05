#!/usr/bin/env bash
# merge-settings.sh <repo-root> [--apply]
#
# Brings a repo's .claude/settings.json up to forge's permission baseline WITHOUT
# replacing it. Lists the template's permissions.deny rules the repo lacks; with
# --apply, appends exactly those. Existing rules, their order and every other key in
# the file stay as they are, except the PR-create and blanket merge denies an earlier
# template wrote, which are removed (see OBSOLETE). A repo with no settings file gets
# the template.
#
# Why this exists: /forge-adopt never overwrites, so an existing settings.json used
# to get a .forge-proposed copy that nobody merged, and the repo ran without the
# deny baseline. That matters most for cloud sessions and routines, which load only
# what the repo commits, never ~/.claude.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
TPL="$FORGE_ROOT/templates/repo/.claude/settings.json"

ROOT="${1:-}"
APPLY=0
[ "${2:-}" = "--apply" ] && APPLY=1
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "usage: merge-settings.sh <repo-root> [--apply]" >&2
  exit 1
fi
TARGET="$ROOT/.claude/settings.json"

BASELINE="$(jq -c '.permissions.deny' "$TPL")" || exit 1

if [ ! -f "$TARGET" ]; then
  echo "create: .claude/settings.json from the forge template"
  if [ "$APPLY" = "1" ]; then
    mkdir -p "$ROOT/.claude" || exit 1
    jq -n --argjson deny "$BASELINE" '{permissions: {deny: $deny}}' > "$TARGET" || exit 1
    echo "applied: created .claude/settings.json"
  fi
  exit 0
fi

if ! jq empty "$TARGET" >/dev/null 2>&1; then
  echo "invalid json: $TARGET — fix it by hand, nothing was changed" >&2
  exit 1
fi

MISSING="$(jq -r --argjson base "$BASELINE" \
  '(.permissions.deny // []) as $have | $base[] | select(. as $r | $have | any(. == $r) | not)' \
  "$TARGET")"
# The one exception to "only adds": the PR-create and blanket merge denies an earlier
# forge wrote. A deny beats every allow and hook exception, so they block the factory
# from opening and merging its own PRs (ADR 2026-12-05). --admin and --auto stay denied.
OBSOLETE='["Bash(gh pr merge*)","Bash(gh pr create*)"]'
STALE="$(jq -r --argjson old "$OBSOLETE" \
  '(.permissions.deny // [])[] | select(. as $r | $old | index($r))' "$TARGET")"

if [ -z "$MISSING" ] && [ -z "$STALE" ]; then
  echo "nothing to add: .claude/settings.json already carries the deny baseline"
  exit 0
fi

[ -n "$STALE" ] && printf '%s\n' "$STALE" | while IFS= read -r rule; do
  printf 'remove: permissions.deny %s\n' "$rule"
done
[ -n "$MISSING" ] && printf '%s\n' "$MISSING" | while IFS= read -r rule; do
  printf 'add: permissions.deny %s\n' "$rule"
done

if [ "$APPLY" = "1" ]; then
  TMP="$(mktemp "$ROOT/.claude/settings.json.XXXXXX")" || exit 1
  if jq --argjson base "$BASELINE" --argjson old "$OBSOLETE" \
       '(.permissions.deny // [] | map(select(. as $r | $old | index($r) | not))) as $have
        | .permissions = ((.permissions // {})
            + {deny: ($have + [$base[] | select(. as $r | $have | any(. == $r) | not)])})' \
       "$TARGET" > "$TMP"; then
    mv "$TMP" "$TARGET" && echo "applied: $(printf '%s' "$MISSING" | grep -c .) deny rules added, $(printf '%s' "$STALE" | grep -c .) removed"
  else
    rm -f "$TMP"
    echo "jq failed — nothing was changed" >&2
    exit 1
  fi
fi
exit 0
