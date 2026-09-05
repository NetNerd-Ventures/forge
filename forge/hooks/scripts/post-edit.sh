#!/usr/bin/env bash
# Two jobs, one script:
#
#   (no flag)     PostToolUse on Write|Edit — formats the changed file only.
#   --typecheck   Stop — runs tsc once for the whole turn.
#
# Typecheck deliberately does NOT run per edit: a full tsc after every Write adds
# seconds to every edit and thrashes during multi-file changes, while catching the
# same errors in the same turn either way.
#
# PostToolUse cannot block, and a formatter failure must never derail a turn, so this
# always exits 0.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../../lib/hookenv.sh" 2>/dev/null || exit 0

MODE="${1:-format}"

forge_hook_read
forge_hook_active || exit 0
root="$(forge_hook_root)" || exit 0

if [ "$MODE" = "--typecheck" ]; then
  [ -f "$root/tsconfig.json" ] || exit 0
  [ -f "$root/package.json" ] || exit 0
  grep -q '"typecheck"' "$root/package.json" 2>/dev/null || exit 0

  out="$(cd "$root" && pnpm typecheck 2>&1)" && exit 0

  first="$(printf '%s' "$out" | grep -m1 -E 'error TS[0-9]+' || true)"
  [ -n "$first" ] || exit 0
  jq -n --arg m "Typecheck failing: ${first}" '{systemMessage: $m}' 2>/dev/null || true
  exit 0
fi

file="$(forge_hook_field '.tool_input.file_path')"
[ -n "$file" ] || exit 0

case "$file" in
  /*) abs="$file" ;;
  *) abs="$root/$file" ;;
esac
[ -f "$abs" ] || exit 0

case "${file##*.}" in
  ts | tsx | js | jsx | mjs | cjs | css | json) ;;
  *) exit 0 ;;
esac

(cd "$root" && pnpm exec prettier --write "$abs" >/dev/null 2>&1) || true
exit 0
