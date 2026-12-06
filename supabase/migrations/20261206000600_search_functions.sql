-- Search tab: looks, tags and people.
--
-- All three are SECURITY INVOKER, so the caller's RLS decides what they can see:
-- * fit_checks read policy (can_view_audience): creator, or not blocked and the
--   post is public / for friends and they are friends / in a group they belong to.
--   Group and private posts are also left out explicitly, matching the main feeds.
-- * profiles are readable by every signed-in user already; blocked pairs (either
--   direction) are removed with private.is_blocked_pair, the wrapper RLS uses
--   (20261206000400: the public helper is no longer callable by clients, and the
--   private schema is not exposed through the Data API, so this is no block oracle).
--
-- Needs 20261206000400_hide_block_helpers (the private schema and its wrapper).
--
-- Search terms are LIKE-escaped here, so callers pass plain text.
--
-- Additive. Rollback: supabase/rollback/20261206000600_search_functions.sql

-- Escapes LIKE wildcards so user text matches literally. Internal helper, kept in
-- the private schema so the Data API doesn't list it as an RPC.
create or replace function private.search_like_pattern(p_text text)
returns text
language sql
immutable
set search_path = ''
as $$
    select '%' || replace(replace(replace(left(btrim(coalesce(p_text, '')), 50), '\', '\\'), '%', '\%'), '_', '\_') || '%';
$$;
revoke all on function private.search_like_pattern(text) from public, anon;
grant execute on function private.search_like_pattern(text) to authenticated;

-- 1. Looks: free text over title, caption, occasion and tags, or one exact tag.
--    p_sort: 'popular' (votes + 2 x comments) or 'newest'. Returns ids in order;
--    the app loads the rows with its normal feed query.
create or replace function public.search_fit_checks(
    p_query text default null,
    p_tag text default null,
    p_sort text default 'newest',
    p_limit integer default 30,
    p_offset integer default 0
) returns table (id uuid, score bigint)
language sql
stable
security invoker
set search_path = ''
as $$
    select f.id,
           (f.vote_count + 2 * f.comment_count)::bigint as score
      from public.fit_checks f
     where f.status = 'live'
       and f.audience in ('public', 'friends')
       and (f.expires_at is null or f.expires_at > now())
       and (
             nullif(btrim(coalesce(p_query, '')), '') is null
             or f.vote_prompt ilike private.search_like_pattern(p_query)
             or f.caption ilike private.search_like_pattern(p_query)
             or f.occasion ilike private.search_like_pattern(p_query)
             or exists (select 1 from unnest(f.tags) t where t ilike private.search_like_pattern(p_query))
           )
       and (
             nullif(btrim(coalesce(p_tag, '')), '') is null
             or lower(btrim(p_tag)) = any (f.tags)
             or lower(btrim(p_tag)) in (
                  select lower(btrim(o)) from unnest(string_to_array(coalesce(f.occasion, ''), ',')) o
                )
           )
     order by case when p_sort = 'popular' then f.vote_count + 2 * f.comment_count end desc nulls last,
              f.created_at desc, f.id desc
     limit greatest(1, least(coalesce(p_limit, 30), 50))
     offset greatest(0, least(coalesce(p_offset, 0), 1000));
$$;
revoke all on function public.search_fit_checks(text, text, text, integer, integer) from public, anon;
grant execute on function public.search_fit_checks(text, text, text, integer, integer) to authenticated;

-- 2. Tags: tags and occasions containing the text, with how many visible looks
--    carry each (counted once per post). Prefix matches first, then busiest.
create or replace function public.search_tags(
    p_query text,
    p_limit integer default 20
) returns table (tag text, look_count bigint)
language sql
stable
security invoker
set search_path = ''
as $$
    with visible as (
        select f.id, f.tags, f.occasion
          from public.fit_checks f
         where f.status = 'live'
           and f.audience in ('public', 'friends')
           and (f.expires_at is null or f.expires_at > now())
    ),
    labels as (
        select v.id, lower(btrim(t.value)) as tag
          from visible v, unnest(v.tags) as t(value)
        union
        select v.id, lower(btrim(o.value))
          from visible v, unnest(string_to_array(coalesce(v.occasion, ''), ',')) as o(value)
    )
    select l.tag, count(*)::bigint as look_count
      from labels l
     where l.tag <> ''
       and char_length(btrim(coalesce(p_query, ''))) >= 1
       and l.tag ilike private.search_like_pattern(p_query)
     group by l.tag
     order by starts_with(l.tag, lower(btrim(p_query))) desc,
              look_count desc, l.tag
     limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;
revoke all on function public.search_tags(text, integer) from public, anon;
grant execute on function public.search_tags(text, integer) to authenticated;

-- 3. People: nickname or CLO-V ID containing the text, at least 2 characters,
--    never the caller, never a blocked pair. Same reach as the Friends search,
--    which already reads profiles directly; email and phone lookups stay in the
--    rate-limited find_profiles_by_contact.
create or replace function public.search_people(
    p_query text,
    p_limit integer default 20
) returns table (id uuid, nickname text, account_code text, avatar_url text)
language sql
stable
security invoker
set search_path = ''
as $$
    select p.id, p.nickname, p.account_code, p.avatar_url
      from public.profiles p
     where char_length(btrim(coalesce(p_query, ''))) >= 2
       and p.id <> auth.uid()
       and (p.nickname ilike private.search_like_pattern(p_query)
            or p.account_code ilike private.search_like_pattern(p_query))
       and not private.is_blocked_pair(p.id)
     order by (lower(p.nickname) = lower(btrim(p_query)) or lower(p.account_code) = lower(btrim(p_query))) desc,
              p.nickname nulls last, p.account_code
     limit greatest(1, least(coalesce(p_limit, 20), 20));
$$;
revoke all on function public.search_people(text, integer) from public, anon;
grant execute on function public.search_people(text, integer) to authenticated;
