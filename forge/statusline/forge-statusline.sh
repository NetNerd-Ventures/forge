#!/usr/bin/env bash
# Forge status line. Reads Claude Code status JSON on stdin, prints 1-2 rows.
# Never exits non-zero, never writes to stderr.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# In the repo the libs sit at ../lib; once installed to ~/.claude/statusline
# they sit alongside at ./lib. Try both.
for _d in "$HERE/../lib" "$HERE/lib"; do
  if [ -f "$_d/stage.sh" ] && [ -f "$_d/project.sh" ]; then
    # shellcheck disable=SC1091  # path is resolved at runtime from two candidates
    . "$_d/stage.sh"
    # shellcheck disable=SC1091  # path is resolved at runtime from two candidates
    . "$_d/project.sh"
    # shellcheck disable=SC1091  # optional; the renderer degrades without it
    [ -f "$_d/config.sh" ] && . "$_d/config.sh"
    # shellcheck disable=SC1091
    [ -f "$_d/recall.sh" ] && . "$_d/recall.sh"
    break
  fi
done
command -v forge_stage >/dev/null 2>&1 || exit 0

# Waiting-session count from the CCSM dashboard, if it is running.
#
# CCSM's server publishes ~/.claude/ccsm/summary.json on change. We read the FILE,
# never the network: this script has a <50ms budget and an in-flight render is
# cancelled on the next update, so even a 50ms curl can eat the whole thing.
# Stale (>20s) means the server is gone and a frozen count would be a lie.
# Prints the count, or nothing. Never stderr.
ccsm_waiting() {
  local f="${CCSM_SUMMARY_FILE:-$HOME/.claude/ccsm/summary.json}" out
  [ -f "$f" ] || return 0
  # jq's own `now` rather than $(date +%s) — one fewer fork. Measured interleaved:
  # 23.1ms vs 25.3ms, so the saving is small; jq startup dominates. The whole read
  # costs ~14ms, paid only when CCSM is running (the -f test above short-circuits).
  out="$(jq -r \
    'if (type=="object") and ((.written_at|type)=="number") and (now - .written_at) < 20 and ((.waiting|type)=="number") and .waiting > 0 then .waiting else empty end' \
    "$f" 2>/dev/null)" || return 0
  [ -n "$out" ] && printf '%s' "$out"
  return 0
}

minimal_row() {
  local model="$1" dir="$2" ctx="$3" branch dirty dirtymark="" waitmark="" w
  branch="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null || echo '-')"
  dirty="$(git -C "$dir" status --porcelain 2>/dev/null | grep -c '^' || true)"
  [ "${dirty:-0}" -gt 0 ] && dirtymark=" ✚${dirty}"
  w="$(ccsm_waiting)"
  [ -n "$w" ] && waitmark="  \033[33m⚠ ${w} waiting\033[0m"
  # shellcheck disable=SC2059  # waitmark carries its own escape codes by design
  printf "\033[2m%s\033[0m · %s  \033[2m⎇\033[0m %s%s  \033[2m◷\033[0m %s%%${waitmark}\n" \
    "$model" "$(basename "$dir")" "$branch" "$dirtymark" "$ctx"
}

main() {
  local input dir session model ctx cost
  input="$(cat)"

  IFS=$'\t' read -r dir session model ctx cost <<EOF
$(printf '%s' "$input" | jq -r '[
    (.workspace.current_dir // .cwd // "."),
    (.session_id // "nosession"),
    (.model.display_name // "?"),
    (.context_window.used_percentage // 0),
    (.cost.total_cost_usd // 0)
  ] | @tsv' 2>/dev/null)
EOF

  [ -n "${dir:-}" ] || dir="."
  [ -n "${session:-}" ] || session="nosession"
  [ -n "${model:-}" ] || model="?"
  [ -n "${ctx:-}" ] || ctx=0
  [ -n "${cost:-}" ] || cost=0

  local root
  if ! root="$(forge_root "$dir" 2>/dev/null)"; then
    minimal_row "$model" "$dir" "$ctx"
    return 0
  fi

  local cache name branch dirty stage color nudge fresh unwrapped now mtime
  cache="${TMPDIR:-/tmp}/forge-status-v2-${session}.cache"
  now="$(date +%s)"
  mtime=0
  # GNU stat -c first: GNU stat -f means filesystem, not BSD format.
  [ -f "$cache" ] && mtime="$(stat -c %Y "$cache" 2>/dev/null || stat -f %m "$cache" 2>/dev/null || echo 0)"

  if [ -f "$cache" ] && [ "$((now - mtime))" -lt 3 ]; then
    IFS=$'\t' read -r name branch dirty stage color nudge fresh unwrapped < "$cache"
  else
    name="$(basename "$root")"
    IFS=$'\t' read -r branch dirty <<EOF
$(forge_git_state "$root")
EOF
    local has_spec has_plan plan ticked total
    has_spec="$(forge_has_spec "$root")"
    plan="$(forge_plan_for "$root" "$branch")"
    has_plan=0
    [ -n "$plan" ] && has_plan=1
    IFS=$'\t' read -r ticked total <<EOF
$(forge_plan_progress "$plan")
EOF
    fresh="$(forge_gates_fresh "$root")"
    IFS=$'\t' read -r stage color nudge <<EOF
$(forge_stage "$branch" "$dirty" "$has_spec" "$has_plan" "$ticked" "$total" "$fresh")
EOF
    # Did work get committed since the last Session-Log entry? A cheap "you never wrote
    # this up" signal, computed here so it rides the same 3s cache as the git facts.
    unwrapped="$(forge_recall "$root" 2>/dev/null | grep '^unwrapped=' | head -1 | cut -d= -f2-)"
    [ -n "$unwrapped" ] || unwrapped=no
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$name" "$branch" "$dirty" "$stage" "$color" "$nudge" "$fresh" "$unwrapped" > "$cache"
  fi

  local dirtymark="" waitmark="" w
  [ "${dirty:-0}" -gt 0 ] && dirtymark=" ✚${dirty}"
  w="$(ccsm_waiting)"
  [ -n "$w" ] && waitmark="  \033[33m⚠ ${w} waiting\033[0m"

  # shellcheck disable=SC2059  # waitmark carries its own escape codes by design
  printf "\033[2m⚒\033[0m %s  \033[2m⎇\033[0m %s%s  \033[2m◷\033[0m %s%%  \033[2m\$%s\033[0m${waitmark}\n" \
    "$name" "$branch" "$dirtymark" "$ctx" "$cost"

  local overlay=""
  if [ "${fresh:-1}" = "0" ] && [ "$stage" != "PROD" ]; then
    overlay="  \033[33m! pnpm verify\033[0m"
  fi
  if [ "${unwrapped:-no}" = "yes" ]; then
    overlay="${overlay}  \033[2m⏮ unwrapped\033[0m"
  fi
  if [ "${ctx%%.*}" -gt 70 ] 2>/dev/null; then
    overlay="${overlay}  \033[33m⏳${ctx}%% — /wrap\033[0m"
  fi

  # shellcheck disable=SC2059  # overlay carries its own escape codes by design
  printf "\033[${color}m▸ %s\033[0m — %s${overlay}\n" "$stage" "$nudge"
}

main || true
exit 0
