-- Batch vote tallies for a feed page: one call instead of one get_live_vote_tally per card.
--
-- Returns per-photo totals for each requested post the caller may see results for, by the
-- same rules as get_live_vote_tally and get_fit_check_results combined: the post is not a
-- draft, the caller can view its audience (can_view_audience: creator, or not blocked and
-- public / friends / group member), and the caller is the creator, has voted on it, or
-- voting has ended. Anyone else gets no rows for that post, so a batch can never reveal a
-- live result the single-post RPC would hide. Posts with no votes return no rows.
-- KEEP IN SYNC with get_live_vote_tally / get_fit_check_results (20261108000100).
--
-- At most 50 ids are read (a feed page is 24); extra ids are ignored.
-- Additive: no table, policy or existing function changes. Old app builds never call it.
-- Rollback: supabase/rollback/20261206000400_get_vote_tallies.sql

create or replace function public.get_vote_tallies(p_fit_check_ids uuid[])
returns table (fit_check_id uuid, photo_id uuid, vote_count integer, is_mine boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select v.fit_check_id, v.photo_id, count(*)::integer, bool_or(v.voter_id = auth.uid())
    from public.fit_check_votes v
    join public.fit_checks f on f.id = v.fit_check_id
   where v.fit_check_id = any(p_fit_check_ids[1:50])
     and auth.uid() is not null
     and f.status <> 'draft'
     and public.can_view_audience(f.creator_id, f.audience, f.group_id)
     and (
       f.creator_id = auth.uid()
       or f.status <> 'live'
       or f.expires_at <= now()
       or exists (select 1 from public.fit_check_votes mine
                   where mine.fit_check_id = v.fit_check_id and mine.voter_id = auth.uid())
     )
   group by v.fit_check_id, v.photo_id;
$$;

revoke all on function public.get_vote_tallies(uuid[]) from public, anon;
grant execute on function public.get_vote_tallies(uuid[]) to authenticated;
