#!/usr/bin/env bash
# Mechanical drift checks for a project's agent knowledge structure.
#
# Dependency-free on purpose: no node, no jq, no network. It has to keep working
# in a repo whose toolchain is the broken thing.
#
# Reports findings; never edits. The judgment calls (doc/code contradictions,
# missing rule costs) are in SKILL.md and cannot be automated.
#
#   bash audit.sh [repo-root]        # defaults to cwd
#
# Exit 0 = no mechanical findings. Exit 1 = findings to review.

set -uo pipefail
ROOT="${1:-.}"
cd "$ROOT" 2>/dev/null || { echo "No such directory: $ROOT" >&2; exit 2; }

FINDINGS=0
say()  { printf '%s\n' "$*"; }
flag() { printf '  FLAG  %s\n' "$*"; FINDINGS=$((FINDINGS+1)); }
ok()   { printf '  ok    %s\n' "$*"; }

# Locate the knowledge root: brain/, kb/, or notes/.
VAULT=""
for d in brain kb notes; do [ -d "$d" ] && { VAULT="$d"; break; }; done

say ""
say "Knowledge-structure audit: $(pwd)"
say "================================================================"

# ---------------------------------------------------------------- entry point
say ""
say "Entry point"
ENTRY=""
for f in CLAUDE.md AGENTS.md; do [ -f "$f" ] && { ENTRY="$f"; break; }; done
if [ -z "$ENTRY" ]; then
  flag "No CLAUDE.md or AGENTS.md — this repo has no agent entry point (run Mode A: INIT)"
else
  lines=$(wc -l < "$ENTRY" | tr -d ' ')
  bytes=$(wc -c < "$ENTRY" | tr -d ' ')
  if [ "$lines" -gt 250 ]; then
    flag "$ENTRY is $lines lines / ${bytes}B — over the ~250-line ceiling; move the *why* into the vault"
  else
    ok "$ENTRY is $lines lines / ${bytes}B"
  fi

  # A entry point with no runnable gate command is a trap.
  if grep -qiE '^\s*[-*|`]?\s*(npm|pnpm|yarn|bun|make|cargo|go|pytest|python|uv|bash|\./)[a-z ._/-]*(test|lint|typecheck|check|build)' "$ENTRY"; then
    ok "$ENTRY documents at least one runnable gate command"
  else
    flag "$ENTRY documents no test/lint/typecheck command — every session has to rediscover them"
  fi
fi

# ---------------------------------------------------------------------- vault
say ""
say "Knowledge vault"
if [ -z "$VAULT" ]; then
  flag "No brain/ kb/ notes/ directory — the *why* has nowhere to live but the entry point"
