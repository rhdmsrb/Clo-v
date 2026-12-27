-- Rate-limit friend requests so send/cancel loops can't flood someone's notifications.
-- Before: every send after a cancel inserted a new request and a new notification,
-- with no limit (30 loops = 30 notifications).
-- Limits on new requests only (the auto-accept path is unchanged):
--   * at most 3 requests to the same person per 24 hours
--   * at most 30 requests in total per hour
-- Cancelled and declined requests stay in friend_requests, so they still count.
-- Additive (function body only; signature and grants unchanged).
-- Rollback: supabase/rollback/20261206000200_friend_request_rate_limit.sql

create or replace function public.send_friend_request(p_addressee_id uuid)
returns public.friend_requests
language plpgsql
security definer
set search_path = ''
as $$
declare r public.friend_requests;
begin
  if auth.uid() is null or p_addressee_id is null or p_addressee_id = auth.uid() then
    raise exception 'Invalid friend request' using errcode = '22023';
  end if;
  if not exists (select 1 from public.profiles where id = p_addressee_id) then
    raise exception 'User not found' using errcode = 'P0002';
  end if;
  if exists (
    select 1 from public.blocked_users
     where (blocker_id = auth.uid() and blocked_id = p_addressee_id)
        or (blocker_id = p_addressee_id and blocked_id = auth.uid())
  ) then
    raise exception 'This user is unavailable' using errcode = '42501';
  end if;
  if exists (
    select 1 from public.friendships
     where user_low = least(auth.uid(), p_addressee_id)
       and user_high = greatest(auth.uid(), p_addressee_id)
  ) then
    raise exception 'You are already friends' using errcode = '23505';
  end if;
  select * into r from public.friend_requests
   where requester_id = auth.uid() and addressee_id = p_addressee_id and status = 'pending';
  if r.id is not null then return r; end if;
  select * into r from public.friend_requests
   where requester_id = p_addressee_id and addressee_id = auth.uid() and status = 'pending';
  if r.id is not null then
    update public.friend_requests set status = 'accepted', responded_at = now() where id = r.id;
    insert into public.friendships
    values (least(auth.uid(), p_addressee_id), greatest(auth.uid(), p_addressee_id), now())
    on conflict do nothing;
    insert into public.notifications (recipient_id, actor_id, type)
    values (r.requester_id, auth.uid(), 'friend_accepted');
    return r;
  end if;

  -- Serialize this caller's sends so concurrent calls can't slip past the limits.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text, 61));
  if (select count(*) from public.friend_requests
       where requester_id = auth.uid() and addressee_id = p_addressee_id
         and created_at > now() - interval '24 hours') >= 3 then
    raise exception 'You''ve sent this person several requests today. Please try again tomorrow.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.friend_requests
       where requester_id = auth.uid()
         and created_at > now() - interval '1 hour') >= 30 then
    raise exception 'Too many friend requests. Please try again later.' using errcode = 'P0001';
  end if;

  insert into public.friend_requests (requester_id, addressee_id)
  values (auth.uid(), p_addressee_id) returning * into r;
  insert into public.notifications (recipient_id, actor_id, type)
  values (p_addressee_id, auth.uid(), 'friend_request');
  return r;
end;
$$;
