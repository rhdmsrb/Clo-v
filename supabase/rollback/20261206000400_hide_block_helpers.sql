-- Rollback for 20261206000400_hide_block_helpers.sql
-- Restores direct calls to the public helpers (and with them the block oracle).

grant execute on function public.is_blocked_pair(uuid) to authenticated;
grant execute on function public.can_view_audience(uuid, text, uuid) to authenticated;

alter policy "fit_check_comments: read (parent visible)" on public.fit_check_comments
  using ((exists (select 1 from public.fit_checks f where f.id = fit_check_comments.fit_check_id))
         and not public.is_blocked_pair(commenter_id));

alter policy "fit_check_likes: read (parent visible)" on public.fit_check_likes
  using ((exists (select 1 from public.fit_checks f where f.id = fit_check_likes.fit_check_id))
         and (user_id = (select auth.uid()) or not public.is_blocked_pair(user_id)));

alter policy "profile_follows: insert self" on public.profile_follows
  with check (follower_id = auth.uid() and not public.is_blocked_pair(following_id));

alter policy "fit_checks: read (published audience or owner)" on public.fit_checks
  using (creator_id = auth.uid()
         or (status <> 'draft' and public.can_view_audience(creator_id, audience, group_id)));

create or replace function public.popular_fit_checks(p_limit integer default 20, p_offset integer default 0, p_window_days integer default 7)
returns table(id uuid, score bigint)
language sql
stable
set search_path = ''
as $$
    select f.id,
           (f.vote_count + 2 * f.comment_count)::bigint as score
      from public.fit_checks f
     where f.is_public = true
       and f.status = 'live'
       and (f.expires_at is null or f.expires_at > now())
       and f.created_at >= now() - make_interval(days => greatest(1, least(coalesce(p_window_days, 7), 30)))
       and not public.is_blocked_pair(f.creator_id)
     order by score desc, f.created_at desc, f.id
     limit greatest(1, least(coalesce(p_limit, 20), 50))
     offset greatest(0, least(coalesce(p_offset, 0), 1000));
$$;

drop function if exists private.is_blocked_pair(uuid);
drop function if exists private.can_view_audience(uuid, text, uuid);
drop schema if exists private;
