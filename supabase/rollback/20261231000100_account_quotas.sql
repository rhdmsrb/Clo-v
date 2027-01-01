-- Rollback for 20261231000100_account_quotas.sql
-- Removes the limits. No stored files or events are affected.

drop trigger if exists feed_events_daily_limit on public.feed_events;
drop trigger if exists feed_events_stamp_created_at on public.feed_events;
drop function if exists public.feed_events_enforce_daily_limit();
drop function if exists public.feed_events_stamp_created_at();
drop policy if exists "account upload quota" on storage.objects;
drop function if exists public.storage_upload_allowed(text);
