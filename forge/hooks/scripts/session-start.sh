#!/usr/bin/env bash
# SessionStart hook. Injects what you were doing and what you planned next, so a new
# session already knows without you pasting anything.
#
# THIS HOOK IS DELIBERATELY NOT GATED ON .forge/config.json. Recall is useful in every
# repo, so it degrades: a forge project gets the full picture, a plain git repo gets
# branch + last commit + any open plan, and a directory with nothing to say gets
# nothing at all. The WRITE paths — prompt capture, guard rails — keep their gate.
#
# The payload is built with `jq -n --arg`, never string concatenation: STATE.md is
# human prose and will contain quotes, dollars and backslashes. Always exits 0.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../../lib/hookenv.sh" 2>/dev/null || exit 0

forge_hook_read

# Resolve a root even outside a forge project.
cwd="$(forge_hook_field '.cwd')"
[ -n "$cwd" ] || cwd="$PWD"
[ -d "$cwd" ] || exit 0

if root="$(forge_root "$cwd" 2>/dev/null)"; then
  is_forge=1
elif root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)"; then
  is_forge=0
else
  exit 0   # not a forge project and not a git repo: nothing worth saying
fi

# Keep forge's protected-branch pre-commit hook in place (lib/githook.sh). Only in
# forge projects, silently, and never over a project's own pre-commit hook.
if [ "$is_forge" = "1" ]; then
  # shellcheck disable=SC1091
  . "$HERE/../../lib/githook.sh" 2>/dev/null && forge_install_commit_hook "$root" >/dev/null 2>&1
fi

facts="$(forge_recall "$root" 2>/dev/null)" || exit 0
[ -n "$facts" ] || exit 0

r_val()  { printf '%s' "$facts" | grep "^$1=" | head -1 | cut -d= -f2-; }
r_vals() { printf '%s' "$facts" | grep "^$1=" | cut -d= -f2-; }

branch="$(r_val branch)"
dirty="$(r_val dirty)"
last="$(r_val last)"
last_session="$(r_val last_session)"
unwrapped="$(r_val unwrapped)"
plan="$(r_val plan)"
progress="$(r_val plan_progress)"

if [ "$is_forge" = "1" ]; then
  project="$(forge_config_get "$root" '.project')"
else
  project=""
fi
[ -n "$project" ] || project="$(basename "$root")"

ctx="Project: ${project}
Branch: ${branch:-unknown} (${dirty:-0} uncommitted)"

# Stage only makes sense for a forge project — it names forge's own workflow.
if [ "$is_forge" = "1" ]; then
  has_spec="$(forge_has_spec "$root")"
  p="$(forge_plan_for "$root" "${branch:-none}")"
  has_plan=0
  [ -n "$p" ] && has_plan=1
  IFS=$'\t' read -r tk tt <<EOF
$(forge_plan_progress "$p")
EOF
  fresh="$(forge_gates_fresh "$root")"
  IFS=$'\t' read -r stage _color nudge <<EOF
$(forge_stage "${branch:-none}" "${dirty:-0}" "$has_spec" "$has_plan" "$tk" "$tt" "$fresh")
EOF
  ctx="${ctx}
Stage: ${stage} — next: ${nudge}"
fi

ctx="${ctx}

Last thing you did: ${last}"

[ -n "$plan" ] && ctx="${ctx}
Active plan: ${plan} (${progress} tasks done)"

if [ -n "$last_session" ]; then
  ctx="${ctx}
Last session: ${last_session}"
  [ "$unwrapped" = "yes" ] && ctx="${ctx}
  (you have committed work since that Session-Log entry — /wrap when you stop)"
fi

open="$(r_vals next)"
if [ -n "$open" ]; then
  label="Planned next"
  [ "$(r_val next_kind)" = "none" ] && label="Planned next (nothing recorded)"
  ctx="${ctx}

${label}:
$(printf '%s' "$open" | sed 's/^/- /')"
fi

jq -n --arg c "$ctx" '{
  hookSpecificOutput: {
    hookEventName: "SessionStart",
    additionalContext: $c
  }
}' 2>/dev/null || exit 0

exit 0
