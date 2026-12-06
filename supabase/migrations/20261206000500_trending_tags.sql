-- Trending tags for the Search tab's "Trending now" chips.
--
-- Occasions and style tags are one vocabulary in Search, so both count: each
-- post contributes every tag in fit_checks.tags (already lowercased on write)
-- and every comma-separated occasion, once per post.
--
-- SECURITY INVOKER on purpose, like popular_fit_checks: the caller's fit_checks
-- read policy (can_view_audience: creator, or not blocked and public / friend /
-- group member) applies, so a count never includes a post the caller can't see.
-- Group and private posts, and posts whose voting has ended, are left out, matching
-- what Search can open (search_fit_checks).
--
-- Additive. Rollback: supabase/rollback/20261206000500_trending_tags.sql

create or replace function public.trending_tags(
    p_window_days integer default 14,
    p_limit integer default 12
) returns table (tag text, look_count bigint)
language sql
stable
security invoker
set search_path = ''
as $$
    with recent as (
        select f.id, f.tags, f.occasion
          from public.fit_checks f
         where f.status = 'live'
           and f.audience in ('public', 'friends')
           and (f.expires_at is null or f.expires_at > now())
           and f.created_at >= now() - make_interval(days => greatest(1, least(coalesce(p_window_days, 14), 60)))
    ),
    labels as (
        select r.id, lower(btrim(t.value)) as tag
          from recent r, unnest(r.tags) as t(value)
        union
        select r.id, lower(btrim(o.value))
          from recent r, unnest(string_to_array(coalesce(r.occasion, ''), ',')) as o(value)
    )
    select l.tag, count(*)::bigint as look_count
      from labels l
     where l.tag <> ''
     group by l.tag
     order by look_count desc, l.tag
     limit greatest(1, least(coalesce(p_limit, 12), 30));
$$;

revoke all on function public.trending_tags(integer, integer) from public, anon;
grant execute on function public.trending_tags(integer, integer) to authenticated;
