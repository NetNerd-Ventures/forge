#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

# shellcheck source=test/lib.sh
. test/lib.sh

# Run the same inside a Claude Code session as in CI.
unset CLAUDECODE
# ...and the same in CI as locally: runners export CI=true, which the guard treats as
# "CI is applying this migration" and allows everything. Tests that want it set it.
unset CI GITHUB_ACTIONS

# Fixtures live in mktemp dirs. macOS mktemp without a template ignores TMPDIR, so in a
# sandbox it failed, fixture paths came back empty, and fixture git commands committed into
# this repo. Always template under TMPDIR, and abort the whole run if mktemp still fails.
mktemp() { command mktemp "$@" "${TMPDIR:-/tmp}/forge-test.XXXXXX" || kill "$$"; }

for f in test/test_*.sh; do
  [ -f "$f" ] || continue
  printf '%s\n' "$f"
  # shellcheck disable=SC1090
  . "$f"
done

printf '\n%d assertions, %d failed\n' "$FORGE_TESTS_RUN" "$FORGE_TESTS_FAILED"
[ "$FORGE_TESTS_FAILED" -eq 0 ]
