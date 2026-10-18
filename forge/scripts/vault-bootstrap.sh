#!/usr/bin/env bash
# vault-bootstrap.sh <project-root> <vault-root>
#
# Creates <vault-root>/Projects/<name>/ with the append-only prompt archive, the
# thinking and session folders, the MOC note, and symlinks into the repo. Records the
# resolved path in .forge/local.json, which is what the Phase 3 hooks read.
#
# Only brain/ and docs/ are symlinked, never the repo root — symlinking the root would
# drag node_modules into the Obsidian index and make the vault unusable.
#
# Idempotent, and never overwrites a MOC note that already exists.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091
. "$FORGE_ROOT/lib/config.sh"

PROJ="${1:-}"
VAULT="${2:-}"

if [ -z "$PROJ" ] || [ ! -f "$PROJ/.forge/config.json" ]; then
  echo "not a forge project: ${PROJ:-<none>} (no .forge/config.json)" >&2
  exit 1
fi
if [ -z "$VAULT" ] || [ ! -d "$VAULT" ]; then
  echo "vault not found: ${VAULT:-<none>}" >&2
  exit 1
fi

PROJ="$(cd "$PROJ" && pwd)"
VAULT="$(cd "$VAULT" && pwd)"

NAME="$(forge_config_get "$PROJ" '.project')"
if [ -z "$NAME" ]; then
  echo "config has no .project" >&2
  exit 1
fi

DEST="$VAULT/Projects/$NAME"
mkdir -p "$DEST/Prompts" "$DEST/Thinking" "$DEST/Sessions" || exit 1

# ── MOC: created once, never overwritten ─────────────────────────────────────
if [ ! -f "$DEST/$NAME.md" ]; then
  cp "$FORGE_ROOT/templates/vault/project-moc.md" "$DEST/$NAME.md"
  LC_ALL=C sed -i.forge-sedtmp \
    -e "s|{{PROJECT}}|${NAME}|g" \
    -e "s|{{REPO_PATH}}|${PROJ}|g" \
    -e "s|{{DATE}}|$(date +%Y-%m-%d)|g" \
    "$DEST/$NAME.md"
  rm -f "$DEST/$NAME.md.forge-sedtmp"
  echo "created MOC: $DEST/$NAME.md"
else
  echo "MOC already exists, left untouched: $DEST/$NAME.md"
fi

# ── symlinks: brain/ and docs/ only ──────────────────────────────────────────
# -n so a re-run replaces the link rather than creating one inside the old target.
[ -d "$PROJ/brain" ] && ln -sfn "$PROJ/brain" "$DEST/repo-brain"
[ -d "$PROJ/docs" ]  && ln -sfn "$PROJ/docs"  "$DEST/repo-docs"

# ── record the path for the hooks ────────────────────────────────────────────
tmp="$(mktemp)"
if [ -f "$PROJ/.forge/local.json" ] && jq empty "$PROJ/.forge/local.json" >/dev/null 2>&1; then
  jq --arg v "$DEST" '.vault = $v' "$PROJ/.forge/local.json" > "$tmp" && mv "$tmp" "$PROJ/.forge/local.json"
else
  jq -n --arg v "$DEST" '{vault: $v}' > "$PROJ/.forge/local.json"
  rm -f "$tmp"
fi

cat <<SUMMARY
==> vault ready: $DEST

  Prompts/      append-only prompt archive (written by the capture hook)
  Thinking/     brainstorms and spec interviews
  Sessions/     curated session notes (written by /wrap)
  $NAME.md      map of content
  repo-brain -> $PROJ/brain
  repo-docs  -> $PROJ/docs

Path recorded in .forge/local.json (gitignored — it is machine-specific).
SUMMARY
