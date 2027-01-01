-- Per-account limits on uploads and feed events, so one account can't fill
-- Storage or feed_events without bound. Per-file size was already capped.
--
-- Files, per account (daily = files created in the last 24 hours that still exist):
--   avatars            20 a day,   200 in total
--   fit-check-photos  100 a day,  5000 in total
--   wardrobe-items    200 a day,  2000 in total
-- feed_events: 5000 a day. The feed only reads each user's latest 500.
--
-- Additive: no existing row, file or policy is changed or removed. Accounts
-- already over a limit keep everything and only can't add more.
-- The service role bypasses RLS and has no auth.uid(), so seeding scripts and
-- Edge Functions are not limited.
-- Rollback: supabase/rollback/20261231000100_account_quotas.sql

create or replace function public.storage_upload_allowed(p_bucket_id text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid text := auth.uid()::text;
  v_daily_limit integer;
  v_total_limit integer;
  v_daily bigint;
  v_total bigint;
begin
  if v_uid is null then return false; end if;
  case p_bucket_id
    when 'avatars' then v_daily_limit := 20; v_total_limit := 200;
    when 'fit-check-photos' then v_daily_limit := 100; v_total_limit := 5000;
    when 'wardrobe-items' then v_daily_limit := 200; v_total_limit := 2000;
    else return true; -- other buckets keep only their own policies
  end case;
  select count(*), count(*) filter (where o.created_at > now() - interval '24 hours')
    into v_total, v_daily
    from storage.objects o
   where o.bucket_id = p_bucket_id and o.name like v_uid || '/%';
  return v_daily < v_daily_limit and v_total < v_total_limit;
end;
$$;

revoke all on function public.storage_upload_allowed(text) from public, anon;
grant execute on function public.storage_upload_allowed(text) to authenticated;

-- Restrictive: applies on top of the owner-folder policies and can't grant access.
-- Uploads running at the same moment can pass the check together, so an account
-- may end up slightly over a limit.
drop policy if exists "account upload quota" on storage.objects;
create policy "account upload quota" on storage.objects
  as restrictive for insert to authenticated
  with check (public.storage_upload_allowed(bucket_id));

-- Clients can send created_at themselves, which would let them backdate rows
-- past the daily limit, so the server sets it for signed-in users.
create or replace function public.feed_events_stamp_created_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() is not null then new.created_at := now(); end if;
  return new;
end;
$$;

-- Runs once per request, so a batch of impressions costs one check.
create or replace function public.feed_events_enforce_daily_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then return null; end if;
  -- Serialize this caller's inserts so concurrent calls can't slip past the limit.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text, 62));
  if exists (
    select 1 from public.feed_events
     where user_id = auth.uid() and created_at > now() - interval '24 hours'
    offset 5000
  ) then
    raise exception 'Too much feed activity. Please try again later.' using errcode = 'P0001';
  end if;
  return null;
end;
$$;

revoke all on function public.feed_events_stamp_created_at() from public, anon, authenticated;
revoke all on function public.feed_events_enforce_daily_limit() from public, anon, authenticated;

drop trigger if exists feed_events_stamp_created_at on public.feed_events;
create trigger feed_events_stamp_created_at before insert on public.feed_events
  for each row execute function public.feed_events_stamp_created_at();
drop trigger if exists feed_events_daily_limit on public.feed_events;
create trigger feed_events_daily_limit after insert on public.feed_events
  for each statement execute function public.feed_events_enforce_daily_limit();
