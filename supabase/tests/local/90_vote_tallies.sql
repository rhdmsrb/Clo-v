-- Run after 00_stub.sql. Covers 20261206000500_get_vote_tallies.sql and its rollback.
-- Stubs are not the real schema: a pass proves the SQL's logic, not that it fits the live DB.
\set ON_ERROR_STOP on
set client_min_messages = warning;

create role service_role nologin;
alter table public.fit_checks add column group_id uuid, add column tags text[], add column vote_prompt text, add column occasion text, add column caption text;
create table public.fit_check_photos(id uuid primary key default gen_random_uuid(), fit_check_id uuid);
create table public.memberships(group_id uuid, profile_id uuid);
create function public.is_group_member(gid uuid) returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.memberships m where m.group_id = gid and m.profile_id = auth.uid()) $$;
grant all on all tables in schema public to anon, authenticated;
create function public.validate_fit_check_activity() returns trigger language plpgsql as $$ begin return new; end; $$;
create function public.create_fit_check_draft(p_id uuid, p_caption text default null, p_group_id uuid default null,
  p_occasion text default null, p_tags text[] default null, p_vote_prompt text default null) returns uuid
  language sql as 'select p_id';

\set c '''c0000000-0000-4000-8000-000000000000'''
\set v '''a0000000-0000-4000-8000-000000000000'''
\set s '''50000000-0000-4000-8000-000000000000'''
\set b '''b0000000-0000-4000-8000-000000000000'''
\set m '''d0000000-0000-4000-8000-000000000000'''
\set g '''90000000-0000-4000-8000-000000000000'''
\set live '''10000000-0000-4000-8000-000000000001'''
\set unvoted '''10000000-0000-4000-8000-000000000002'''
\set ended '''10000000-0000-4000-8000-000000000003'''
\set grp '''10000000-0000-4000-8000-000000000004'''
\set draft '''10000000-0000-4000-8000-000000000005'''
\set p1 '''e0000000-0000-4000-8000-00000000000a'''
\set p2 '''e0000000-0000-4000-8000-00000000000b'''

-- c creates; v votes on live; s is a stranger who voted on nothing live; b is blocked by c;
-- m is a member of group g and voted on its post.
insert into public.profiles(id, nickname) values (:c::uuid,'c'),(:v::uuid,'v'),(:s::uuid,'s'),(:b::uuid,'b'),(:m::uuid,'m');
insert into public.memberships values (:g::uuid, :m::uuid);
insert into public.blocked_users values (:c::uuid, :b::uuid);
insert into public.fit_checks(id, creator_id, is_public, status, expires_at, group_id) values
  (:live::uuid,    :c::uuid, true,  'live',  now() + interval '1 hour', null),
  (:unvoted::uuid, :c::uuid, true,  'live',  now() + interval '1 hour', null),
  (:ended::uuid,   :c::uuid, true,  'live',  now() - interval '1 hour', null),
  (:grp::uuid,     :c::uuid, false, 'live',  now() + interval '1 hour', :g::uuid),
  (:draft::uuid,   :c::uuid, true,  'draft', null, null);
insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values
  (:live::uuid, :p1::uuid, :v::uuid), (:live::uuid, :p1::uuid, :m::uuid), (:live::uuid, :p2::uuid, :b::uuid),
  (:unvoted::uuid, :p1::uuid, :v::uuid),
  (:ended::uuid, :p2::uuid, :v::uuid),
  (:grp::uuid, :p1::uuid, :m::uuid),
  (:draft::uuid, :p1::uuid, :v::uuid);

\ir ../../migrations/20261108000100_fit_check_audience.sql
\ir ../../migrations/20261206000500_get_vote_tallies.sql
-- As live after 20261206000400_hide_block_helpers: clients can no longer call the helper
-- directly; the SECURITY DEFINER batch function must still work through it.
revoke execute on function public.can_view_audience(uuid, text, uuid) from public, anon, authenticated;

create function pg_temp.expect(label text, actual bigint, wanted bigint) returns void language plpgsql as $$
begin
  if actual is distinct from wanted then raise exception 'FAIL %: got %, wanted %', label, actual, wanted; end if;
  raise notice 'ok  %', label;
end $$;

create function pg_temp.n(who text, q text) returns bigint language plpgsql as $$
declare r bigint;
begin
  perform set_config('request.jwt.claim.sub', who, true);
  set local role authenticated;
  execute q into r;
  reset role;
  return r;
