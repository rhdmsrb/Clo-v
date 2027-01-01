-- Covers 20261231000100_account_quotas.sql and its rollback.
-- Run on the 2026-12-06 live snapshot in a disposable cluster (see README.md).
-- Storage rows stand in for uploads; the Storage API itself is not exercised.
-- Expect the last line to read ALL PASS.
\set ON_ERROR_STOP on
set client_min_messages = warning;

-- The storage stub has no timestamps or policies, so add what the live table has.
alter table storage.objects add column if not exists created_at timestamptz default now();
alter table storage.objects enable row level security;
grant insert on storage.objects to authenticated;
create policy "test: own folder" on storage.objects for insert to authenticated
  with check (split_part(name, '/', 1) = auth.uid()::text);

\ir ../../migrations/20261231000100_account_quotas.sql
\ir ../../migrations/20261231000100_account_quotas.sql

insert into auth.users(id) values ('a0000000-0000-4000-8000-000000000001'), ('a0000000-0000-4000-8000-000000000002');
insert into public.profiles(id, nickname, account_code) values
  ('a0000000-0000-4000-8000-000000000001', 'quota_a', 'CLOV-QUOT0001'),
  ('a0000000-0000-4000-8000-000000000002', 'quota_b', 'CLOV-QUOT0002');
insert into public.fit_checks(id, creator_id, audience, status) values
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'public', 'live');

-- True if the signed-in user may add one file to the bucket.
create function pg_temp.can_upload(bucket text, owner_folder text default auth.uid()::text) returns boolean
language plpgsql as $$
begin
  insert into storage.objects(bucket_id, name) values (bucket, owner_folder || '/' || gen_random_uuid() || '.jpg');
  return true;
exception when insufficient_privilege then return false;
end $$;
create function pg_temp.expect(label text, actual boolean, wanted boolean) returns void language plpgsql as $$
begin
  if actual is distinct from wanted then raise exception 'FAIL %: got %, wanted %', label, actual, wanted; end if;
end $$;
-- Adds n files for user A as the database owner, aged by `age`.
create function pg_temp.fill(bucket text, n integer, age interval) returns void language sql as $$
  insert into storage.objects(bucket_id, name, created_at)
  select bucket, 'a0000000-0000-4000-8000-000000000001/' || gen_random_uuid() || '.jpg', now() - age from generate_series(1, n) $$;

-- Daily and total limits for each bucket, one below and at the limit.
do $$
declare r record;
begin
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', false);
  for r in select * from (values ('avatars', 20, 200), ('fit-check-photos', 100, 5000), ('wardrobe-items', 200, 2000)) v(bucket, daily, total) loop
    perform pg_temp.fill(r.bucket, r.daily - 1, '1 hour');
    set local role authenticated;
    perform pg_temp.expect(r.bucket || ' last file of the day', pg_temp.can_upload(r.bucket), true);
    perform pg_temp.expect(r.bucket || ' over the daily limit', pg_temp.can_upload(r.bucket), false);
    reset role;
    update storage.objects set created_at = now() - interval '25 hours' where bucket_id = r.bucket;
    set local role authenticated;
    perform pg_temp.expect(r.bucket || ' allowed again the next day', pg_temp.can_upload(r.bucket), true);
    reset role;
    perform pg_temp.fill(r.bucket, r.total - r.daily - 2, '30 days');
    set local role authenticated;
    perform pg_temp.expect(r.bucket || ' last file in total', pg_temp.can_upload(r.bucket), true);
    perform pg_temp.expect(r.bucket || ' over the total limit', pg_temp.can_upload(r.bucket), false);
    reset role;
  end loop;

  -- A's files don't count against B, and the quota doesn't open anyone else's folder.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', false);
  set local role authenticated;
  perform pg_temp.expect('another account is unaffected', pg_temp.can_upload('avatars'), true);
  perform pg_temp.expect('other folder still refused', pg_temp.can_upload('avatars', 'a0000000-0000-4000-8000-000000000001'), false);
  perform pg_temp.expect('buckets without a quota', pg_temp.can_upload('some-other-bucket'), true);
  reset role;
end $$;

-- Feed events: backdated rows are restamped, 5000 a day pass, the next one fails.
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', false);
set role authenticated;
insert into public.feed_events(user_id, fit_check_id, event, created_at)
select auth.uid(), 'b0000000-0000-4000-8000-000000000001', 'impression', now() - interval '10 days' from generate_series(1, 4999);
insert into public.feed_events(user_id, fit_check_id, event) values (auth.uid(), 'b0000000-0000-4000-8000-000000000001', 'vote');
do $$
begin
  if (select count(*) from public.feed_events where created_at > now() - interval '1 hour') <> 5000 then
    raise exception 'FAIL backdated events were not restamped';
  end if;
  begin
    insert into public.feed_events(user_id, fit_check_id, event) values (auth.uid(), 'b0000000-0000-4000-8000-000000000001', 'vote');
  exception when raise_exception then return;
  end;
  raise exception 'FAIL event 5001 was accepted';
end $$;
reset role;

-- The next day works again; another account and the server were never limited.
update public.feed_events set created_at = now() - interval '25 hours';
set role authenticated;
insert into public.feed_events(user_id, fit_check_id, event) values (auth.uid(), 'b0000000-0000-4000-8000-000000000001', 'vote');
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', false);
insert into public.feed_events(user_id, fit_check_id, event) values (auth.uid(), 'b0000000-0000-4000-8000-000000000001', 'vote');
reset role;
select set_config('request.jwt.claim.sub', '', false);
insert into public.feed_events(user_id, fit_check_id, event, created_at)
select 'a0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001', 'impression', now() from generate_series(1, 5001);

-- Signed-out callers can't use the helper.
do $$ begin
  if has_function_privilege('anon', 'public.storage_upload_allowed(text)', 'execute') then raise exception 'FAIL anon can call the quota helper'; end if;
end $$;

\ir ../../rollback/20261231000100_account_quotas.sql
do $$ begin
  if to_regprocedure('public.storage_upload_allowed(text)') is not null
     or exists (select 1 from pg_policies where policyname = 'account upload quota')
     or exists (select 1 from pg_trigger where tgrelid = 'public.feed_events'::regclass and not tgisinternal) then
    raise exception 'FAIL rollback left something behind';
  end if;
end $$;

select 'ALL PASS';
