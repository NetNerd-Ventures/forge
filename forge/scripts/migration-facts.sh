#!/usr/bin/env bash
# migration-facts.sh <project-root> [base-ref]
#
# Extracts reviewable facts about the migrations added since <base-ref> (default
# origin/staging) as plain `key=value` lines. supabase-guardian reads this instead of
# parsing SQL by eye — an agent that greps its own way through a diff misses the table
# that quietly has no RLS.
#
# STRICTLY READ-ONLY. Never writes, never applies, never connects to a database.
set -uo pipefail

ROOT="${1:-}"
BASE="${2:-origin/staging}"

if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2
  exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

MIGDIR="supabase/migrations"

# Added files only. A modified migration is its own problem (migrations are immutable
# once applied) but that is a different finding from "this new table has no RLS".
files="$(git -C "$ROOT" diff --name-only --diff-filter=A "${BASE}...HEAD" -- "$MIGDIR" 2>/dev/null)"

if [ -z "$files" ]; then
  echo "no new migrations since $BASE"
  exit 0
fi

echo "base=$BASE"
while IFS= read -r f; do
  [ -n "$f" ] || continue
  echo "migration=${f##*/}"
done <<EOF
$files
EOF

# All new migration SQL as one blob: a table created in one file is often secured in
# another within the same change set, and judging each file alone produces false alarms.
blob=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  [ -f "$ROOT/$f" ] && blob="${blob}
$(cat "$ROOT/$f")"
done <<EOF
$files
EOF

lower="$(printf '%s' "$blob" | tr '[:upper:]' '[:lower:]')"

# ── tables created, and whether each is secured and tested ───────────────────
tables="$(printf '%s' "$lower" \
  | grep -oE 'create table (if not exists )?[a-z0-9_]+\.[a-z0-9_]+' \
  | awk '{print $NF}' | sort -u)"

if [ -n "$tables" ]; then
  while IFS= read -r t; do
    [ -n "$t" ] || continue

    if printf '%s' "$lower" | grep -qE "alter table (only )?${t} enable row level security"; then
      rls=yes
    else
      rls=no
    fi

    # A pgTAP file naming the table is weak evidence, but its absence is strong
    # evidence: a policy nobody has written a test for has not been checked.
    if [ -d "$ROOT/supabase/tests" ] \
      && grep -rqi "${t##*.}" "$ROOT/supabase/tests" 2>/dev/null; then
      pgtap=yes
    else
      pgtap=no
    fi

    echo "table=$t rls=$rls pgtap=$pgtap"
  done <<EOF
$tables
EOF
fi

# ── policies created ─────────────────────────────────────────────────────────
printf '%s' "$lower" | grep -oE 'create policy "[^"]+" on [a-z0-9_]+\.[a-z0-9_]+' \
  | sed 's/^/policy=/' | sort -u

# A policy with no constraining predicate is the failure this whole file exists for.
printf '%s' "$lower" | grep -nE 'using[[:space:]]*\([[:space:]]*true[[:space:]]*\)' \
  | sed 's/^/unconstrained_policy=/' | head -20

# ── destructive statements ───────────────────────────────────────────────────
printf '%s' "$lower" \
  | grep -nE '(drop table|drop column|drop schema|truncate|alter column [a-z0-9_]+ type)' \
  | sed 's/^[0-9]*://' | sed 's/^[[:space:]]*/destructive=/' | head -20

exit 0