end $$;

-- Votes counted for post `post` in a batch over every test post, as seen by `who`.
create function pg_temp.votes(who text, post text) returns bigint language plpgsql as $$
begin
  return coalesce(pg_temp.n(who, format(
    'select sum(vote_count) from public.get_vote_tallies(array[%L,%L,%L,%L,%L]::uuid[]) where fit_check_id = %L',
    '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
    '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000004',
    '10000000-0000-4000-8000-000000000005', post)), 0);
end $$;

set client_min_messages = notice;
begin;
-- A voter sees the live post they voted on, and nothing for a live post they did not vote on.
select pg_temp.expect('voter sees voted live post', pg_temp.votes(:v, :live), 3);
select pg_temp.expect('voter sees ended post', pg_temp.votes(:v, :ended), 1);
select pg_temp.expect('voter sees their other voted post', pg_temp.votes(:v, :unvoted), 1);
select pg_temp.expect('stranger sees nothing live', pg_temp.votes(:s, :live), 0);
select pg_temp.expect('stranger sees nothing on another live post', pg_temp.votes(:s, :unvoted), 0);
select pg_temp.expect('stranger sees the ended post', pg_temp.votes(:s, :ended), 1);
-- The creator sees every live post's totals.
select pg_temp.expect('creator sees live post', pg_temp.votes(:c, :live), 3);
select pg_temp.expect('creator sees group post', pg_temp.votes(:c, :grp), 1);
-- Per-photo split and is_mine for the voter.
select pg_temp.expect('voter sees both photos', pg_temp.n(:v, format(
  'select count(*) from public.get_vote_tallies(array[%L]::uuid[])', :live)), 2);
select pg_temp.expect('voter row is_mine on their photo', pg_temp.n(:v, format(
  'select count(*) from public.get_vote_tallies(array[%L]::uuid[]) where is_mine and photo_id = %L', :live, :p1)), 1);
-- Blocks and audiences.
select pg_temp.expect('blocked voter sees nothing', pg_temp.votes(:b, :live), 0);
select pg_temp.expect('blocked user sees no ended result', pg_temp.votes(:b, :ended), 0);
select pg_temp.expect('member voter sees group post', pg_temp.votes(:m, :grp), 1);
select pg_temp.expect('non-member sees no group post', pg_temp.votes(:v, :grp), 0);
select pg_temp.expect('drafts never returned, even to creator', pg_temp.votes(:c, :draft), 0);
-- Same answer as the single-post RPC for every caller and post.
select pg_temp.expect('matches get_live_vote_tally for the voter', pg_temp.n(:v, format(
  'select sum(vote_count) from public.get_live_vote_tally(%L)', :live)), pg_temp.votes(:v, :live));
select pg_temp.expect('matches get_live_vote_tally for a stranger', coalesce(pg_temp.n(:s, format(
  'select sum(vote_count) from public.get_live_vote_tally(%L)', :live)), 0), pg_temp.votes(:s, :live));
-- At most 50 ids are read.
select pg_temp.expect('51st id is ignored', pg_temp.n(:c, format(
  'select count(*) from public.get_vote_tallies(array_append(array_fill(%L::uuid, array[50]), %L::uuid))',
  :draft, :live)), 0);
select pg_temp.expect('no user gets nothing', pg_temp.n('', format(
  'select count(*) from public.get_vote_tallies(array[%L]::uuid[])', :live)), 0);
-- Privileges and hardening.
select pg_temp.expect('anon cannot execute', has_function_privilege('anon', 'public.get_vote_tallies(uuid[])', 'execute')::int, 0);
select pg_temp.expect('authenticated can execute', has_function_privilege('authenticated', 'public.get_vote_tallies(uuid[])', 'execute')::int, 1);
select pg_temp.expect('clients cannot call can_view_audience', has_function_privilege('authenticated', 'public.can_view_audience(uuid, text, uuid)', 'execute')::int, 0);
select pg_temp.expect('definer with empty search_path', (select count(*) from pg_proc
  where proname = 'get_vote_tallies' and prosecdef and proconfig @> array['search_path=""']), 1);
commit;

\ir ../../rollback/20261206000500_get_vote_tallies.sql
select pg_temp.expect('rollback removes the function', (select count(*) from pg_proc where proname = 'get_vote_tallies'), 0);
\echo ALL PASS