else
  ok "vault root: $VAULT/"

  # CONTEXT.md and its freshness stamp. Find the label line first, then pull any
  # date off it — the stamp is usually wrapped in markdown (**Last updated:** …),
  # so matching label-then-date in one regex misses real stamps.
  if [ -f "$VAULT/CONTEXT.md" ]; then
    stamp=$(grep -i 'last updated' "$VAULT/CONTEXT.md" | head -1 | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -1)
    if [ -z "$stamp" ]; then
      flag "$VAULT/CONTEXT.md has no 'Last updated: YYYY-MM-DD' stamp"
    else
      ok "$VAULT/CONTEXT.md last updated $stamp"
    fi
  else
    flag "No $VAULT/CONTEXT.md — nothing says what this project is or where things are written down"
  fi

  # STATE.md: the open-threads file, and whether anyone prunes it.
  if [ -f "$VAULT/STATE.md" ]; then
    pruned=$(grep -i 'last pruned' "$VAULT/STATE.md" | head -1 | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -1)
    open_items=$(grep -cE '^[[:space:]]*[-*] ' "$VAULT/STATE.md" 2>/dev/null || echo 0)
    if [ -z "$pruned" ]; then
      flag "$VAULT/STATE.md has $open_items items and no 'Last pruned:' date — open-threads files that are never pruned stop being trusted"
    else
      ok "$VAULT/STATE.md: $open_items open items, last pruned $pruned"
    fi
  else
    flag "No $VAULT/STATE.md — nothing tracks what is currently open"
  fi

  # Session continuity.
  if find "$VAULT" -iname 'Session-Log*.md' -print -quit 2>/dev/null | grep -q .; then
    ok "session log present"
  else
    flag "No Session-Log.md — nothing carries context from one session to the next"
  fi

  # ------------------------------------------------------------ index hygiene
  say ""
  say "Index hygiene (one line per note)"
  idx_count=0
  while IFS= read -r idx; do
    [ -n "$idx" ] || continue
    idx_count=$((idx_count+1))
    # Longest bullet row in this index, in words.
    longest=$(grep -E '^[[:space:]]*[-*] ' "$idx" 2>/dev/null | awk '{ if (NF>m) m=NF } END { print m+0 }')
    if [ "${longest:-0}" -gt 60 ]; then
      flag "$idx has a ${longest}-word row — indexes are one line + a hook; detail belongs in the note"
    fi
  done < <(find "$VAULT" -name '_index.md' 2>/dev/null)
  if [ "$idx_count" -eq 0 ]; then
    flag "No _index.md files in $VAULT/ — notes are unfindable without listing directories"
  else
    ok "$idx_count index file(s) checked"
  fi

  # ------------------------------------------------------------ orphan notes
  say ""
  say "Orphan notes (a note with no index row)"
  orphans=0; checked=0
  while IFS= read -r note; do
    [ -n "$note" ] || continue
    base=$(basename "$note" .md)
    # Structural files are reached from CONTEXT.md's vault map, not a folder index.
    case "$base" in _index|CONTEXT|STATE|README|Session-Log|Session-Log-Archive|Roadmap|Known-Issues) continue ;; esac
    dir=$(dirname "$note")
    checked=$((checked+1))
    if [ -f "$dir/_index.md" ] && ! grep -qF "$base" "$dir/_index.md" 2>/dev/null; then
      orphans=$((orphans+1))
      [ "$orphans" -le 8 ] && flag "orphan: ${note#./}"
    fi
  done < <(find "$VAULT" -name '*.md' 2>/dev/null)
  [ "$orphans" -gt 8 ] && flag "... and $((orphans-8)) more orphaned notes"
  [ "$orphans" -eq 0 ] && ok "no orphans among $checked notes"

  # Note shape (dated vs topic) is deliberately NOT checked here. Edit count does
  # not separate a living doc from a note touched by a bulk import, a security
  # redaction, or a repo-wide rename — tested against a real vault, the signal was
  # almost entirely those. It stays a judgment call in SKILL.md.
fi

# ----------------------------------------------------------------- docs/plans
say ""
say "Plans and runbooks"
if [ -d docs/plans ]; then
  if [ -f docs/plans/_template.md ]; then
    ok "docs/plans/_template.md present"
  else
    flag "docs/plans/ exists with no _template.md"
  fi
  if [ -d docs/plans/completed ]; then ok "docs/plans/completed/ present"; else
    flag "No docs/plans/completed/ — finished plans have nowhere to go and clutter the active list"; fi
else
  flag "No docs/plans/ — plans live in chat and die at the next compaction"
fi
if [ -d docs/runbooks ]; then
  ok "docs/runbooks/ present"
else
  flag "No docs/runbooks/ — ops procedures are undocumented"
fi

# ---------------------------------------------------------------- automation
say ""
say "Automation"
if [ -d .claude/skills ]; then
  ok "$(find .claude/skills -name SKILL.md 2>/dev/null | wc -l | tr -d ' ') project skill(s)"
else
  say "  --    no .claude/skills/ (optional)"
fi
if [ -d .github/workflows ]; then
  ok "$(find .github/workflows -name '*.yml' -o -name '*.yaml' 2>/dev/null | wc -l | tr -d ' ') CI workflow(s)"
else
  flag "No CI workflows — every convention here is enforced by hope"
fi

# -------------------------------------------------------------------- summary
say ""
say "================================================================"
if [ "$FINDINGS" -eq 0 ]; then
  say "No mechanical findings."
else
  say "$FINDINGS mechanical finding(s) above."
fi
say ""
say "NOT checked here — do these by hand (see SKILL.md):"
say "  1. Doc/code contradictions. Take the 10 most load-bearing claims in the"
say "     entry point (paths, commands, table names, ports, branch names) and"
say "     verify each against the code. Expect 2-4 wrong in any repo >6mo old."
say "     When a doc and the code disagree, ASK which is current. Never guess."
say "  2. Rules with no recorded cost. Every 'never do X' should carry what X"
say "     cost when it went wrong. If it never cost anything, it's a preference."
say ""
[ "$FINDINGS" -eq 0 ] || exit 1
