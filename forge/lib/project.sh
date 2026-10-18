#!/usr/bin/env bash
# Filesystem and git probes for a forge project. Runs on BSD (macOS) and GNU (CI).

forge_root() {
  local d="${1:-$PWD}"
  d="$(cd "$d" 2>/dev/null && pwd)" || return 1
  while [ "$d" != "/" ]; do
    if [ -f "$d/.forge/config.json" ]; then
      printf '%s\n' "$d"
      return 0
    fi
    d="$(dirname "$d")"
  done
  return 1
}

forge_git_state() {
  local root="$1" branch dirty
  branch="$(git -C "$root" symbolic-ref --quiet --short HEAD 2>/dev/null)" || branch="detached"
  dirty="$(git -C "$root" status --porcelain 2>/dev/null | grep -c '^' || true)"
  printf '%s\t%s\n' "$branch" "${dirty:-0}"
}

forge_has_spec() {
  local root="$1" found
  found="$(find "$root/docs/specs" -maxdepth 1 -name '*.md' -print -quit 2>/dev/null)"
  if [ -n "$found" ]; then printf '1\n'; else printf '0\n'; fi
}

forge_plan_for() {
  local root="$1" branch="$2" slug plan
  slug="${branch##*/}"
  plan="$(find "$root/docs/plans" -maxdepth 1 -name "*${slug}*.md" -print -quit 2>/dev/null)"
  if [ -z "$plan" ]; then
    # Newest by mtime, excluding the template. GNU stat -c first: GNU stat -f means filesystem.
    local f newest=0 m
    for f in "$root"/docs/plans/*.md; do
      [ -f "$f" ] || continue
      case "${f##*/}" in _template.md) continue ;; esac
      m="$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo 0)"
      if [ "$m" -gt "$newest" ]; then
        newest="$m"
        plan="$f"
      fi
    done
  fi
  printf '%s\n' "$plan"
}

forge_plan_progress() {
  local f="$1" ticked total
  if [ ! -f "$f" ]; then
    printf '0\t0\n'
    return 0
  fi
  ticked="$(grep -c '^- \[x\]' "$f" 2>/dev/null || true)"
  total="$(grep -c '^- \[[ x]\]' "$f" 2>/dev/null || true)"
  printf '%s\t%s\n' "${ticked:-0}" "${total:-0}"
}

forge_gates_fresh() {
  local root="$1" stamp="$1/.forge/last-verify" newer
  if [ ! -f "$stamp" ]; then
    printf '0\n'
    return 0
  fi
  newer="$(find "$root" \
    \( -path "$root/node_modules" -o -path "$root/.git" -o -path "$root/.next" \) -prune -o \
    -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.sql' \) -newer "$stamp" -print -quit 2>/dev/null)"
  if [ -n "$newer" ]; then printf '0\n'; else printf '1\n'; fi
}
