-- Rollback for 20261206000200_friend_request_rate_limit.sql
-- Restores the previous send_friend_request, which has no rate limit.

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
  insert into public.friend_requests (requester_id, addressee_id)
  values (auth.uid(), p_addressee_id) returning * into r;
  insert into public.notifications (recipient_id, actor_id, type)
  values (p_addressee_id, auth.uid(), 'friend_request');
  return r;
end;
$$;
