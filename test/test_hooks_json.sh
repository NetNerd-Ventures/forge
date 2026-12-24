# shellcheck shell=bash
# Both plugins declare hooks. Only forge-vault captures prompts, so installing both
# never writes a prompt twice, and forge alone never touches a vault.
for plugin in forge forge-vault; do
  H="$plugin/hooks/hooks.json"
  assert_eq "0" "$(jq empty "$H" >/dev/null 2>&1; echo $?)" "$plugin hooks.json is valid json"
  assert_eq "0" "$(jq -r '[.. | .command? // empty | select(startswith("${CLAUDE_PLUGIN_ROOT}") | not)] | length' "$H")" \
    "$plugin: every command is rooted at CLAUDE_PLUGIN_ROOT"

  # Every referenced script must exist and be executable. A while-read loop, because
  # the Stop command carries an argument and `for` would split on it.
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    p="${c/\$\{CLAUDE_PLUGIN_ROOT\}/$plugin}"
    p="${p%% *}"
    assert_eq "1" "$([ -x "$p" ] && echo 1 || echo 0)" "$plugin: $(basename "$p") exists and is executable"
  done < <(jq -r '[.. | .command? // empty] | .[]' "$H")

  # Every hook needs a timeout, or a hung script stalls the session
  assert_eq "0" "$(jq -r '[.. | objects | select(has("type") and .type == "command") | select(has("timeout") | not)] | length' "$H")" \
    "$plugin: every hook declares a timeout"

  # The plugin manifest must not also declare hooks, or they would double-fire
  assert_eq "0" "$(jq -r 'if has("hooks") then 1 else 0 end' "$plugin/.claude-plugin/plugin.json")" \
    "$plugin: plugin.json does not duplicate the hook declarations"
done

H=forge/hooks/hooks.json
for e in PreToolUse PostToolUse SubagentStop SessionStart Stop; do
  assert_eq "1" "$(jq -r --arg e "$e" 'if (.hooks | has($e)) then 1 else 0 end' "$H")" "forge declares $e"
done
assert_eq "false" "$(jq -r '.hooks | has("UserPromptSubmit")' "$H")" "forge does not capture prompts"
assert_eq "Write|Edit" "$(jq -r '.hooks.PostToolUse[0].matcher' "$H")" "post-edit is scoped to Write and Edit"
# The Foundry heartbeat runs on every tool call, so it must never block one.
for e in PostToolUse SubagentStop; do
  assert_eq '["",true]' "$(jq -c --arg e "$e" '.hooks[$e][] | select(.hooks[0].command | endswith("/foundry-beat.sh")) | [.matcher, .hooks[0].async]' "$H")" \
    "the Foundry heartbeat is async on every $e"
done
assert_contains "$(jq -r '.hooks.Stop[0].hooks[0].command' "$H")" "--typecheck" "the Stop hook runs the typecheck mode"
assert_eq "Bash|Write|Edit|Read|mcp__.*" "$(jq -r '.hooks.PreToolUse[0].matcher' "$H")" "the guard covers the tools it polices"

assert_eq '["UserPromptSubmit"]' "$(jq -c '.hooks | keys' forge-vault/hooks/hooks.json)" "forge-vault declares only UserPromptSubmit"
