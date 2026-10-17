#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

# shellcheck source=test/lib.sh
. test/lib.sh

# Run the same inside a Claude Code session as in CI: forge's pre-commit hook acts
# on CLAUDECODE=1, and fixtures commit on main. Tests that need it set it themselves.
unset CLAUDECODE

for f in test/test_*.sh; do
  [ -f "$f" ] || continue
  printf '%s\n' "$f"
  # shellcheck disable=SC1090
  . "$f"
done

printf '\n%d assertions, %d failed\n' "$FORGE_TESTS_RUN" "$FORGE_TESTS_FAILED"
[ "$FORGE_TESTS_FAILED" -eq 0 ]
