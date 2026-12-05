# shellcheck shell=bash
assert_eq "forge" "$(jq -r '.name' forge/.claude-plugin/plugin.json)" "plugin name is forge"
assert_eq "1.5.3" "$(jq -r '.version' forge/.claude-plugin/plugin.json)" "plugin version is 1.5.3"
assert_eq "forge" "$(jq -r '.plugins[0].name' .claude-plugin/marketplace.json)" "marketplace lists forge"
assert_eq "./forge" "$(jq -r '.plugins[0].source' .claude-plugin/marketplace.json)" "marketplace points at ./forge"
