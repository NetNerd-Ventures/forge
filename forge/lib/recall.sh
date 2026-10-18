#!/usr/bin/env bash
# "What was I doing, and what did I plan next?" — answered for ANY git repo, not just
# forge projects. This is the one recall path that is deliberately NOT gated on
# .forge/config.json; the write paths (prompt capture, guard rails) keep their gate.
#
# forge_recall <root> — prints key=value lines. Never errors, never writes.
#
#   branch=          dirty=
#   last_kind=       in_progress | commit | none
#   last=            one line describing the last thing done
#   last_session=    title of the newest vault session note   (optional)
#   unwrapped=       yes | no    — work committed since the last session note
#   next_kind=       state | plan | stage | none
#   next=            repeated, one per open item              (0..3)
#   plan=            path to the active plan                  (optional)
#   plan_progress=   ticked/total                             (optional)

# ${BASH_SOURCE[0]} is empty under zsh, which made dirname "" resolve to the CWD and
# silently fail to find the sibling libs — producing plausible but incomplete output.
# Fall back to $0, and below, do not depend on those libs for the vault read at all.
FORGE_RECALL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)" || FORGE_RECALL_DIR="."
# shellcheck disable=SC1091
. "$FORGE_RECALL_DIR/config.sh" 2>/dev/null || true
# shellcheck disable=SC1091
. "$FORGE_RECALL_DIR/project.sh" 2>/dev/null || true

# forge_state_items <state-file> [max] — the open threads, one per line.
#
# STATE.md as the template actually writes it uses `## Act now` sections with PLAIN
# bullets, not checkboxes. Reading only `- [ ]` meant real STATE.md files looked empty.
# Accepts both shapes, skips ticked boxes, and ignores indented continuation lines so a
# wrapped bullet does not become two items.
forge_state_items() {
  local f="$1" max="${2:-3}"
  [ -f "$f" ] || return 0
  grep '^- ' "$f" 2>/dev/null \
    | grep -v '^- \[[xX]\]' \
    | sed -e 's/^- \[ \] *//' -e 's/^- *//' \
    | cut -c1-120 \
    | head -"$max"
  return 0
}

# _forge_ago <epoch> — "12m ago", "3h ago", "2d ago"
_forge_ago() {
  local then="$1" now delta
  now="$(date +%s)"
  delta=$((now - then))
  [ "$delta" -lt 0 ] && delta=0
  if [ "$delta" -lt 3600 ]; then
    printf '%dm ago' $((delta / 60))
  elif [ "$delta" -lt 86400 ]; then
    printf '%dh ago' $((delta / 3600))
  else
    printf '%dd ago' $((delta / 86400))
  fi
}

