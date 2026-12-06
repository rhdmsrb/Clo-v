-- Stop one account from taking over another account's push token.
-- Before: register_device_token reassigned any existing token to the caller, so
-- anyone who learned a victim's APNs token could redirect that device's pushes.
-- Now a token owned by another account moves only once that row has gone stale
-- (not refreshed for 30 days). The app deletes its token row on sign-out
-- (API.unregisterDeviceToken), so switching accounts on one device still works;
-- the stale rule covers a sign-out whose delete never reached the server.
-- Additive (function body only; signature and grants unchanged).
-- Rollback: supabase/rollback/20261206000100_device_token_no_takeover.sql

create or replace function public.register_device_token(p_token text, p_platform text default 'ios')
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner uuid;
  v_updated_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  if p_token is null or char_length(p_token) not between 1 and 512 then
    raise exception 'invalid device token' using errcode = '22023';
  end if;
  if coalesce(p_platform, 'ios') <> 'ios' then
    raise exception 'invalid platform' using errcode = '22023';
  end if;

  select user_id, updated_at into v_owner, v_updated_at
    from public.device_tokens
   where token = p_token
   for update;

  if v_owner is not null and v_owner <> auth.uid()
     and v_updated_at > now() - interval '30 days' then
    raise exception 'This device is registered to another account' using errcode = '42501';
  end if;

  insert into public.device_tokens (token, user_id, platform, updated_at)
  values (p_token, auth.uid(), 'ios', now())
  on conflict (token) do update
    set user_id = excluded.user_id,
        platform = excluded.platform,
        updated_at = now();
end;
$$;
