-- Template: how to assert that an RLS policy actually denies what it should.
--
-- Copy this file for each table you secure. The four assertions below are the
-- minimum for any table: RLS is on, the policy exists, the owner sees their own
-- rows, and an anonymous caller sees nothing.
--
-- The single most common Supabase mistake is a table with a policy that reads
-- correctly but does not constrain — `using (true)`, or a predicate on a column the
-- caller controls. Assertions 3 and 4 are what catch that; the first two only prove
-- something is configured, not that it works.
--
-- Run with: pnpm test:db   (supabase test db)

begin;
select plan(4);

-- ── fixture ──────────────────────────────────────────────────────────────────
-- Created inside the transaction and rolled back, so this file is runnable as-is.
-- When you copy it for a real table, delete this block and test the real schema.

create table public.notes (
  id    uuid primary key default gen_random_uuid(),
  owner uuid not null,
  body  text not null
);

alter table public.notes enable row level security;

create policy "owners select own notes"
  on public.notes
  for select
  to authenticated
  using (owner = (current_setting('request.jwt.claims', true)::json ->> 'sub')::uuid);

grant select on public.notes to authenticated, anon;

insert into public.notes (owner, body) values
  ('11111111-1111-1111-1111-111111111111', 'alice note'),
  ('22222222-2222-2222-2222-222222222222', 'bob note');

-- ── 1. RLS is actually enabled ───────────────────────────────────────────────
select ok(
  (select relrowsecurity from pg_class where oid = 'public.notes'::regclass),
  'RLS is enabled on public.notes'
);

-- ── 2. the policy exists ─────────────────────────────────────────────────────
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'notes'),
  1,
  'public.notes has exactly one policy'
);

-- ── 3. an authenticated user sees only their own rows ────────────────────────
-- Claims are set before switching role: a limited role may not be able to set them.
set local request.jwt.claims = '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}';
set local role authenticated;

select is(
  (select count(*)::int from public.notes),
  1,
  'an authenticated user sees only their own note, not everyone''s'
);

reset role;

-- ── 4. an anonymous caller sees nothing ──────────────────────────────────────
set local request.jwt.claims = '{"role":"anon"}';
set local role anon;

select is(
  (select count(*)::int from public.notes),
  0,
  'an anonymous caller sees no notes at all'
);

reset role;

select * from finish();
rollback;
