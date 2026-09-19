# shellcheck shell=bash
H=forge/hooks/hooks.json
assert_eq "0" "$(jq empty "$H" >/dev/null 2>&1; echo $?)" "hooks.json is valid json"
for e in PreToolUse PostToolUse UserPromptSubmit SessionStart Stop; do
  assert_eq "1" "$(jq -r --arg e "$e" 'if (.hooks | has($e)) then 1 else 0 end' "$H")" "declares $e"
done
assert_eq "0" "$(jq -r '[.. | .command? // empty | select(startswith("${CLAUDE_PLUGIN_ROOT}") | not)] | length' "$H")" \
  "every command is rooted at CLAUDE_PLUGIN_ROOT"

# Every referenced script must exist and be executable. A while-read loop, because
# the Stop command carries an argument and `for` would split on it.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  p="${c/\$\{CLAUDE_PLUGIN_ROOT\}/forge}"
  p="${p%% *}"
  assert_eq "1" "$([ -x "$p" ] && echo 1 || echo 0)" "$(basename "$p") exists and is executable"
done < <(jq -r '[.. | .command? // empty] | .[]' "$H")

assert_eq "Write|Edit" "$(jq -r '.hooks.PostToolUse[0].matcher' "$H")" "post-edit is scoped to Write and Edit"
assert_contains "$(jq -r '.hooks.Stop[0].hooks[0].command' "$H")" "--typecheck" "the Stop hook runs the typecheck mode"
assert_eq "Bash|Write|Edit|Read|mcp__.*" "$(jq -r '.hooks.PreToolUse[0].matcher' "$H")" "the guard covers the tools it polices"

# Every hook needs a timeout, or a hung script stalls the session
assert_eq "0" "$(jq -r '[.. | objects | select(has("type") and .type == "command") | select(has("timeout") | not)] | length' "$H")" \
  "every hook declares a timeout"

# The plugin manifest must not also declare hooks, or they would double-fire
assert_eq "0" "$(jq -r 'if has("hooks") then 1 else 0 end' forge/.claude-plugin/plugin.json)" \
  "plugin.json does not duplicate the hook declarations"
