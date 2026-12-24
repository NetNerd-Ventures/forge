#!/usr/bin/env bash
# PostToolUse (every tool) and SubagentStop, both async. While a /factory run is being
# reported to Foundry, hands the hook input to foundry.mjs, which records the agent's
# token usage and sends a heartbeat when one is due.
#
# NOT GATED ON .forge/config.json: the gate is a live reported run on this machine (a
# state file written by `foundry.mjs start`). Without one it does nothing. Always exits 0.
set -uo pipefail

live=0
for f in "${FORGE_FACTORY_RUNS_DIR:-${HOME:-}/worktrees/.factory-runs}"/*.json; do
  [ -f "$f" ] && live=1
  break
done
[ "$live" = "1" ] || exit 0
command -v node >/dev/null 2>&1 || exit 0

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
node "$HERE/../../scripts/foundry.mjs" hook >/dev/null 2>&1
exit 0
