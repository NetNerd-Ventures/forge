#!/usr/bin/env bash
# Installs the forge status line to a stable path and registers it in settings.json.
#
# statusLine is a settings key, not a plugin component type, and plugin install
# paths are version-stamped — so referencing the plugin cache directly would break
# on every upgrade. Copying to a stable path is what survives.
#
# Idempotent. Refuses to touch an unparseable settings file.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$HOME/.claude/statusline"
SETTINGS="$HOME/.claude/settings.json"
CMD="$DEST/forge.sh"

mkdir -p "$DEST/lib" || exit 1
cp "$HERE/forge-statusline.sh" "$CMD" || exit 1
cp "$HERE/../lib/stage.sh" "$HERE/../lib/project.sh" "$HERE/../lib/config.sh" "$HERE/../lib/recall.sh" "$DEST/lib/" || exit 1
chmod +x "$CMD"
echo "installed: $CMD"

if [ ! -f "$SETTINGS" ]; then
  mkdir -p "$(dirname "$SETTINGS")"
  jq -n --arg cmd "$CMD" \
    '{statusLine: {type: "command", command: $cmd, padding: 0}}' > "$SETTINGS"
  echo "created: $SETTINGS"
  exit 0
fi

if ! jq empty "$SETTINGS" >/dev/null 2>&1; then
  echo "refusing to modify unparseable $SETTINGS" >&2
  exit 1
fi

tmp="$(mktemp)"
if jq --arg cmd "$CMD" \
     '.statusLine = {type: "command", command: $cmd, padding: 0}' \
     "$SETTINGS" > "$tmp"; then
  mv "$tmp" "$SETTINGS"
  echo "registered statusLine in $SETTINGS"
else
  rm -f "$tmp"
  echo "failed to update $SETTINGS" >&2
  exit 1
fi
