-- Covers 20261206000100_trending_tags.sql and 20261206000200_search_functions.sql.
-- Run against the checked-in snapshot in a disposable cluster (see README.md):
--   00_snapshot_bootstrap.sql, baseline, 20261107000100, 20261108000100, the two
--   search migrations, then this file. Expect the last line to read ALL PASS.
\set ON_ERROR_STOP on
set client_min_messages = warning;

\set v   '''a0000000-0000-4000-8000-000000000001'''
\set a   '''a0000000-0000-4000-8000-000000000002'''
\set fr  '''a0000000-0000-4000-8000-000000000003'''
\set st  '''a0000000-0000-4000-8000-000000000004'''
\set bl  '''a0000000-0000-4000-8000-000000000005'''

insert into auth.users(id) values (:v::uuid), (:a::uuid), (:fr::uuid), (:st::uuid), (:bl::uuid);
insert into public.profiles(id, nickname, account_code) values
  (:v::uuid, 'viewer', 'CLOV-VIEW0001'), (:a::uuid, 'maya', 'CLOV-MAYA0001'),
  (:fr::uuid, 'mari', 'CLOV-FRND0001'), (:st::uuid, 'stranger', 'CLOV-STRA0001'),
  (:bl::uuid, 'mallory', 'CLOV-BLOK0001');
insert into public.friendships(user_low, user_high) values (least(:v::uuid, :fr::uuid), greatest(:v::uuid, :fr::uuid));
insert into public.blocked_users(blocker_id, blocked_id) values (:bl::uuid, :v::uuid);

insert into public.fit_checks(id, creator_id, audience, status, caption, occasion, tags, vote_count, comment_count, expires_at, created_at) values
  ('b0000000-0000-4000-8000-000000000001', :a::uuid,  'public',  'live', 'Office look', 'Work, Date', '{minimal}', 1, 0, null, now() - interval '2 hours'),
  ('b0000000-0000-4000-8000-000000000002', :a::uuid,  'public',  'live', 'save 50x on this blazer', 'Party', '{}', 9, 1, null, now() - interval '3 hours'),
  ('b0000000-0000-4000-8000-000000000003', :fr::uuid, 'friends', 'live', 'friend blazer', null, '{}', 0, 0, null, now() - interval '1 hour'),
  ('b0000000-0000-4000-8000-000000000004', :st::uuid, 'friends', 'live', 'stranger blazer', null, '{minimal}', 0, 0, null, now()),
  ('b0000000-0000-4000-8000-000000000005', :bl::uuid, 'public',  'live', 'blocked blazer', 'Work', '{minimal}', 50, 5, null, now()),
  ('b0000000-0000-4000-8000-000000000006', :a::uuid,  'public',  'live', 'ended blazer', 'Work', '{}', 0, 0, now() - interval '1 hour', now()),
  ('b0000000-0000-4000-8000-000000000007', :v::uuid,  'private', 'live', 'my private blazer', 'Work', '{minimal}', 0, 0, null, now());

set role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', false);

do $$
declare ids uuid[];
begin
  -- Looks: public and friends' posts only; strangers' friends-only, blocked, ended and private are out.
  select array_agg(id order by id) into ids from public.search_fit_checks('blazer');
  if ids is distinct from array['b0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000003']::uuid[] then
    raise exception 'search_fit_checks visibility wrong: %', ids;
  end if;

  -- LIKE wildcards in the text are literal: "50%" must not match "50x".
  if exists (select 1 from public.search_fit_checks('50%')) then
    raise exception 'search_fit_checks did not escape %%';
  end if;

  -- Occasion text is searched too, and an exact tag matches occasions case-insensitively.
  if not exists (select 1 from public.search_fit_checks('date')) then raise exception 'occasion text not searched'; end if;
  select array_agg(id) into ids from public.search_fit_checks(p_tag => 'WORK');
  if ids is distinct from array['b0000000-0000-4000-8000-000000000001']::uuid[] then
    raise exception 'tag filter wrong: %', ids;
  end if;

  -- Popular puts the most voted first; newest puts the latest first.
  select array_agg(id) into ids from public.search_fit_checks(p_sort => 'popular');
  if ids[1] <> 'b0000000-0000-4000-8000-000000000002' then raise exception 'popular order wrong: %', ids; end if;
  select array_agg(id) into ids from public.search_fit_checks(p_sort => 'newest');
  if ids[1] <> 'b0000000-0000-4000-8000-000000000003' then raise exception 'newest order wrong: %', ids; end if;

  -- Tags: counts only what the viewer can see (one "minimal" post, not the stranger's or blocked one).
  if (select look_count from public.search_tags('min') where tag = 'minimal') <> 1 then
    raise exception 'search_tags count wrong';
  end if;
  if (select tag from public.search_tags('wor') limit 1) <> 'work' then raise exception 'search_tags prefix wrong'; end if;

  -- Trending counts tags and occasions once per visible post.
  if (select look_count from public.trending_tags() where tag = 'work') <> 1 then raise exception 'trending work wrong'; end if;
  if (select look_count from public.trending_tags() where tag = 'party') <> 1 then raise exception 'trending party wrong'; end if;

  -- People: by nickname or CLO-V ID, never self or a blocked pair, at least 2 characters.
  if (select count(*) from public.search_people('ma')) <> 2 then raise exception 'people by nickname wrong'; end if;
  if exists (select 1 from public.search_people('mallory')) then raise exception 'blocked person returned'; end if;
  if exists (select 1 from public.search_people('viewer')) then raise exception 'caller returned'; end if;
  if exists (select 1 from public.search_people('m')) then raise exception 'one-character people search allowed'; end if;
  if (select nickname from public.search_people('clov-frnd')) <> 'mari' then raise exception 'people by code wrong'; end if;
end $$;

reset role;
set role anon;
do $$
begin
  perform public.search_fit_checks('blazer');
  raise exception 'anon could call search_fit_checks';
exception when insufficient_privilege then null;
end $$;
reset role;

\ir ../../rollback/20261206000200_search_functions.sql
\ir ../../rollback/20261206000100_trending_tags.sql
do $$
begin
  if to_regprocedure('public.search_fit_checks(text,text,text,integer,integer)') is not null
     or to_regprocedure('public.trending_tags(integer,integer)') is not null then
    raise exception 'rollback left functions behind';
  end if;
end $$;

select 'ALL PASS';
