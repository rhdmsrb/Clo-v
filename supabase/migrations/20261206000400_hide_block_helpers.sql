-- Stop signed-in users from asking the database whether someone blocked them.
-- Before: public.is_blocked_pair(other) and public.can_view_audience(...) were
-- executable by `authenticated`, and PostgREST exposes every executable function
-- in `public` as an RPC, so a client could call them directly as a block oracle.
-- RLS policies run with the caller's privileges, so the policies need *some*
-- callable helper. They now use thin wrappers in a `private` schema, which the
-- Data API does not expose (exposed schemas: public, graphql_public). The public
-- functions keep their logic and stay callable by the SECURITY DEFINER functions
-- that use them (they execute as the owner).
-- Additive: new schema and wrappers; policies and popular_fit_checks repointed.
-- Rollback: supabase/rollback/20261206000400_hide_block_helpers.sql

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated, service_role;

create or replace function private.is_blocked_pair(p_other uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select public.is_blocked_pair(p_other) $$;

create or replace function private.can_view_audience(p_creator uuid, p_audience text, p_group_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select public.can_view_audience(p_creator, p_audience, p_group_id) $$;

revoke all on function private.is_blocked_pair(uuid) from public;
revoke all on function private.can_view_audience(uuid, text, uuid) from public;
grant execute on function private.is_blocked_pair(uuid) to authenticated, service_role;
grant execute on function private.can_view_audience(uuid, text, uuid) to authenticated, service_role;

alter policy "fit_check_comments: read (parent visible)" on public.fit_check_comments
  using ((exists (select 1 from public.fit_checks f where f.id = fit_check_comments.fit_check_id))
         and not private.is_blocked_pair(commenter_id));

alter policy "fit_check_likes: read (parent visible)" on public.fit_check_likes
  using ((exists (select 1 from public.fit_checks f where f.id = fit_check_likes.fit_check_id))
         and (user_id = (select auth.uid()) or not private.is_blocked_pair(user_id)));

alter policy "profile_follows: insert self" on public.profile_follows
  with check (follower_id = auth.uid() and not private.is_blocked_pair(following_id));

alter policy "fit_checks: read (published audience or owner)" on public.fit_checks
  using (creator_id = auth.uid()
         or (status <> 'draft' and private.can_view_audience(creator_id, audience, group_id)));

-- Security invoker, so it needs the callable wrapper too.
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
       and not private.is_blocked_pair(f.creator_id)
     order by score desc, f.created_at desc, f.id
     limit greatest(1, least(coalesce(p_limit, 20), 50))
     offset greatest(0, least(coalesce(p_offset, 0), 1000));
$$;

revoke execute on function public.is_blocked_pair(uuid) from public, anon, authenticated;
revoke execute on function public.can_view_audience(uuid, text, uuid) from public, anon, authenticated;