forge_recall() {
  local root="${1:-$PWD}"
  [ -d "$root" ] || return 0
  root="$(cd "$root" 2>/dev/null && pwd)" || return 0

  # ── branch and dirt ─────────────────────────────────────────────────────────
  local branch dirty
  if git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
    branch="$(git -C "$root" symbolic-ref --quiet --short HEAD 2>/dev/null || echo detached)"
    dirty="$(git -C "$root" status --porcelain 2>/dev/null | grep -c '^' || true)"
  else
    branch=""
    dirty=0
  fi
  [ -n "$branch" ] && echo "branch=$branch"
  echo "dirty=${dirty:-0}"

  # ── the last thing done ─────────────────────────────────────────────────────
  # Uncommitted work outranks the last commit: if the tree is dirty, THAT is what
  # you were doing, and reporting the last commit instead would be actively wrong.
  local newest="" newest_mt=0 f mt
  if [ "${dirty:-0}" -gt 0 ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      [ -f "$root/$f" ] || continue
      mt="$(stat -c %Y "$root/$f" 2>/dev/null || stat -f %m "$root/$f" 2>/dev/null || echo 0)"
      if [ "$mt" -gt "$newest_mt" ]; then
        newest_mt="$mt"
        newest="$f"
      fi
    done <<EOF
$(git -C "$root" status --porcelain 2>/dev/null | sed 's/^...//' | head -200)
EOF
    echo "last_kind=in_progress"
    if [ -n "$newest" ]; then
      echo "last=in progress: ${dirty} file(s) changed, most recently ${newest} ($(_forge_ago "$newest_mt"))"
    else
      echo "last=in progress: ${dirty} file(s) changed"
    fi
  elif git -C "$root" rev-parse HEAD >/dev/null 2>&1; then
    echo "last_kind=commit"
    echo "last=last commit: $(git -C "$root" log -1 --format='%s (%cr)' 2>/dev/null)"
  else
    echo "last_kind=none"
    echo "last=nothing recorded yet"
  fi

  # ── the last session note, and whether work outran it ───────────────────────
  local vault last_note note_date commit_date
  # Read local.json directly rather than via forge_local_get: recall must not go
  # silently blind when it is sourced somewhere its sibling libs did not load.
  vault=""
  if [ -f "$root/.forge/local.json" ]; then
    vault="$(jq -r '.vault // ""' "$root/.forge/local.json" 2>/dev/null)"
  fi
  if [ -n "$vault" ] && [ -d "$vault/Sessions" ]; then
    last_note="$(find "$vault/Sessions" -maxdepth 1 -name '*.md' 2>/dev/null | sort | tail -1)"
    if [ -n "$last_note" ]; then
      local title
      title="$(grep -m1 '^# ' "$last_note" 2>/dev/null | sed 's/^# //')"
      [ -n "$title" ] || title="$(basename "$last_note" .md)"
      echo "last_session=$title"
      # Timestamps, not dates. Comparing YYYY-MM-DD meant this could only fire when
      # you committed on a later DAY than the note — never same-day, which is exactly
      # when "you never wrote this up" is worth saying.
      note_date="$(stat -c %Y "$last_note" 2>/dev/null || stat -f %m "$last_note" 2>/dev/null || echo 0)"
      commit_date="$(git -C "$root" log -1 --format=%ct 2>/dev/null || echo '')"
      if [ -n "$commit_date" ] && [ "$commit_date" -gt "$note_date" ] 2>/dev/null; then
        echo "unwrapped=yes"
      else
        echo "unwrapped=no"
      fi
    fi
  fi

  # ── what was planned next ───────────────────────────────────────────────────
  local open plan ticked total
  open="$(forge_state_items "$root/brain/STATE.md" 3)"
  if [ -n "$open" ]; then
    echo "next_kind=state"
    while IFS= read -r f; do
      [ -n "$f" ] && echo "next=$f"
    done <<EOF
$open
EOF
    return 0
  fi

  # The plan probes live in project.sh. If it did not load, say so rather than
  # reporting "nothing recorded", which would be a different and wrong claim.
  if ! command -v forge_plan_for >/dev/null 2>&1; then
    echo "next_kind=unknown"
    echo "next=could not read plans (project.sh not loaded)"
    return 0
  fi
  plan="$(forge_plan_for "$root" "${branch:-none}" 2>/dev/null)"
  if [ -n "$plan" ] && [ -f "$plan" ]; then
    IFS=$'\t' read -r ticked total <<EOF
$(forge_plan_progress "$plan")
EOF
    if [ "${total:-0}" -gt 0 ]; then
      echo "plan=${plan#"$root"/}"
      echo "plan_progress=${ticked}/${total}"
      open="$(grep '^- \[ \]' "$plan" 2>/dev/null | sed 's/^- \[ \] *//' | cut -c1-120 | head -3 || true)"
      if [ -n "$open" ]; then
        echo "next_kind=plan"
        while IFS= read -r f; do
          [ -n "$f" ] && echo "next=$f"
        done <<EOF
$open
EOF
        return 0
      fi
    fi
  fi

  # Nothing recorded. Say so — silence would read as "nothing pending", which is a lie.
  echo "next_kind=none"
  echo "next=nothing recorded — no brain/STATE.md and no open plan"
  return 0
}
