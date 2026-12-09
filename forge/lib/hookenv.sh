#!/usr/bin/env bash
# Shared plumbing for the forge hooks.
#
# Sources config.sh, project.sh and stage.sh itself, so a hook script that sources
# only this file gets the whole toolkit. guard.sh and session-start.sh rely on that.
#
# Verified hook stdin contract (official docs, 2026-09-05):
#   common       session_id, prompt_id, transcript_path, cwd, permission_mode,
#                hook_event_name, effort.level, agent_id, agent_type
#   PreToolUse   tool_name, tool_input, tool_use_id
#   PostToolUse  tool_name, tool_input, tool_use_id
#   UserPromptSubmit  prompt, source
#   SessionStart      how, model          <- 'how', NOT 'source'
#   Stop              last_assistant_message

FORGE_HOOKENV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091  # sibling libs, resolved at runtime
. "$FORGE_HOOKENV_DIR/config.sh"
# shellcheck disable=SC1091
. "$FORGE_HOOKENV_DIR/project.sh"
# shellcheck disable=SC1091
. "$FORGE_HOOKENV_DIR/stage.sh"
# shellcheck disable=SC1091
. "$FORGE_HOOKENV_DIR/recall.sh"

FORGE_HOOK_JSON=""

# Reads stdin once. Every other function works off the captured payload.
forge_hook_read() {
  FORGE_HOOK_JSON="$(cat)"
  return 0
}

# forge_hook_field <jq-path> — value, or empty. Never the literal "null", never an
# error: a hook must not die because a field it expected is absent.
forge_hook_field() {
  local path="$1"
  printf '%s' "$FORGE_HOOK_JSON" | jq -r "${path} // \"\"" 2>/dev/null || printf ''
  return 0
}

# forge_hook_root — the forge project root containing the hook's cwd, or fail.
forge_hook_root() {
  local cwd
  cwd="$(forge_hook_field '.cwd')"
  [ -n "$cwd" ] || cwd="$PWD"
  forge_root "$cwd" 2>/dev/null
}

# forge_hook_active — true only inside a forge project.
# Plugin hooks fire in EVERY repo; without this guard, opening an unrelated project
# would run guard rails and formatters against a repo forge never set up.
forge_hook_active() {
  forge_hook_root >/dev/null 2>&1
}
