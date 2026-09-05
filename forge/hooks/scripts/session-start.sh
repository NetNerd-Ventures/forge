#!/usr/bin/env bash
# SessionStart hook. Injects where the project stands, so a new session already knows
# without you pasting anything.
#
# The payload is built with `jq -n --arg`, never string concatenation — STATE.md is
# prose written by a human and will eventually contain quotes, dollars and backslashes.
# Always exits 0.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../../lib/hookenv.sh" 2>/dev/null || exit 0

forge_hook_read
forge_hook_active || exit 0
root="$(forge_hook_root)" || exit 0

project="$(forge_config_get "$root" '.project')"
[ -n "$project" ] || project="$(basename "$root")"

IFS=$'\t' read -r branch dirty <<EOF
$(forge_git_state "$root")
EOF

# Stage, via the same ladder the status line uses, so the two never disagree.
has_spec="$(forge_has_spec "$root")"
plan="$(forge_plan_for "$root" "$branch")"
has_plan=0
[ -n "$plan" ] && has_plan=1
IFS=$'\t' read -r ticked total <<EOF
$(forge_plan_progress "$plan")
EOF
fresh="$(forge_gates_fresh "$root")"
IFS=$'\t' read -r stage _color nudge <<EOF
$(forge_stage "$branch" "$dirty" "$has_spec" "$has_plan" "$ticked" "$total" "$fresh")
EOF

ctx="Project: ${project}
Branch: ${branch} (${dirty} uncommitted)
Stage: ${stage} — next: ${nudge}"

[ -n "$plan" ] && ctx="${ctx}
Active plan: ${plan#"$root"/} (${ticked}/${total} tasks done)"

# Open items: unticked boxes only, capped so a long STATE.md cannot flood the window.
if [ -f "$root/brain/STATE.md" ]; then
  open="$(grep '^- \[ \]' "$root/brain/STATE.md" 2>/dev/null | head -10 || true)"
  if [ -n "$open" ]; then
    ctx="${ctx}

Open right now (from brain/STATE.md):
${open}"
  fi
fi

# Last curated session note, if the vault is wired up on this machine.
if vault="$(forge_hook_vault 2>/dev/null)"; then
  last="$(find "$vault/Sessions" -maxdepth 1 -name '*.md' 2>/dev/null | sort | tail -1)"
  if [ -n "$last" ]; then
    title="$(grep -m1 '^# ' "$last" 2>/dev/null | sed 's/^# //')"
    [ -n "$title" ] || title="$(basename "$last" .md)"
    ctx="${ctx}

Last session: ${title}"
  fi
fi

jq -n --arg c "$ctx" '{
  hookSpecificOutput: {
    hookEventName: "SessionStart",
    additionalContext: $c
  }
}' 2>/dev/null || exit 0

exit 0
