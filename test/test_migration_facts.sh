# shellcheck shell=bash
FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/supabase/migrations" "$FIX/supabase/tests" "$FIX/.forge"
jq -n '{project:"acme"}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b staging
git -C "$FIX" add -A
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m base
git -C "$FIX" checkout -q -b feature/x

cat > "$FIX/supabase/migrations/20260101000000_good.sql" <<'SQL'
create table public.notes (id uuid primary key, owner uuid not null);
alter table public.notes enable row level security;
create policy "own notes" on public.notes for select using (owner = auth.uid());
SQL
cat > "$FIX/supabase/migrations/20260101000001_bad.sql" <<'SQL'
create table public.secrets (id uuid primary key);
drop table public.notes;
SQL
git -C "$FIX" add -A
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m migrations

OUT="$(bash forge/scripts/migration-facts.sh "$FIX" staging)"
assert_contains "$OUT" "20260101000000_good.sql" "lists the new migrations"
assert_contains "$OUT" "public.notes rls=yes" "detects RLS enabled"
assert_contains "$OUT" "public.secrets rls=no" "flags a table with no RLS"
assert_contains "$OUT" "destructive" "flags the drop table"
assert_contains "$OUT" "drop table public.notes" "quotes the destructive statement"
assert_contains "$OUT" "policy=" "reports the policies created"
assert_contains "$OUT" "pgtap=no" "reports that no pgTAP test covers the new tables"

# A pgTAP test for one table should flip only that table's flag
printf 'select plan(1);\nselect ok(true, %s);\n' "'notes'" > "$FIX/supabase/tests/notes.test.sql"
git -C "$FIX" add -A; git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m tests
OUT2="$(bash forge/scripts/migration-facts.sh "$FIX" staging)"
assert_contains "$OUT2" "table=public.notes rls=yes pgtap=yes" "sees a pgTAP test naming the table"
assert_contains "$OUT2" "table=public.secrets rls=no pgtap=no" "still flags the untested table"

# No new migrations at all
git -C "$FIX" checkout -q staging
CLEAN="$(bash forge/scripts/migration-facts.sh "$FIX" staging)"
assert_contains "$CLEAN" "no new migrations" "says so when there is nothing to review"

# Must be read-only. Baseline is taken ON feature/x — the migrations do not exist on
# staging, so measuring there compared "missing" against the real file.
git -C "$FIX" checkout -q feature/x
BEFORE="$(cksum < "$FIX/supabase/migrations/20260101000000_good.sql")"
bash forge/scripts/migration-facts.sh "$FIX" staging >/dev/null
assert_eq "$BEFORE" "$(cksum < "$FIX/supabase/migrations/20260101000000_good.sql")" "never modifies a migration"

# Not a forge project
assert_eq "1" "$(bash forge/scripts/migration-facts.sh /nonexistent staging >/dev/null 2>&1; echo $?)" "refuses a non-forge directory"

rm -rf "$FIX"
