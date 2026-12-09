# shellcheck shell=bash
assert_eq "forge" "$(jq -r '.name' forge/.claude-plugin/plugin.json)" "plugin name is forge"
assert_eq "2.0.0" "$(jq -r '.version' forge/.claude-plugin/plugin.json)" "plugin version is 2.0.0"
assert_eq "forge" "$(jq -r '.plugins[0].name' .claude-plugin/marketplace.json)" "marketplace lists forge"
assert_eq "netnerd-forge" "$(jq -r '.name' .claude-plugin/marketplace.json)" "marketplace is named netnerd-forge"
assert_eq "./forge" "$(jq -r '.plugins[0].source' .claude-plugin/marketplace.json)" "marketplace points at ./forge"

# Two plugins in one marketplace; each source holds a manifest whose name matches.
assert_eq '["forge","forge-vault"]' "$(jq -c '.plugins | map(.name)' .claude-plugin/marketplace.json)" "marketplace lists forge and forge-vault"
assert_eq "1.0.0" "$(jq -r '.version' forge-vault/.claude-plugin/plugin.json 2>/dev/null)" "forge-vault version is 1.0.0"
assert_eq "1.0.0" "$(jq -r '.plugins[] | select(.name == "forge-vault") | .version' .claude-plugin/marketplace.json)" "marketplace pins forge-vault 1.0.0"
while IFS=$'\t' read -r name src; do
  assert_eq "$name" "$(jq -r '.name' "$src/.claude-plugin/plugin.json" 2>/dev/null)" "marketplace source $src holds plugin $name"
done < <(jq -r '.plugins[] | [.name, .source] | @tsv' .claude-plugin/marketplace.json)
