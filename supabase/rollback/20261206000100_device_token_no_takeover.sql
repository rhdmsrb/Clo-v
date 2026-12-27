-- Rollback for 20261206000100_device_token_no_takeover.sql
-- Restores the previous register_device_token, which reassigns any token to the caller.

create or replace function public.register_device_token(p_token text, p_platform text default 'ios')
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

  insert into public.device_tokens (token, user_id, platform, updated_at)
  values (p_token, auth.uid(), 'ios', now())
  on conflict (token) do update
    set user_id = excluded.user_id,
        platform = excluded.platform,
        updated_at = now();
end;
$$;
