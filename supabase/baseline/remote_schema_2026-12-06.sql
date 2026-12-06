


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE EXTENSION IF NOT EXISTS "pg_cron" WITH SCHEMA "pg_catalog";






COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE OR REPLACE FUNCTION "public"."block_user"("p_blocked_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if auth.uid() is null or p_blocked_id is null or p_blocked_id = auth.uid() then
    raise exception 'Invalid user' using errcode = '22023';
  end if;
  insert into public.blocked_users(blocker_id, blocked_id)
    values (auth.uid(), p_blocked_id) on conflict do nothing;
  delete from public.friend_requests
    where (requester_id = auth.uid() and addressee_id = p_blocked_id)
       or (requester_id = p_blocked_id and addressee_id = auth.uid());
  delete from public.friendships
    where user_low = least(auth.uid(), p_blocked_id)
      and user_high = greatest(auth.uid(), p_blocked_id);
  delete from public.profile_follows
    where (follower_id = auth.uid() and following_id = p_blocked_id)
       or (follower_id = p_blocked_id and following_id = auth.uid());
end;
$$;


ALTER FUNCTION "public"."block_user"("p_blocked_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."bump_comment_count"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if tg_op = 'INSERT' then
    update public.fit_checks set comment_count = comment_count + 1 where id = new.fit_check_id;
    return new;
  elsif tg_op = 'DELETE' then
    update public.fit_checks set comment_count = comment_count - 1 where id = old.fit_check_id;
    return old;
  end if;
  return null;
end;
$$;


ALTER FUNCTION "public"."bump_comment_count"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."bump_like_count"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if tg_op = 'INSERT' then
    update public.fit_checks set like_count = like_count + 1 where id = new.fit_check_id;
    return new;
  elsif tg_op = 'DELETE' then
    -- Parent cascade deletes the post first, so this may match no row.
    update public.fit_checks set like_count = greatest(like_count - 1, 0) where id = old.fit_check_id;
    return old;
  end if;
  return null;
end;
$$;


ALTER FUNCTION "public"."bump_like_count"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."bump_vote_count"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if tg_op = 'INSERT' then
    update public.fit_checks set vote_count = vote_count + 1 where id = new.fit_check_id;
    return new;
  elsif tg_op = 'DELETE' then
    update public.fit_checks set vote_count = vote_count - 1 where id = old.fit_check_id;
    return old;
  end if;
  return null;
end;
$$;


ALTER FUNCTION "public"."bump_vote_count"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."can_view_audience"("p_creator" "uuid", "p_audience" "text", "p_group_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select auth.uid() is not null and (
    p_creator = auth.uid()
    or (
      not public.is_blocked_pair(p_creator)
      and (
        p_audience = 'public'
        or (p_audience = 'group' and p_group_id is not null and public.is_group_member(p_group_id))
        or (p_audience = 'friends' and public.is_friend_of(p_creator))
      )
    )
  );
$$;


ALTER FUNCTION "public"."can_view_audience"("p_creator" "uuid", "p_audience" "text", "p_group_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cancel_friend_request"("p_request_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.friend_requests
     set status = 'cancelled', responded_at = now()
   where id = p_request_id and requester_id = auth.uid() and status = 'pending';
end;
$$;


ALTER FUNCTION "public"."cancel_friend_request"("p_request_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."claim_fit_check_drafts_for_cleanup_v1"("p_id" "uuid" DEFAULT NULL::"uuid") RETURNS TABLE("id" "uuid")
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    with candidates as (
        select f.id
        from public.fit_checks f
        where f.creator_id = (select auth.uid()) and f.status = 'draft'
          and (
              (p_id is not null and f.id = p_id)
              or (p_id is null and (f.draft_cleanup_claimed or f.created_at <= now() - interval '1 hour'))
          )
        order by f.created_at, f.id
        limit 20
        for update skip locked
    )
    update public.fit_checks f
    set draft_cleanup_claimed = true
    from candidates c
    where f.id = c.id
    returning f.id;
$$;


ALTER FUNCTION "public"."claim_fit_check_drafts_for_cleanup_v1"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_fit_check_draft"("p_id" "uuid", "p_caption" "text" DEFAULT NULL::"text", "p_group_id" "uuid" DEFAULT NULL::"uuid", "p_occasion" "text" DEFAULT NULL::"text", "p_tags" "text"[] DEFAULT NULL::"text"[], "p_vote_prompt" "text" DEFAULT NULL::"text", "p_audience" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  f public.fit_checks;
  v_tags text[];
  v_prompt text := nullif(btrim(p_vote_prompt), '');
  v_audience text := coalesce(p_audience, case when p_group_id is not null then 'group' else 'public' end);
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if v_audience not in ('public', 'friends', 'group', 'private')
     or (v_audience = 'group') <> (p_group_id is not null) then
    raise exception 'Invalid audience' using errcode='22023';
  end if;
  if p_group_id is not null and not public.is_group_member(p_group_id) then
    raise exception 'Group membership required' using errcode='42501';
  end if;
  if char_length(v_prompt) > 120 then raise exception 'Title too long' using errcode='22023'; end if;

  select coalesce(array_agg(t order by first_pos), '{}'::text[]) into v_tags
    from (
      select lower(btrim(x)) as t, min(ord) as first_pos
        from unnest(coalesce(p_tags, '{}'::text[])) with ordinality as u(x, ord)
       where btrim(x) <> ''
       group by lower(btrim(x))
    ) s;
  if cardinality(v_tags) > 8 or exists (select 1 from unnest(v_tags) t where char_length(t) > 30) then
    raise exception 'Invalid tags' using errcode='22023';
  end if;

  insert into public.fit_checks(id,creator_id,caption,occasion,tags,vote_prompt,status,audience,group_id)
  values(p_id,auth.uid(),nullif(btrim(p_caption),''),nullif(btrim(p_occasion),''),v_tags,v_prompt,'draft',v_audience,p_group_id)
  on conflict(id) do nothing;

  select * into f from public.fit_checks where id = p_id for update;
  if f.creator_id is distinct from auth.uid() or f.status <> 'draft'
     or f.group_id is distinct from p_group_id
     or f.audience is distinct from v_audience
     or f.caption is distinct from nullif(btrim(p_caption),'')
     or f.occasion is distinct from nullif(btrim(p_occasion),'')
     or f.tags is distinct from v_tags
     or f.vote_prompt is distinct from v_prompt then
    raise exception 'Draft request conflicts with an existing post' using errcode='22023';
  end if;
  return f.id;
end; $$;


ALTER FUNCTION "public"."create_fit_check_draft"("p_id" "uuid", "p_caption" "text", "p_group_id" "uuid", "p_occasion" "text", "p_tags" "text"[], "p_vote_prompt" "text", "p_audience" "text") OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."groups" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "creator_id" "uuid" NOT NULL,
    "invite_code" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."groups" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_group_with_owner"("p_name" "text", "p_code" "text") RETURNS SETOF "public"."groups"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $_$
declare g public.groups;
begin
if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
if char_length(btrim(p_name)) not between 2 and 40 or p_name is null then raise exception 'Group name must be 2-40 characters' using errcode = '22023'; end if;
if p_code is null or p_code !~ '^[A-Z0-9]{6}$' then raise exception 'Invalid invite code' using errcode = '22023'; end if;
insert into public.groups(name, creator_id, invite_code) values (btrim(p_name), auth.uid(), p_code) returning * into g;
insert into public.group_members(group_id, profile_id) values (g.id, auth.uid()); return next g;
end; $_$;


ALTER FUNCTION "public"."create_group_with_owner"("p_name" "text", "p_code" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_my_account"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;

  -- Deleting storage.objects with SQL only removes metadata, not the files.
  -- Reject an incomplete client cleanup so the account can safely retry.
  if exists (
    select 1 from storage.objects
    where bucket_id in ('avatars', 'fit-check-photos', 'wardrobe-items')
      and name like v_user_id::text || '/%'
  ) then
    raise exception 'Account photos must be removed first' using errcode = '23514';
  end if;

  -- The explicit profile delete repairs the old function even for a database
  -- where the FK has not yet been validated. Dependent app rows cascade.
  delete from public.profiles where id = v_user_id;
  delete from auth.users where id = v_user_id;
end;
$$;


ALTER FUNCTION "public"."delete_my_account"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."device_tokens_enforce_cap"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(new.user_id::text, 0)
  );
  delete from public.device_tokens
   where token in (
     select token from public.device_tokens
      where user_id = new.user_id and token <> new.token
      order by updated_at desc, token offset 19
   );
  return new;
end;
$$;


ALTER FUNCTION "public"."device_tokens_enforce_cap"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."fetch_feed_page"("p_group_id" "uuid" DEFAULT NULL::"uuid", "p_sort" "text" DEFAULT 'newest'::"text", "p_offset" integer DEFAULT 0, "p_limit" integer DEFAULT 12) RETURNS SETOF "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_sort is null or p_sort not in ('newest','votes') or p_offset is null or p_offset<0 or p_offset>10000 or p_limit is null or p_limit not between 1 and 24 then raise exception 'Invalid feed page' using errcode='22023'; end if;
 return query
 with page as materialized (
 select f.* from public.fit_checks f
 where f.status='live' and (f.expires_at is null or f.expires_at>now())
 and ((p_group_id is null and f.is_public) or (p_group_id is not null and f.group_id=p_group_id))
 order by case when p_sort='votes' then f.vote_count end desc, f.created_at desc,f.id desc
 limit p_limit offset p_offset)
 select jsonb_build_object(
 'id',f.id,'creator_id',f.creator_id,'caption',f.caption,'created_at',f.created_at,'expires_at',f.expires_at,
 'vote_count',f.vote_count,'comment_count',f.comment_count,
 'my_vote',(select v.photo_id from public.fit_check_votes v where v.fit_check_id=f.id and v.voter_id=auth.uid()),
 'photo_vote_counts',coalesce((select jsonb_agg(jsonb_build_object('photo_id',v.photo_id,'count',v.n)) from
 (select photo_id,count(*) as n from public.fit_check_votes where fit_check_id=f.id group by photo_id) v),'[]'::jsonb),
 'fit_check_photos',coalesce((select jsonb_agg(to_jsonb(p) order by p.position) from public.fit_check_photos p where p.fit_check_id=f.id),'[]'::jsonb),
 'profiles',(select jsonb_build_object('nickname',p.nickname,'avatar_url',p.avatar_url) from public.profiles p where p.id=f.creator_id))
 from page f
 order by case when p_sort='votes' then f.vote_count end desc,f.created_at desc,f.id desc;
end; $$;


ALTER FUNCTION "public"."fetch_feed_page"("p_group_id" "uuid", "p_sort" "text", "p_offset" integer, "p_limit" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."find_profiles_by_contact"("p_contact" "text") RETURNS TABLE("id" "uuid", "nickname" "text", "account_code" "text", "avatar_url" "text")
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  caller uuid := auth.uid();
  needle text := lower(trim(coalesce(p_contact, '')));
  digits text := regexp_replace(needle, '[^0-9]', '', 'g');
begin
  if caller is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if needle = '' then return; end if;
  if length(needle) > 254 then
    raise exception 'Invalid contact' using errcode = '22023';
  end if;

  -- Serialize concurrent calls for this caller before checking the budget.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(caller::text, 33));
  delete from public.contact_lookup_attempts
    where user_id = caller and searched_at < now() - interval '10 minutes';
  if (select count(*) from public.contact_lookup_attempts
      where user_id = caller and searched_at >= now() - interval '10 minutes') >= 20 then
    raise exception 'Too many contact searches. Please try again later.' using errcode = 'P0001';
  end if;
  insert into public.contact_lookup_attempts(user_id) values (caller);

  return query
  select p.id, p.nickname, p.account_code, p.avatar_url
  from auth.users u
  join public.profiles p on p.id = u.id
  where p.id <> caller
    and ((needle like '%@%' and lower(u.email) = needle)
      or (needle not like '%@%' and length(digits) >= 7
          and regexp_replace(coalesce(u.phone, ''), '[^0-9]', '', 'g') = digits));
end;
$$;


ALTER FUNCTION "public"."find_profiles_by_contact"("p_contact" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_fit_check_results"("p_fit_check_id" "uuid") RETURNS TABLE("photo_id" "uuid", "vote_count" integer, "is_mine" boolean)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select v.photo_id, count(*)::integer, bool_or(v.voter_id = auth.uid())
    from public.fit_check_votes v
    join public.fit_checks f on f.id = v.fit_check_id
   where v.fit_check_id = p_fit_check_id
     and auth.uid() is not null
     and f.status <> 'draft'
     and (f.status <> 'live' or f.expires_at <= now())
     and public.can_view_audience(f.creator_id, f.audience, f.group_id)
   group by v.photo_id;
$$;


ALTER FUNCTION "public"."get_fit_check_results"("p_fit_check_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_live_vote_tally"("p_fit_check_id" "uuid") RETURNS TABLE("photo_id" "uuid", "vote_count" integer, "is_mine" boolean)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select v.photo_id, count(*)::integer, bool_or(v.voter_id = auth.uid())
    from public.fit_check_votes v
    join public.fit_checks f on f.id = v.fit_check_id
   where v.fit_check_id = p_fit_check_id
     and auth.uid() is not null
     and f.status <> 'draft'
     and public.can_view_audience(f.creator_id, f.audience, f.group_id)
     and (
       f.creator_id = auth.uid()
       or exists (select 1 from public.fit_check_votes mine
                   where mine.fit_check_id = p_fit_check_id and mine.voter_id = auth.uid())
     )
   group by v.photo_id;
$$;


ALTER FUNCTION "public"."get_live_vote_tally"("p_fit_check_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_mutual_friend_counts"("p_user_ids" "uuid"[]) RETURNS TABLE("user_id" "uuid", "mutual_count" bigint)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
#variable_conflict use_column
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if cardinality(coalesce(p_user_ids, '{}'::uuid[])) > 100 then
    raise exception 'Too many users requested' using errcode = '22023';
  end if;
  return query
  with mine as (
    select f.user_high as friend_id from public.friendships f where f.user_low = auth.uid()
    union all
    select f.user_low from public.friendships f where f.user_high = auth.uid()
  ),
  cand as (
    select distinct c.id from unnest(coalesce(p_user_ids, '{}'::uuid[])) as c(id)
     where c.id <> auth.uid() and not public.is_blocked_pair(c.id)
  ),
  edges as (
    select cand.id as uid, f.user_high as other from cand join public.friendships f on f.user_low = cand.id
    union all
    select cand.id, f.user_low from cand join public.friendships f on f.user_high = cand.id
  )
  select e.uid, count(*)::bigint
    from edges e join mine m on m.friend_id = e.other
   group by e.uid;
end;
$$;


ALTER FUNCTION "public"."get_mutual_friend_counts"("p_user_ids" "uuid"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."group_card_previews_v1"("p_group_ids" "uuid"[]) RETURNS TABLE("group_id" "uuid", "member_count" bigint, "live_count" bigint, "members" "jsonb", "photo_paths" "jsonb")
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
    select mine.group_id,
        (select count(*) from public.group_members m where m.group_id = mine.group_id),
        (select count(*) from public.fit_checks f
         where f.group_id = mine.group_id and f.status = 'live'
           and (f.expires_at is null or f.expires_at > now())),
        coalesce((
            select jsonb_agg(jsonb_build_object('profile_id', m.profile_id, 'profiles',
                jsonb_build_object('nickname', a.nickname, 'avatar_url', a.avatar_url))
                order by m.profile_id)
            from (
                select gm.profile_id from public.group_members gm
                where gm.group_id = mine.group_id order by gm.profile_id limit 4
            ) m
            left join public.profiles a on a.id = m.profile_id
        ), '[]'::jsonb),
        coalesce((
            select jsonb_agg(ph.image_url order by f.created_at desc, f.id desc)
            from (
                select fc.id, fc.created_at from public.fit_checks fc
                where fc.group_id = mine.group_id and fc.status = 'live'
                  and (fc.expires_at is null or fc.expires_at > now())
                order by fc.created_at desc, fc.id desc limit 3
            ) f
            cross join lateral (
                select p.image_url from public.fit_check_photos p
                where p.fit_check_id = f.id order by p.position, p.id limit 1
            ) ph
        ), '[]'::jsonb)
    from public.group_members mine
    where mine.profile_id = (select auth.uid())
      and mine.group_id = any(p_group_ids)
    order by mine.group_id
    limit 32;
$$;


ALTER FUNCTION "public"."group_card_previews_v1"("p_group_ids" "uuid"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."home_feed_page_v1"("p_limit" integer, "p_before_created_at" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_before_id" "uuid" DEFAULT NULL::"uuid") RETURNS SETOF "jsonb"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
    with page as materialized (
        select f.*
        from public.fit_checks f
        where f.status = 'live'
          and f.audience in ('public', 'friends')
          and (f.audience = 'public' or f.creator_id <> (select auth.uid()))
          and (f.expires_at is null or f.expires_at > now())
          and (f.created_at, f.id) < (
              coalesce(p_before_created_at, 'infinity'::timestamptz),
              coalesce(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)
          )
        order by f.created_at desc, f.id desc
        limit least(greatest(coalesce(p_limit, 24), 1), 50)
    ),
    recent_events as materialized (
        select e.fit_check_id, e.event
        from public.feed_events e
        where e.user_id = (select auth.uid())
        order by e.created_at desc, e.id desc
        limit 500
    ),
    scores as (
        select e.fit_check_id, sum(case e.event
            when 'impression' then -1 when 'open_detail' then 3 when 'vote' then 6
            when 'save' then 4 when 'share' then 5 when 'follow' then 2
            when 'unfollow' then -2 when 'not_interested' then -8 else 0 end) as score
        from recent_events e join page p on p.id = e.fit_check_id
        group by e.fit_check_id
    )
    select jsonb_build_object(
        'cursor_created_at', to_char(p.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'viewer_follows', exists (
            select 1 from public.profile_follows f
            where f.follower_id = (select auth.uid()) and f.following_id = p.creator_id
        ),
        'viewer_liked', exists (
            select 1 from public.fit_check_likes l
            where l.fit_check_id = p.id and l.user_id = (select auth.uid())
        ),
        'signal_score', coalesce(s.score, 0),
        'item', jsonb_build_object(
            'id', p.id, 'creator_id', p.creator_id, 'caption', p.caption,
            'occasion', p.occasion, 'audience', p.audience, 'is_public', p.is_public,
            'vote_prompt', p.vote_prompt, 'tags', p.tags, 'like_count', p.like_count,
            'vote_count', p.vote_count, 'created_at', p.created_at, 'expires_at', p.expires_at,
            'visible_comment_count', (
                select count(*) from public.fit_check_comments c where c.fit_check_id = p.id
            ),
            'profiles', (
                select jsonb_build_object('nickname', a.nickname, 'avatar_url', a.avatar_url, 'account_code', a.account_code)
                from public.profiles a where a.id = p.creator_id
            ),
            'fit_check_photos', coalesce((
                select jsonb_agg(jsonb_build_object(
                    'id', ph.id, 'fit_check_id', ph.fit_check_id, 'image_url', ph.image_url,
                    'position', ph.position, 'description', ph.description, 'tags', ph.tags
                ) order by ph.position, ph.id)
                from public.fit_check_photos ph where ph.fit_check_id = p.id
            ), '[]'::jsonb),
            'fit_check_votes', coalesce((
                select jsonb_agg(jsonb_build_object('photo_id', v.photo_id, 'voter_id', v.voter_id))
                from public.fit_check_votes v
                where v.fit_check_id = p.id and v.voter_id = (select auth.uid())
            ), '[]'::jsonb)
        )
    )
    from page p
    left join scores s on s.fit_check_id = p.id
    order by p.created_at desc, p.id desc;
$$;


ALTER FUNCTION "public"."home_feed_page_v1"("p_limit" integer, "p_before_created_at" timestamp with time zone, "p_before_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_blocked_pair"("p_other" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (
    select 1 from public.blocked_users b
    where (b.blocker_id = auth.uid() and b.blocked_id = p_other)
       or (b.blocker_id = p_other and b.blocked_id = auth.uid())
  );
$$;


ALTER FUNCTION "public"."is_blocked_pair"("p_other" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_friend_of"("p_other" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select auth.uid() is not null and p_other is not null and exists (
    select 1 from public.friendships f
     where f.user_low = least(auth.uid(), p_other)
       and f.user_high = greatest(auth.uid(), p_other));
$$;


ALTER FUNCTION "public"."is_friend_of"("p_other" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_group_member"("gid" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (
    select 1 from public.group_members
     where group_id = gid and profile_id = auth.uid()
  );
$$;


ALTER FUNCTION "public"."is_group_member"("gid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."join_group_by_code"("p_code" "text") RETURNS SETOF "public"."groups"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare g public.groups;
begin
if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,16));
if (select count(*) from public.group_join_attempts where profile_id = auth.uid() and attempted_at > now() - interval '10 minutes') >= 20 then raise exception 'Too many invite code attempts — try again later.' using errcode = 'P0001'; end if;
insert into public.group_join_attempts(profile_id) values (auth.uid());
select * into g from public.groups where invite_code = upper(regexp_replace(coalesce(p_code,''), '\s', '', 'g'));
if g.id is null then return; end if;
insert into public.group_members(group_id,profile_id) values (g.id,auth.uid()) on conflict (group_id,profile_id) do nothing; return next g;
end; $$;


ALTER FUNCTION "public"."join_group_by_code"("p_code" "text") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."wardrobe_items" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "image_url" "text" NOT NULL,
    "name" "text",
    "category" "text" NOT NULL,
    "subcategory" "text",
    "color" "text",
    "season" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "brand" "text",
    "wear_frequency" "text",
    "tags" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "wear_count" integer DEFAULT 0 NOT NULL,
    "last_worn_at" timestamp with time zone,
    "price" numeric(10,2),
    CONSTRAINT "wardrobe_items_category_check" CHECK (("category" = ANY (ARRAY['top'::"text", 'bottom'::"text", 'dress'::"text", 'outerwear'::"text", 'shoes'::"text", 'accessory'::"text", 'set'::"text", 'other'::"text"]))),
    CONSTRAINT "wardrobe_items_price_non_negative" CHECK ((("price" IS NULL) OR ("price" >= (0)::numeric))),
    CONSTRAINT "wardrobe_items_season_check" CHECK ((("season" IS NULL) OR ("season" = ANY (ARRAY['spring'::"text", 'summer'::"text", 'fall'::"text", 'winter'::"text", 'all'::"text"])))),
    CONSTRAINT "wardrobe_items_wear_frequency_check" CHECK ((("wear_frequency" IS NULL) OR ("wear_frequency" = ANY (ARRAY['rarely'::"text", 'sometimes'::"text", 'often'::"text", 'favorite'::"text"]))))
);


ALTER TABLE "public"."wardrobe_items" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."log_wardrobe_wear"("p_item_id" "uuid") RETURNS "public"."wardrobe_items"
    LANGUAGE "sql"
    SET "search_path" TO 'public'
    AS $$
  -- security invoker: RLS still limits this to rows the caller owns; the
  -- owner_id check makes that explicit for readers of this function.
  update public.wardrobe_items
     set wear_count = wear_count + 1,
         last_worn_at = now()
   where id = p_item_id
     and owner_id = auth.uid()
  returning *;
$$;


ALTER FUNCTION "public"."log_wardrobe_wear"("p_item_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."normalize_photo_tags"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  select coalesce(array_agg(t order by first_pos), '{}'::text[]) into new.tags
    from (
      select t, first_pos
        from (
          select left(lower(btrim(x)), 30) as t, min(ord) as first_pos
            from unnest(coalesce(new.tags, '{}'::text[])) with ordinality as u(x, ord)
           where btrim(x) <> ''
           group by left(lower(btrim(x)), 30)
        ) d
       order by first_pos
       limit 8
    ) s;
  return new;
end;
$$;


ALTER FUNCTION "public"."normalize_photo_tags"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_on_comment"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.notifications (recipient_id, actor_id, type, fit_check_id, photo_id, comment_id)
  select f.creator_id, new.commenter_id, 'comment', new.fit_check_id, new.photo_id, new.id
  from public.fit_checks f
  where f.id = new.fit_check_id
    and f.creator_id is distinct from new.commenter_id;
  return new;
end;
$$;


ALTER FUNCTION "public"."notify_on_comment"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_on_vote"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.notifications (recipient_id, actor_id, type, fit_check_id, photo_id)
  select f.creator_id, new.voter_id, 'vote', new.fit_check_id, new.photo_id
  from public.fit_checks f
  where f.id = new.fit_check_id
    and f.creator_id is distinct from new.voter_id;
  return new;
end;
$$;


ALTER FUNCTION "public"."notify_on_vote"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."popular_fit_checks"("p_limit" integer DEFAULT 20, "p_offset" integer DEFAULT 0, "p_window_days" integer DEFAULT 7) RETURNS TABLE("id" "uuid", "score" bigint)
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."popular_fit_checks"("p_limit" integer, "p_offset" integer, "p_window_days" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."prevent_claimed_draft_publication"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if old.draft_cleanup_claimed and new.status <> 'draft' then
        raise exception 'This draft was abandoned. Start a new Fit-Check.' using errcode = '55000';
    end if;
    if old.draft_cleanup_claimed and not new.draft_cleanup_claimed then
        raise exception 'This draft is being cleaned up.' using errcode = '55000';
    end if;
    return new;
end;
$$;


ALTER FUNCTION "public"."prevent_claimed_draft_publication"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."protect_fit_check_counts"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if current_user in ('anon', 'authenticated') then
    new.like_count := old.like_count;
    new.vote_count := old.vote_count;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."protect_fit_check_counts"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."publish_fit_check"("p_id" "uuid", "p_duration_seconds" integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare f public.fit_checks;
begin select * into f from public.fit_checks where id=p_id for update; if auth.uid() is null or f.id is null or f.creator_id<>auth.uid() then raise exception 'Post unavailable' using errcode='42501'; end if; if f.status='live' then return; end if; if f.status<>'draft' or p_duration_seconds is null or p_duration_seconds not in(3600,21600,86400) then raise exception 'Invalid publication request' using errcode='22023'; end if; if f.group_id is not null and not public.is_group_member(f.group_id) then raise exception 'Group membership required' using errcode='42501'; end if; if (select count(*) from public.fit_check_photos where fit_check_id=p_id) not in (2,4) then raise exception 'Upload exactly 2 or 4 photos' using errcode='23514'; end if; if exists(select 1 from public.fit_check_photos p where p.fit_check_id=p_id and (p.image_url not like auth.uid()::text||'/'||p_id::text||'/%' or not exists(select 1 from storage.objects o where o.bucket_id='fit-check-photos' and o.name=p.image_url))) then raise exception 'Photo upload is incomplete' using errcode='23514'; end if; update public.fit_checks set status='live',created_at=now(),expires_at=now()+make_interval(secs=>p_duration_seconds),ended_at=null where id=p_id; end;
$$;


ALTER FUNCTION "public"."publish_fit_check"("p_id" "uuid", "p_duration_seconds" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."register_device_token"("p_token" "text", "p_platform" "text" DEFAULT 'ios'::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."register_device_token"("p_token" "text", "p_platform" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."remove_vote_notification"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  delete from public.notifications
  where type = 'vote'
    and actor_id = old.voter_id
    and fit_check_id = old.fit_check_id;
  return old;
end;
$$;


ALTER FUNCTION "public"."remove_vote_notification"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."reserve_preview_hit"("p_key" "text", "p_max" integer, "p_window_seconds" integer) RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_window timestamptz;
    v_hits integer;
begin
    if p_key is null or char_length(p_key) not between 1 and 128
       or p_max is null or p_max < 1
       or p_window_seconds is null or p_window_seconds not between 1 and 3600 then
        raise exception 'Invalid rate limit arguments' using errcode = '22023';
    end if;
    v_window := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);

    insert into public.preview_rate_limits as r (client_key, window_start, hits)
    values (p_key, v_window, 1)
    on conflict (client_key, window_start) do update set hits = r.hits + 1
    returning r.hits into v_hits;

    -- Occasional cleanup keeps the table small without a scheduled job.
    if random() < 0.02 then
        delete from public.preview_rate_limits where window_start < now() - interval '2 hours';
    end if;

    return v_hits <= p_max;
end;
$$;


ALTER FUNCTION "public"."reserve_preview_hit"("p_key" "text", "p_max" integer, "p_window_seconds" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."reserve_tryon_slot"("p_owner" "uuid", "p_max" integer, "p_window_seconds" integer) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_recent integer;
    v_id text;
begin
    perform pg_advisory_xact_lock(hashtextextended(p_owner::text, 0));
    -- Placeholders older than the window never reached a provider job id and
    -- no longer count; drop them so they do not accumulate.
    delete from public.wardrobe_tryon_jobs
     where owner_id = p_owner
       and job_id like 'pending-%'
       and created_at < now() - make_interval(secs => p_window_seconds);
    select count(*) into v_recent
      from public.wardrobe_tryon_jobs
     where owner_id = p_owner
       and created_at >= now() - make_interval(secs => p_window_seconds);
    if v_recent >= p_max then
        return null;
    end if;
    v_id := 'pending-' || gen_random_uuid()::text;
    insert into public.wardrobe_tryon_jobs (job_id, owner_id) values (v_id, p_owner);
    return v_id;
end;
$$;


ALTER FUNCTION "public"."reserve_tryon_slot"("p_owner" "uuid", "p_max" integer, "p_window_seconds" integer) OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."friendships" (
    "user_low" "uuid" NOT NULL,
    "user_high" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "friendships_check" CHECK (("user_low" < "user_high"))
);


ALTER TABLE "public"."friendships" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."respond_friend_request"("p_request_id" "uuid", "p_accept" boolean) RETURNS "public"."friendships"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare r public.friend_requests; f public.friendships;
begin
  select * into r from public.friend_requests
   where id = p_request_id and addressee_id = auth.uid() and status = 'pending' for update;
  if r.id is null then
    raise exception 'Friend request not found' using errcode = 'P0002';
  end if;
  if p_accept and public.is_blocked_pair(r.requester_id) then
    raise exception 'This user is unavailable' using errcode = '42501';
  end if;
  update public.friend_requests
     set status = case when p_accept then 'accepted' else 'declined' end, responded_at = now()
   where id = r.id;
  if not p_accept then return null; end if;
  insert into public.friendships (user_low, user_high)
  values (least(r.requester_id, r.addressee_id), greatest(r.requester_id, r.addressee_id))
  on conflict do nothing returning * into f;
  if f.user_low is null then
    select * into f from public.friendships
     where user_low = least(r.requester_id, r.addressee_id)
       and user_high = greatest(r.requester_id, r.addressee_id);
  end if;
  insert into public.notifications (recipient_id, actor_id, type)
  values (r.requester_id, auth.uid(), 'friend_accepted');
  return f;
end;
$$;


ALTER FUNCTION "public"."respond_friend_request"("p_request_id" "uuid", "p_accept" boolean) OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "nickname" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "style_preferences" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "avatar_url" "text",
    "account_code" "text" DEFAULT ('CLOV-'::"text" || "upper"("substr"("encode"("extensions"."gen_random_bytes"(6), 'hex'::"text"), 1, 8))) NOT NULL,
    CONSTRAINT "profiles_avatar_url_own_folder" CHECK ((("avatar_url" IS NULL) OR ("avatar_url" ~ (('^https://exbozksjwpyvstqhcyqy\.supabase\.co/storage/v1/object/public/avatars/'::"text" || ("id")::"text") || '/[A-Za-z0-9._-]+$'::"text")))),
    CONSTRAINT "profiles_nickname_format" CHECK (((("char_length"("nickname") >= 2) AND ("char_length"("nickname") <= 30)) AND ("nickname" !~ '[[:cntrl:]]'::"text")))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."save_onboarding"("p_nickname" "text", "p_style_preferences" "text"[]) RETURNS "public"."profiles"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user_id uuid := auth.uid();
  v_nickname text := trim(coalesce(p_nickname, ''));
  v_styles text[] := coalesce(p_style_preferences, '{}'::text[]);
  v_profile public.profiles;
begin
  if v_user_id is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if char_length(v_nickname) not between 2 and 30 or v_nickname ~ '[[:cntrl:]]' then
    raise exception 'Nickname must be 2-30 characters.' using errcode = '22023';
  end if;
  if cardinality(v_styles) > 20
     or exists (select 1 from unnest(v_styles) s where s is null or char_length(s) > 40) then
    raise exception 'Invalid style preferences.' using errcode = '22023';
  end if;

  insert into public.profiles (id, nickname, style_preferences)
  values (v_user_id, v_nickname, v_styles)
  on conflict (id) do update
    set nickname = excluded.nickname,
        style_preferences = excluded.style_preferences
  returning * into v_profile;

  return v_profile;
exception
  when unique_violation then
    raise exception 'That nickname is already taken.' using errcode = '23505';
end;
$$;


ALTER FUNCTION "public"."save_onboarding"("p_nickname" "text", "p_style_preferences" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."save_vote_reason"("p_fit_check_id" "uuid", "p_photo_id" "uuid", "p_reason_tags" "text"[] DEFAULT '{}'::"text"[], "p_reason_comment" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_tags text[] := coalesce(p_reason_tags, '{}'::text[]);
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if cardinality(v_tags) > 6 or array_ndims(v_tags) > 1
     or exists (
       select 1 from unnest(v_tags) as tag(value)
        where value is null or value not in (
          'Love the colors', 'Comfy', 'Fits the occasion',
          'Great layers', 'Shoes work', 'Feels like you'
        )
     ) then
    raise exception 'Invalid vote reason tags' using errcode = '22023';
  end if;
  update public.fit_check_votes
     set reason_tags = v_tags,
         reason_comment = nullif(left(btrim(coalesce(p_reason_comment, '')), 280), '')
   where fit_check_id = p_fit_check_id
     and photo_id = p_photo_id
     and voter_id = auth.uid();
  if not found then
    raise exception 'Vote not found' using errcode = 'P0002';
  end if;
end;
$$;


ALTER FUNCTION "public"."save_vote_reason"("p_fit_check_id" "uuid", "p_photo_id" "uuid", "p_reason_tags" "text"[], "p_reason_comment" "text") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."friend_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "requester_id" "uuid" NOT NULL,
    "addressee_id" "uuid" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "responded_at" timestamp with time zone,
    CONSTRAINT "friend_requests_check" CHECK (("requester_id" <> "addressee_id")),
    CONSTRAINT "friend_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'accepted'::"text", 'declined'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."friend_requests" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."send_friend_request"("p_addressee_id" "uuid") RETURNS "public"."friend_requests"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."send_friend_request"("p_addressee_id" "uuid") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."content_reports" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "reporter_id" "uuid" NOT NULL,
    "fit_check_id" "uuid",
    "comment_id" "uuid",
    "reported_user_id" "uuid",
    "reason" "text" NOT NULL,
    "details" "text",
    "status" "text" DEFAULT 'open'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "content_reports_check" CHECK (("num_nonnulls"("fit_check_id", "comment_id", "reported_user_id") = 1)),
    CONSTRAINT "content_reports_check1" CHECK ((("reported_user_id" IS NULL) OR ("reported_user_id" <> "reporter_id"))),
    CONSTRAINT "content_reports_reason_check" CHECK (("reason" = ANY (ARRAY['inappropriate'::"text", 'harassment'::"text", 'spam'::"text", 'other'::"text"]))),
    CONSTRAINT "content_reports_status_check" CHECK (("status" = ANY (ARRAY['open'::"text", 'reviewing'::"text", 'resolved'::"text", 'dismissed'::"text"])))
);


ALTER TABLE "public"."content_reports" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_content_report"("p_fit_check_id" "uuid" DEFAULT NULL::"uuid", "p_comment_id" "uuid" DEFAULT NULL::"uuid", "p_reported_user_id" "uuid" DEFAULT NULL::"uuid", "p_reason" "text" DEFAULT 'other'::"text", "p_details" "text" DEFAULT NULL::"text") RETURNS "public"."content_reports"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare r public.content_reports;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if num_nonnulls(p_fit_check_id, p_comment_id, p_reported_user_id) <> 1 then
    raise exception 'Choose exactly one item to report' using errcode = '22023';
  end if;
  if p_reason is null or p_reason not in ('inappropriate', 'harassment', 'spam', 'other') then
    raise exception 'Invalid report reason' using errcode = '22023';
  end if;
  insert into public.content_reports (reporter_id, fit_check_id, comment_id, reported_user_id, reason, details)
  values (auth.uid(), p_fit_check_id, p_comment_id, p_reported_user_id, p_reason,
          nullif(left(trim(coalesce(p_details, '')), 500), ''))
  on conflict do nothing returning * into r;
  if r.id is null then
    select * into r from public.content_reports
     where reporter_id = auth.uid()
       and ((p_fit_check_id is not null and fit_check_id = p_fit_check_id)
         or (p_comment_id is not null and comment_id = p_comment_id)
         or (p_reported_user_id is not null and reported_user_id = p_reported_user_id))
       and reason = p_reason
     order by created_at desc limit 1;
  end if;
  return r;
end;
$$;


ALTER FUNCTION "public"."submit_content_report"("p_fit_check_id" "uuid", "p_comment_id" "uuid", "p_reported_user_id" "uuid", "p_reason" "text", "p_details" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_fit_check_audience"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if new.group_id is not null and new.audience = 'public' then new.audience := 'group'; end if;
  new.is_public := (new.audience = 'public');
  return new;
end; $$;


ALTER FUNCTION "public"."sync_fit_check_audience"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."terminate_fit_check"("p_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare f public.fit_checks;
begin
 select * into f from public.fit_checks where id=p_id for update;
 if auth.uid() is null or f.id is null or f.creator_id<>auth.uid() then raise exception 'Post unavailable' using errcode='42501'; end if;
 if f.status='draft' then raise exception 'Post is not published' using errcode='22023'; end if;
 if f.status='live' then
  update public.fit_checks set status=case when expires_at<=now() then 'expired' else 'archived' end,
  ended_at=case when expires_at<=now() then expires_at else now() end where id=p_id;
 end if;
end; $$;


ALTER FUNCTION "public"."terminate_fit_check"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."touch_outfit"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$ begin new.updated_at = now(); return new; end; $$;


ALTER FUNCTION "public"."touch_outfit"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."touch_tryon_poll"("p_job_id" "text", "p_owner" "uuid", "p_min_interval_seconds" integer) RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_updated integer;
begin
    update public.wardrobe_tryon_jobs
       set last_polled_at = now()
     where job_id = p_job_id
       and owner_id = p_owner
       and (last_polled_at is null
            or last_polled_at <= now() - make_interval(secs => p_min_interval_seconds));
    get diagnostics v_updated = row_count;
    return v_updated = 1;
end;
$$;


ALTER FUNCTION "public"."touch_tryon_poll"("p_job_id" "text", "p_owner" "uuid", "p_min_interval_seconds" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."touch_wardrobe_item"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$ begin new.updated_at = now(); return new; end; $$;


ALTER FUNCTION "public"."touch_wardrobe_item"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."unblock_user"("p_blocked_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if auth.uid() is null or p_blocked_id is null then
    raise exception 'Invalid user' using errcode = '22023';
  end if;
  delete from public.blocked_users
   where blocker_id = auth.uid() and blocked_id = p_blocked_id;
end;
$$;


ALTER FUNCTION "public"."unblock_user"("p_blocked_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_draft_photo"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare f public.fit_checks; target uuid;
begin
 target=case when tg_op='DELETE' then old.fit_check_id else new.fit_check_id end;
 select * into f from public.fit_checks where id=target for update;
 if tg_op='DELETE' and f.id is null then return old; end if; -- parent cascade
 if f.id is null or f.status<>'draft' or f.creator_id is distinct from auth.uid() then raise exception 'Only draft photos may change' using errcode='42501'; end if;
 if tg_op='DELETE' then return old; end if;
 if new.image_url not like f.creator_id::text||'/'||f.id::text||'/%' then raise exception 'Invalid photo path' using errcode='23514'; end if;
 return new;
end; $$;


ALTER FUNCTION "public"."validate_draft_photo"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_fit_check_activity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare f public.fit_checks;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into f from public.fit_checks where id = new.fit_check_id for update;
  if f.id is null or not public.can_view_audience(f.creator_id, f.audience, f.group_id) then
    raise exception 'Post unavailable' using errcode='42501';
  end if;
  if f.status <> 'live' or f.expires_at <= now() then raise exception 'Fit-Check is not live' using errcode='23514'; end if;
  if new.photo_id is not null and not exists (
       select 1 from public.fit_check_photos p where p.id = new.photo_id and p.fit_check_id = new.fit_check_id) then
    raise exception 'Photo does not belong to this Fit-Check' using errcode='23514';
  end if;
  return new;
end; $$;


ALTER FUNCTION "public"."validate_fit_check_activity"() OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."blocked_users" (
    "blocker_id" "uuid" NOT NULL,
    "blocked_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "blocked_users_check" CHECK (("blocker_id" <> "blocked_id"))
);


ALTER TABLE "public"."blocked_users" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."catalog_items" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "category" "text" NOT NULL,
    "subcategory" "text",
    "color" "text",
    "season" "text",
    "brand" "text",
    "tags" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "image_path" "text" NOT NULL,
    "creator" "text",
    "license" "text",
    "license_url" "text",
    "source_url" "text",
    "sort_order" integer DEFAULT 0 NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "catalog_items_brand_check" CHECK ((("brand" IS NULL) OR ("char_length"("brand") <= 60))),
    CONSTRAINT "catalog_items_category_check" CHECK (("category" = ANY (ARRAY['top'::"text", 'bottom'::"text", 'dress'::"text", 'outerwear'::"text", 'shoes'::"text", 'accessory'::"text", 'set'::"text", 'other'::"text"]))),
    CONSTRAINT "catalog_items_color_check" CHECK ((("color" IS NULL) OR ("char_length"("color") <= 30))),
    CONSTRAINT "catalog_items_image_path_check" CHECK ((("image_path" ~ '^[A-Za-z0-9_-][A-Za-z0-9_/.-]*\.(jpg|jpeg|png|webp)$'::"text") AND ("image_path" !~~ '%..%'::"text"))),
    CONSTRAINT "catalog_items_license_url_check" CHECK ((("license_url" IS NULL) OR ("license_url" ~ '^https://'::"text"))),
    CONSTRAINT "catalog_items_name_check" CHECK ((("char_length"("name") >= 1) AND ("char_length"("name") <= 80))),
    CONSTRAINT "catalog_items_season_check" CHECK ((("season" IS NULL) OR ("season" = ANY (ARRAY['spring'::"text", 'summer'::"text", 'fall'::"text", 'winter'::"text", 'all'::"text"])))),
    CONSTRAINT "catalog_items_source_url_check" CHECK ((("source_url" IS NULL) OR ("source_url" ~ '^https://'::"text"))),
    CONSTRAINT "catalog_items_subcategory_check" CHECK ((("subcategory" IS NULL) OR ("char_length"("subcategory") <= 40))),
    CONSTRAINT "catalog_items_tags_check" CHECK (("cardinality"("tags") <= 12))
);


ALTER TABLE "public"."catalog_items" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."contact_lookup_attempts" (
    "user_id" "uuid" NOT NULL,
    "searched_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."contact_lookup_attempts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."device_tokens" (
    "user_id" "uuid" NOT NULL,
    "token" "text" NOT NULL,
    "platform" "text" DEFAULT 'ios'::"text" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."device_tokens" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."feed_events" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "fit_check_id" "uuid" NOT NULL,
    "event" "text" NOT NULL,
    "value" double precision,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "feed_events_event_check" CHECK (("event" = ANY (ARRAY['impression'::"text", 'open_detail'::"text", 'vote'::"text", 'save'::"text", 'share'::"text", 'follow'::"text", 'unfollow'::"text", 'not_interested'::"text"])))
);


ALTER TABLE "public"."feed_events" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fit_check_bookmarks" (
    "fit_check_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."fit_check_bookmarks" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fit_check_comments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "fit_check_id" "uuid" NOT NULL,
    "photo_id" "uuid",
    "commenter_id" "uuid" NOT NULL,
    "body" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "comments_body_length" CHECK ((("char_length"("btrim"("body")) >= 1) AND ("char_length"("btrim"("body")) <= 280)))
);


ALTER TABLE "public"."fit_check_comments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fit_check_likes" (
    "fit_check_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."fit_check_likes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fit_check_photos" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "fit_check_id" "uuid" NOT NULL,
    "image_url" "text" NOT NULL,
    "position" integer NOT NULL,
    "description" "text",
    "tags" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    CONSTRAINT "fit_check_photos_description_length" CHECK (("char_length"("description") <= 200)),
    CONSTRAINT "fit_check_photos_position_check" CHECK ((("position" >= 1) AND ("position" <= 4))),
    CONSTRAINT "fit_check_photos_tags_max" CHECK (("cardinality"("tags") <= 8)),
    CONSTRAINT "fit_check_photos_tags_size" CHECK (("char_length"("array_to_string"("tags", ','::"text")) <= 300))
);


ALTER TABLE "public"."fit_check_photos" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fit_check_votes" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "fit_check_id" "uuid" NOT NULL,
    "photo_id" "uuid" NOT NULL,
    "voter_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reason_tags" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "reason_comment" "text"
);


ALTER TABLE "public"."fit_check_votes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fit_check_worn_looks" (
    "fit_check_id" "uuid" NOT NULL,
    "photo_id" "uuid" NOT NULL
);


ALTER TABLE "public"."fit_check_worn_looks" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fit_checks" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "creator_id" "uuid" NOT NULL,
    "caption" "text",
    "status" "text" DEFAULT 'live'::"text" NOT NULL,
    "is_public" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "ended_at" timestamp with time zone,
    "group_id" "uuid",
    "expires_at" timestamp with time zone,
    "vote_count" integer DEFAULT 0 NOT NULL,
    "comment_count" integer DEFAULT 0 NOT NULL,
    "occasion" "text",
    "vote_prompt" "text",
    "tags" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "like_count" integer DEFAULT 0 NOT NULL,
    "audience" "text" DEFAULT 'public'::"text" NOT NULL,
    "draft_cleanup_claimed" boolean DEFAULT false NOT NULL,
    CONSTRAINT "fit_checks_audience_check" CHECK ((("audience" = ANY (ARRAY['public'::"text", 'friends'::"text", 'group'::"text", 'private'::"text"])) AND (("audience" = 'group'::"text") = ("group_id" IS NOT NULL)))),
    CONSTRAINT "fit_checks_caption_length" CHECK (("char_length"("caption") <= 280)),
    CONSTRAINT "fit_checks_like_count_nonneg" CHECK (("like_count" >= 0)),
    CONSTRAINT "fit_checks_occasion_length" CHECK (("char_length"("occasion") <= 80)),
    CONSTRAINT "fit_checks_status_check" CHECK (("status" = ANY (ARRAY['draft'::"text", 'live'::"text", 'archived'::"text", 'expired'::"text"]))),
    CONSTRAINT "fit_checks_tags_max" CHECK (("cardinality"("tags") <= 8)),
    CONSTRAINT "fit_checks_tags_size" CHECK (("char_length"("array_to_string"("tags", ','::"text")) <= 300)),
    CONSTRAINT "fit_checks_vote_prompt_length" CHECK (("char_length"("vote_prompt") <= 120))
);


ALTER TABLE "public"."fit_checks" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."group_join_attempts" (
    "profile_id" "uuid" NOT NULL,
    "attempted_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."group_join_attempts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."group_members" (
    "group_id" "uuid" NOT NULL,
    "profile_id" "uuid" NOT NULL,
    "joined_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."group_members" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."notifications" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "recipient_id" "uuid" NOT NULL,
    "actor_id" "uuid" NOT NULL,
    "type" "text" NOT NULL,
    "fit_check_id" "uuid",
    "photo_id" "uuid",
    "comment_id" "uuid",
    "is_read" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "notifications_type_check" CHECK (("type" = ANY (ARRAY['vote'::"text", 'comment'::"text", 'friend_request'::"text", 'friend_accepted'::"text"])))
);


ALTER TABLE "public"."notifications" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."outfits" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "name" "text" NOT NULL,
    "occasion" "text" DEFAULT 'Everyday'::"text" NOT NULL,
    "item_ids" "uuid"[] NOT NULL,
    "layout" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "background" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "outfits_background_check" CHECK ((("background" IS NULL) OR ("char_length"("background") <= 40))),
    CONSTRAINT "outfits_item_ids_check" CHECK ((("cardinality"("item_ids") >= 1) AND ("cardinality"("item_ids") <= 12))),
    CONSTRAINT "outfits_layout_check" CHECK (("jsonb_typeof"("layout") = 'object'::"text")),
    CONSTRAINT "outfits_name_check" CHECK ((("char_length"("btrim"("name")) >= 1) AND ("char_length"("btrim"("name")) <= 60))),
    CONSTRAINT "outfits_occasion_check" CHECK ((("char_length"("occasion") >= 1) AND ("char_length"("occasion") <= 40)))
);


ALTER TABLE "public"."outfits" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."preview_rate_limits" (
    "client_key" "text" NOT NULL,
    "window_start" timestamp with time zone NOT NULL,
    "hits" integer DEFAULT 0 NOT NULL
);


ALTER TABLE "public"."preview_rate_limits" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profile_follows" (
    "follower_id" "uuid" NOT NULL,
    "following_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "profile_follows_check" CHECK (("follower_id" <> "following_id"))
);


ALTER TABLE "public"."profile_follows" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."wardrobe_tryon_jobs" (
    "job_id" "text" NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "last_polled_at" timestamp with time zone
);


ALTER TABLE "public"."wardrobe_tryon_jobs" OWNER TO "postgres";


ALTER TABLE ONLY "public"."blocked_users"
    ADD CONSTRAINT "blocked_users_pkey" PRIMARY KEY ("blocker_id", "blocked_id");



ALTER TABLE ONLY "public"."catalog_items"
    ADD CONSTRAINT "catalog_items_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."content_reports"
    ADD CONSTRAINT "content_reports_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_pkey" PRIMARY KEY ("token");



ALTER TABLE "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_platform_check" CHECK (("platform" = 'ios'::"text")) NOT VALID;



ALTER TABLE "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_token_length" CHECK ((("char_length"("token") >= 1) AND ("char_length"("token") <= 512))) NOT VALID;



ALTER TABLE ONLY "public"."feed_events"
    ADD CONSTRAINT "feed_events_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."fit_check_bookmarks"
    ADD CONSTRAINT "fit_check_bookmarks_pkey" PRIMARY KEY ("fit_check_id", "user_id");



ALTER TABLE ONLY "public"."fit_check_comments"
    ADD CONSTRAINT "fit_check_comments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."fit_check_likes"
    ADD CONSTRAINT "fit_check_likes_pkey" PRIMARY KEY ("fit_check_id", "user_id");



ALTER TABLE ONLY "public"."fit_check_photos"
    ADD CONSTRAINT "fit_check_photos_fit_check_id_position_key" UNIQUE ("fit_check_id", "position");



ALTER TABLE ONLY "public"."fit_check_photos"
    ADD CONSTRAINT "fit_check_photos_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."fit_check_votes"
    ADD CONSTRAINT "fit_check_votes_fit_check_id_voter_id_key" UNIQUE ("fit_check_id", "voter_id");



ALTER TABLE ONLY "public"."fit_check_votes"
    ADD CONSTRAINT "fit_check_votes_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."fit_check_worn_looks"
    ADD CONSTRAINT "fit_check_worn_looks_pkey" PRIMARY KEY ("fit_check_id");



ALTER TABLE ONLY "public"."fit_checks"
    ADD CONSTRAINT "fit_checks_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."friend_requests"
    ADD CONSTRAINT "friend_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."friendships"
    ADD CONSTRAINT "friendships_pkey" PRIMARY KEY ("user_low", "user_high");



ALTER TABLE ONLY "public"."group_members"
    ADD CONSTRAINT "group_members_pkey" PRIMARY KEY ("group_id", "profile_id");



ALTER TABLE ONLY "public"."groups"
    ADD CONSTRAINT "groups_invite_code_key" UNIQUE ("invite_code");



ALTER TABLE ONLY "public"."groups"
    ADD CONSTRAINT "groups_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."outfits"
    ADD CONSTRAINT "outfits_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."preview_rate_limits"
    ADD CONSTRAINT "preview_rate_limits_pkey" PRIMARY KEY ("client_key", "window_start");



ALTER TABLE ONLY "public"."profile_follows"
    ADD CONSTRAINT "profile_follows_pkey" PRIMARY KEY ("follower_id", "following_id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_nickname_key" UNIQUE ("nickname");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE "public"."wardrobe_items"
    ADD CONSTRAINT "wardrobe_items_image_url_owner_prefix" CHECK ((("image_url" ~~ (("owner_id")::"text" || '/%'::"text")) AND ("image_url" !~~ '%..%'::"text") AND ("image_url" !~~ '%://%'::"text"))) NOT VALID;



ALTER TABLE "public"."wardrobe_items"
    ADD CONSTRAINT "wardrobe_items_image_url_strict_path" CHECK (("image_url" ~ (('^'::"text" || ("owner_id")::"text") || '/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/)?[A-Za-z0-9_-][A-Za-z0-9._-]*\.(jpg|jpeg|png|webp)$'::"text"))) NOT VALID;



ALTER TABLE ONLY "public"."wardrobe_items"
    ADD CONSTRAINT "wardrobe_items_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."wardrobe_tryon_jobs"
    ADD CONSTRAINT "wardrobe_tryon_jobs_pkey" PRIMARY KEY ("job_id");



CREATE INDEX "catalog_items_browse_idx" ON "public"."catalog_items" USING "btree" ("category", "sort_order", "created_at" DESC) WHERE "is_active";



CREATE INDEX "comments_fit_check_created_idx" ON "public"."fit_check_comments" USING "btree" ("fit_check_id", "created_at" DESC);



CREATE INDEX "contact_lookup_attempts_user_time_idx" ON "public"."contact_lookup_attempts" USING "btree" ("user_id", "searched_at");



CREATE UNIQUE INDEX "content_reports_one_comment_idx" ON "public"."content_reports" USING "btree" ("reporter_id", "comment_id", "reason") WHERE ("comment_id" IS NOT NULL);



CREATE UNIQUE INDEX "content_reports_one_target_idx" ON "public"."content_reports" USING "btree" ("reporter_id", "fit_check_id", "reason") WHERE ("fit_check_id" IS NOT NULL);



CREATE UNIQUE INDEX "content_reports_one_user_idx" ON "public"."content_reports" USING "btree" ("reporter_id", "reported_user_id", "reason") WHERE ("reported_user_id" IS NOT NULL);



CREATE INDEX "content_reports_status_idx" ON "public"."content_reports" USING "btree" ("status", "created_at" DESC);



CREATE INDEX "feed_events_fit_check_idx" ON "public"."feed_events" USING "btree" ("fit_check_id", "created_at" DESC);



CREATE INDEX "feed_events_user_created_idx" ON "public"."feed_events" USING "btree" ("user_id", "created_at" DESC);



CREATE INDEX "fit_check_bookmarks_user_idx" ON "public"."fit_check_bookmarks" USING "btree" ("user_id", "created_at" DESC);



CREATE INDEX "fit_check_comments_commenter_created_idx" ON "public"."fit_check_comments" USING "btree" ("commenter_id", "created_at" DESC);



CREATE INDEX "fit_check_likes_user_idx" ON "public"."fit_check_likes" USING "btree" ("user_id", "created_at" DESC);



CREATE INDEX "fit_check_votes_voter_created_idx" ON "public"."fit_check_votes" USING "btree" ("voter_id", "created_at" DESC);



CREATE INDEX "fit_checks_creator_created_idx" ON "public"."fit_checks" USING "btree" ("creator_id", "created_at" DESC);



CREATE INDEX "fit_checks_expiry_idx" ON "public"."fit_checks" USING "btree" ("expires_at") WHERE ("status" = 'live'::"text");



CREATE INDEX "fit_checks_group_newest_idx" ON "public"."fit_checks" USING "btree" ("group_id", "created_at" DESC, "id" DESC) WHERE ("status" = 'live'::"text");



CREATE INDEX "fit_checks_home_live_newest_idx" ON "public"."fit_checks" USING "btree" ("created_at" DESC, "id" DESC) WHERE (("status" = 'live'::"text") AND ("audience" = ANY (ARRAY['public'::"text", 'friends'::"text"])));



CREATE INDEX "fit_checks_public_newest_idx" ON "public"."fit_checks" USING "btree" ("created_at" DESC, "id" DESC) WHERE (("status" = 'live'::"text") AND "is_public");



CREATE INDEX "fit_checks_public_votes_idx" ON "public"."fit_checks" USING "btree" ("vote_count" DESC, "created_at" DESC, "id" DESC) WHERE (("status" = 'live'::"text") AND "is_public");



CREATE INDEX "fit_checks_tags_gin_idx" ON "public"."fit_checks" USING "gin" ("tags");



CREATE INDEX "friend_requests_addressee_idx" ON "public"."friend_requests" USING "btree" ("addressee_id", "status", "created_at" DESC);



CREATE UNIQUE INDEX "friend_requests_one_pending_idx" ON "public"."friend_requests" USING "btree" ("requester_id", "addressee_id") WHERE ("status" = 'pending'::"text");



CREATE INDEX "friend_requests_requester_idx" ON "public"."friend_requests" USING "btree" ("requester_id", "status", "created_at" DESC);



CREATE INDEX "friendships_high_idx" ON "public"."friendships" USING "btree" ("user_high", "created_at" DESC);



CREATE INDEX "group_join_attempts_profile_time_idx" ON "public"."group_join_attempts" USING "btree" ("profile_id", "attempted_at");



CREATE INDEX "group_members_profile_idx" ON "public"."group_members" USING "btree" ("profile_id", "group_id");



CREATE INDEX "notifications_recipient_idx" ON "public"."notifications" USING "btree" ("recipient_id", "created_at" DESC);



CREATE INDEX "notifications_vote_cleanup_idx" ON "public"."notifications" USING "btree" ("fit_check_id", "actor_id") WHERE ("type" = 'vote'::"text");



CREATE INDEX "outfits_owner_created_idx" ON "public"."outfits" USING "btree" ("owner_id", "created_at" DESC);



CREATE INDEX "profile_follows_following_idx" ON "public"."profile_follows" USING "btree" ("following_id", "created_at" DESC);



CREATE UNIQUE INDEX "profiles_account_code_idx" ON "public"."profiles" USING "btree" ("account_code");



CREATE INDEX "votes_fit_check_photo_idx" ON "public"."fit_check_votes" USING "btree" ("fit_check_id", "photo_id");



CREATE INDEX "wardrobe_items_owner_idx" ON "public"."wardrobe_items" USING "btree" ("owner_id", "created_at" DESC);



CREATE INDEX "wardrobe_tryon_jobs_owner_created_idx" ON "public"."wardrobe_tryon_jobs" USING "btree" ("owner_id", "created_at" DESC);



CREATE OR REPLACE TRIGGER "device_tokens_cap" BEFORE INSERT ON "public"."device_tokens" FOR EACH ROW EXECUTE FUNCTION "public"."device_tokens_enforce_cap"();



CREATE OR REPLACE TRIGGER "fit_checks_sync_audience" BEFORE INSERT OR UPDATE OF "audience", "group_id", "is_public" ON "public"."fit_checks" FOR EACH ROW EXECUTE FUNCTION "public"."sync_fit_check_audience"();



CREATE OR REPLACE TRIGGER "normalize_photo_tags_write" BEFORE INSERT OR UPDATE OF "tags" ON "public"."fit_check_photos" FOR EACH ROW EXECUTE FUNCTION "public"."normalize_photo_tags"();



CREATE OR REPLACE TRIGGER "outfits_touch" BEFORE UPDATE ON "public"."outfits" FOR EACH ROW EXECUTE FUNCTION "public"."touch_outfit"();



CREATE OR REPLACE TRIGGER "prevent_claimed_draft_publication" BEFORE UPDATE OF "status", "draft_cleanup_claimed" ON "public"."fit_checks" FOR EACH ROW EXECUTE FUNCTION "public"."prevent_claimed_draft_publication"();



CREATE OR REPLACE TRIGGER "trg_bump_comment_count_delete" AFTER DELETE ON "public"."fit_check_comments" FOR EACH ROW EXECUTE FUNCTION "public"."bump_comment_count"();



CREATE OR REPLACE TRIGGER "trg_bump_comment_count_insert" AFTER INSERT ON "public"."fit_check_comments" FOR EACH ROW EXECUTE FUNCTION "public"."bump_comment_count"();



CREATE OR REPLACE TRIGGER "trg_bump_like_count_delete" AFTER DELETE ON "public"."fit_check_likes" FOR EACH ROW EXECUTE FUNCTION "public"."bump_like_count"();



CREATE OR REPLACE TRIGGER "trg_bump_like_count_insert" AFTER INSERT ON "public"."fit_check_likes" FOR EACH ROW EXECUTE FUNCTION "public"."bump_like_count"();



CREATE OR REPLACE TRIGGER "trg_bump_vote_count_delete" AFTER DELETE ON "public"."fit_check_votes" FOR EACH ROW EXECUTE FUNCTION "public"."bump_vote_count"();



CREATE OR REPLACE TRIGGER "trg_bump_vote_count_insert" AFTER INSERT ON "public"."fit_check_votes" FOR EACH ROW EXECUTE FUNCTION "public"."bump_vote_count"();



CREATE OR REPLACE TRIGGER "trg_fit_checks_protect_counts" BEFORE UPDATE ON "public"."fit_checks" FOR EACH ROW EXECUTE FUNCTION "public"."protect_fit_check_counts"();



CREATE OR REPLACE TRIGGER "trg_notify_on_comment" AFTER INSERT ON "public"."fit_check_comments" FOR EACH ROW EXECUTE FUNCTION "public"."notify_on_comment"();



CREATE OR REPLACE TRIGGER "trg_notify_on_vote" AFTER INSERT ON "public"."fit_check_votes" FOR EACH ROW EXECUTE FUNCTION "public"."notify_on_vote"();



CREATE OR REPLACE TRIGGER "trg_remove_vote_notification" AFTER DELETE ON "public"."fit_check_votes" FOR EACH ROW EXECUTE FUNCTION "public"."remove_vote_notification"();



CREATE OR REPLACE TRIGGER "validate_comment_before_insert" BEFORE INSERT ON "public"."fit_check_comments" FOR EACH ROW EXECUTE FUNCTION "public"."validate_fit_check_activity"();



CREATE OR REPLACE TRIGGER "validate_draft_photo_write" BEFORE INSERT OR DELETE ON "public"."fit_check_photos" FOR EACH ROW EXECUTE FUNCTION "public"."validate_draft_photo"();



CREATE OR REPLACE TRIGGER "validate_vote_before_insert" BEFORE INSERT ON "public"."fit_check_votes" FOR EACH ROW EXECUTE FUNCTION "public"."validate_fit_check_activity"();



CREATE OR REPLACE TRIGGER "wardrobe_items_touch" BEFORE UPDATE ON "public"."wardrobe_items" FOR EACH ROW EXECUTE FUNCTION "public"."touch_wardrobe_item"();



ALTER TABLE ONLY "public"."blocked_users"
    ADD CONSTRAINT "blocked_users_blocked_id_fkey" FOREIGN KEY ("blocked_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."blocked_users"
    ADD CONSTRAINT "blocked_users_blocker_id_fkey" FOREIGN KEY ("blocker_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."contact_lookup_attempts"
    ADD CONSTRAINT "contact_lookup_attempts_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."content_reports"
    ADD CONSTRAINT "content_reports_comment_id_fkey" FOREIGN KEY ("comment_id") REFERENCES "public"."fit_check_comments"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."content_reports"
    ADD CONSTRAINT "content_reports_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."content_reports"
    ADD CONSTRAINT "content_reports_reported_user_id_fkey" FOREIGN KEY ("reported_user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."content_reports"
    ADD CONSTRAINT "content_reports_reporter_id_fkey" FOREIGN KEY ("reporter_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."feed_events"
    ADD CONSTRAINT "feed_events_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."feed_events"
    ADD CONSTRAINT "feed_events_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_bookmarks"
    ADD CONSTRAINT "fit_check_bookmarks_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_bookmarks"
    ADD CONSTRAINT "fit_check_bookmarks_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_comments"
    ADD CONSTRAINT "fit_check_comments_commenter_id_fkey" FOREIGN KEY ("commenter_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_comments"
    ADD CONSTRAINT "fit_check_comments_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_comments"
    ADD CONSTRAINT "fit_check_comments_photo_id_fkey" FOREIGN KEY ("photo_id") REFERENCES "public"."fit_check_photos"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."fit_check_likes"
    ADD CONSTRAINT "fit_check_likes_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_likes"
    ADD CONSTRAINT "fit_check_likes_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_photos"
    ADD CONSTRAINT "fit_check_photos_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_votes"
    ADD CONSTRAINT "fit_check_votes_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_votes"
    ADD CONSTRAINT "fit_check_votes_photo_id_fkey" FOREIGN KEY ("photo_id") REFERENCES "public"."fit_check_photos"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_votes"
    ADD CONSTRAINT "fit_check_votes_voter_id_fkey" FOREIGN KEY ("voter_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_worn_looks"
    ADD CONSTRAINT "fit_check_worn_looks_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_check_worn_looks"
    ADD CONSTRAINT "fit_check_worn_looks_photo_id_fkey" FOREIGN KEY ("photo_id") REFERENCES "public"."fit_check_photos"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_checks"
    ADD CONSTRAINT "fit_checks_creator_id_fkey" FOREIGN KEY ("creator_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fit_checks"
    ADD CONSTRAINT "fit_checks_group_id_fkey" FOREIGN KEY ("group_id") REFERENCES "public"."groups"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."friend_requests"
    ADD CONSTRAINT "friend_requests_addressee_id_fkey" FOREIGN KEY ("addressee_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."friend_requests"
    ADD CONSTRAINT "friend_requests_requester_id_fkey" FOREIGN KEY ("requester_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."friendships"
    ADD CONSTRAINT "friendships_user_high_fkey" FOREIGN KEY ("user_high") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."friendships"
    ADD CONSTRAINT "friendships_user_low_fkey" FOREIGN KEY ("user_low") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."group_join_attempts"
    ADD CONSTRAINT "group_join_attempts_profile_id_fkey" FOREIGN KEY ("profile_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."group_members"
    ADD CONSTRAINT "group_members_group_id_fkey" FOREIGN KEY ("group_id") REFERENCES "public"."groups"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."group_members"
    ADD CONSTRAINT "group_members_profile_id_fkey" FOREIGN KEY ("profile_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."groups"
    ADD CONSTRAINT "groups_creator_id_fkey" FOREIGN KEY ("creator_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_actor_id_fkey" FOREIGN KEY ("actor_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_comment_id_fkey" FOREIGN KEY ("comment_id") REFERENCES "public"."fit_check_comments"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_fit_check_id_fkey" FOREIGN KEY ("fit_check_id") REFERENCES "public"."fit_checks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_photo_id_fkey" FOREIGN KEY ("photo_id") REFERENCES "public"."fit_check_photos"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_recipient_id_fkey" FOREIGN KEY ("recipient_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."outfits"
    ADD CONSTRAINT "outfits_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profile_follows"
    ADD CONSTRAINT "profile_follows_follower_id_fkey" FOREIGN KEY ("follower_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profile_follows"
    ADD CONSTRAINT "profile_follows_following_id_fkey" FOREIGN KEY ("following_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE NOT VALID;



ALTER TABLE ONLY "public"."wardrobe_items"
    ADD CONSTRAINT "wardrobe_items_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."wardrobe_tryon_jobs"
    ADD CONSTRAINT "wardrobe_tryon_jobs_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE "public"."blocked_users" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "bu_delete" ON "public"."blocked_users" FOR DELETE TO "authenticated" USING (("blocker_id" = "auth"."uid"()));



CREATE POLICY "bu_insert" ON "public"."blocked_users" FOR INSERT TO "authenticated" WITH CHECK ((("blocker_id" = "auth"."uid"()) AND ("blocker_id" <> "blocked_id")));



CREATE POLICY "bu_read" ON "public"."blocked_users" FOR SELECT TO "authenticated" USING (("blocker_id" = "auth"."uid"()));



ALTER TABLE "public"."catalog_items" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "catalog_items: read active" ON "public"."catalog_items" FOR SELECT TO "authenticated" USING ("is_active");



ALTER TABLE "public"."contact_lookup_attempts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."content_reports" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "creator_choice" ON "public"."fit_check_worn_looks" TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_worn_looks"."fit_check_id") AND ("f"."creator_id" = "auth"."uid"()))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM ("public"."fit_checks" "f"
     JOIN "public"."fit_check_photos" "p" ON (("p"."fit_check_id" = "f"."id")))
  WHERE (("f"."id" = "fit_check_worn_looks"."fit_check_id") AND ("p"."id" = "fit_check_worn_looks"."photo_id") AND ("f"."creator_id" = "auth"."uid"()) AND (("f"."status" = 'archived'::"text") OR (("f"."status" = 'live'::"text") AND ("f"."expires_at" <= "now"())))))));



CREATE POLICY "device tokens: owner manages" ON "public"."device_tokens" TO "authenticated" USING (("user_id" = "auth"."uid"())) WITH CHECK (("user_id" = "auth"."uid"()));



ALTER TABLE "public"."device_tokens" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."feed_events" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "feed_events: insert own" ON "public"."feed_events" FOR INSERT TO "authenticated" WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "feed_events: read own" ON "public"."feed_events" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



ALTER TABLE "public"."fit_check_bookmarks" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fit_check_bookmarks: delete own" ON "public"."fit_check_bookmarks" FOR DELETE TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "fit_check_bookmarks: insert own" ON "public"."fit_check_bookmarks" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_bookmarks"."fit_check_id") AND ("f"."status" <> 'draft'::"text"))))));



CREATE POLICY "fit_check_bookmarks: read own" ON "public"."fit_check_bookmarks" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."fit_check_comments" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fit_check_comments: delete own" ON "public"."fit_check_comments" FOR DELETE TO "authenticated" USING (("commenter_id" = "auth"."uid"()));



CREATE POLICY "fit_check_comments: insert (self, live post)" ON "public"."fit_check_comments" FOR INSERT TO "authenticated" WITH CHECK ((("commenter_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_comments"."fit_check_id") AND ("f"."status" = 'live'::"text") AND (("f"."expires_at" IS NULL) OR ("f"."expires_at" > "now"())))))));



CREATE POLICY "fit_check_comments: read (parent visible)" ON "public"."fit_check_comments" FOR SELECT TO "authenticated" USING (((EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE ("f"."id" = "fit_check_comments"."fit_check_id"))) AND (NOT "public"."is_blocked_pair"("commenter_id"))));



ALTER TABLE "public"."fit_check_likes" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fit_check_likes: delete own" ON "public"."fit_check_likes" FOR DELETE TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "fit_check_likes: insert own" ON "public"."fit_check_likes" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_likes"."fit_check_id") AND ("f"."status" <> 'draft'::"text"))))));



CREATE POLICY "fit_check_likes: read (parent visible)" ON "public"."fit_check_likes" FOR SELECT TO "authenticated" USING (((EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE ("f"."id" = "fit_check_likes"."fit_check_id"))) AND (("user_id" = ( SELECT "auth"."uid"() AS "uid")) OR (NOT "public"."is_blocked_pair"("user_id")))));



ALTER TABLE "public"."fit_check_photos" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fit_check_photos: delete on own draft" ON "public"."fit_check_photos" FOR DELETE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_photos"."fit_check_id") AND ("f"."creator_id" = "auth"."uid"()) AND ("f"."status" = 'draft'::"text")))));



CREATE POLICY "fit_check_photos: insert on own draft" ON "public"."fit_check_photos" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_photos"."fit_check_id") AND ("f"."creator_id" = "auth"."uid"()) AND ("f"."status" = 'draft'::"text")))));



CREATE POLICY "fit_check_photos: read (parent visible)" ON "public"."fit_check_photos" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE ("f"."id" = "fit_check_photos"."fit_check_id"))));



ALTER TABLE "public"."fit_check_votes" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fit_check_votes: delete own (live post)" ON "public"."fit_check_votes" FOR DELETE TO "authenticated" USING ((("voter_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_votes"."fit_check_id") AND ("f"."status" = 'live'::"text") AND (("f"."expires_at" IS NULL) OR ("f"."expires_at" > "now"())))))));



CREATE POLICY "fit_check_votes: insert (self, live post, not own)" ON "public"."fit_check_votes" FOR INSERT TO "authenticated" WITH CHECK ((("voter_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_votes"."fit_check_id") AND ("f"."creator_id" <> "auth"."uid"()) AND ("f"."status" = 'live'::"text") AND (("f"."expires_at" IS NULL) OR ("f"."expires_at" > "now"())))))));



CREATE POLICY "fit_check_votes: read own or creator" ON "public"."fit_check_votes" FOR SELECT TO "authenticated" USING ((("voter_id" = ( SELECT "auth"."uid"() AS "uid")) OR (EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE (("f"."id" = "fit_check_votes"."fit_check_id") AND ("f"."creator_id" = ( SELECT "auth"."uid"() AS "uid")))))));



ALTER TABLE "public"."fit_check_worn_looks" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."fit_checks" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fit_checks: delete own" ON "public"."fit_checks" FOR DELETE TO "authenticated" USING (("creator_id" = "auth"."uid"()));



CREATE POLICY "fit_checks: insert own" ON "public"."fit_checks" FOR INSERT TO "authenticated" WITH CHECK (("creator_id" = "auth"."uid"()));



CREATE POLICY "fit_checks: read (published audience or owner)" ON "public"."fit_checks" FOR SELECT TO "authenticated" USING ((("creator_id" = "auth"."uid"()) OR (("status" <> 'draft'::"text") AND "public"."can_view_audience"("creator_id", "audience", "group_id"))));



CREATE POLICY "fit_checks: update own" ON "public"."fit_checks" FOR UPDATE TO "authenticated" USING (("creator_id" = "auth"."uid"())) WITH CHECK (("creator_id" = "auth"."uid"()));



CREATE POLICY "fr_read" ON "public"."friend_requests" FOR SELECT TO "authenticated" USING ((("requester_id" = "auth"."uid"()) OR ("addressee_id" = "auth"."uid"())));



ALTER TABLE "public"."friend_requests" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."friendships" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fs_read" ON "public"."friendships" FOR SELECT TO "authenticated" USING ((("user_low" = "auth"."uid"()) OR ("user_high" = "auth"."uid"())));



ALTER TABLE "public"."group_join_attempts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."group_members" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "group_members: creator joins own group" ON "public"."group_members" FOR INSERT TO "authenticated" WITH CHECK ((("profile_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."groups" "g"
  WHERE (("g"."id" = "group_members"."group_id") AND ("g"."creator_id" = "auth"."uid"()))))));



CREATE POLICY "group_members: leave self or owner removes" ON "public"."group_members" FOR DELETE TO "authenticated" USING ((("profile_id" = "auth"."uid"()) OR (EXISTS ( SELECT 1
   FROM "public"."groups" "g"
  WHERE (("g"."id" = "group_members"."group_id") AND ("g"."creator_id" = "auth"."uid"()))))));



CREATE POLICY "group_members: read (self / same group)" ON "public"."group_members" FOR SELECT TO "authenticated" USING ((("profile_id" = "auth"."uid"()) OR "public"."is_group_member"("group_id")));



ALTER TABLE "public"."groups" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "groups: delete own" ON "public"."groups" FOR DELETE TO "authenticated" USING (("creator_id" = "auth"."uid"()));



CREATE POLICY "groups: insert own" ON "public"."groups" FOR INSERT TO "authenticated" WITH CHECK (("creator_id" = "auth"."uid"()));



CREATE POLICY "groups: read (own / member)" ON "public"."groups" FOR SELECT TO "authenticated" USING ((("creator_id" = "auth"."uid"()) OR "public"."is_group_member"("id")));



CREATE POLICY "groups: update own" ON "public"."groups" FOR UPDATE TO "authenticated" USING (("creator_id" = "auth"."uid"())) WITH CHECK (("creator_id" = "auth"."uid"()));



ALTER TABLE "public"."notifications" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "notifications: read own" ON "public"."notifications" FOR SELECT TO "authenticated" USING (("recipient_id" = "auth"."uid"()));



CREATE POLICY "notifications: update own" ON "public"."notifications" FOR UPDATE TO "authenticated" USING (("recipient_id" = "auth"."uid"())) WITH CHECK (("recipient_id" = "auth"."uid"()));



ALTER TABLE "public"."outfits" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "outfits: owner delete" ON "public"."outfits" FOR DELETE TO "authenticated" USING (("owner_id" = "auth"."uid"()));



CREATE POLICY "outfits: owner insert" ON "public"."outfits" FOR INSERT TO "authenticated" WITH CHECK (("owner_id" = "auth"."uid"()));



CREATE POLICY "outfits: owner read" ON "public"."outfits" FOR SELECT TO "authenticated" USING (("owner_id" = "auth"."uid"()));



CREATE POLICY "outfits: owner update" ON "public"."outfits" FOR UPDATE TO "authenticated" USING (("owner_id" = "auth"."uid"())) WITH CHECK (("owner_id" = "auth"."uid"()));



ALTER TABLE "public"."preview_rate_limits" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profile_follows" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profile_follows: delete self" ON "public"."profile_follows" FOR DELETE TO "authenticated" USING (("follower_id" = "auth"."uid"()));



CREATE POLICY "profile_follows: insert self" ON "public"."profile_follows" FOR INSERT TO "authenticated" WITH CHECK ((("follower_id" = "auth"."uid"()) AND (NOT "public"."is_blocked_pair"("following_id"))));



CREATE POLICY "profile_follows: read signed in" ON "public"."profile_follows" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profiles: read (signed in)" ON "public"."profiles" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "profiles: update self" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("id" = "auth"."uid"())) WITH CHECK (("id" = "auth"."uid"()));



CREATE POLICY "reports: reporter creates" ON "public"."content_reports" FOR INSERT TO "authenticated" WITH CHECK (("reporter_id" = "auth"."uid"()));



CREATE POLICY "reports: reporter reads own" ON "public"."content_reports" FOR SELECT TO "authenticated" USING (("reporter_id" = "auth"."uid"()));



CREATE POLICY "visible" ON "public"."fit_check_worn_looks" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."fit_checks" "f"
  WHERE ("f"."id" = "fit_check_worn_looks"."fit_check_id"))));



ALTER TABLE "public"."wardrobe_items" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "wardrobe_items: owner delete" ON "public"."wardrobe_items" FOR DELETE TO "authenticated" USING (("owner_id" = "auth"."uid"()));



CREATE POLICY "wardrobe_items: owner insert" ON "public"."wardrobe_items" FOR INSERT TO "authenticated" WITH CHECK (("owner_id" = "auth"."uid"()));



CREATE POLICY "wardrobe_items: owner read" ON "public"."wardrobe_items" FOR SELECT TO "authenticated" USING (("owner_id" = "auth"."uid"()));



CREATE POLICY "wardrobe_items: owner update" ON "public"."wardrobe_items" FOR UPDATE TO "authenticated" USING (("owner_id" = "auth"."uid"())) WITH CHECK (("owner_id" = "auth"."uid"()));



ALTER TABLE "public"."wardrobe_tryon_jobs" ENABLE ROW LEVEL SECURITY;




ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";





GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";











































































































































































REVOKE ALL ON FUNCTION "public"."block_user"("p_blocked_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."block_user"("p_blocked_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."block_user"("p_blocked_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."bump_comment_count"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."bump_comment_count"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."bump_like_count"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."bump_like_count"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."bump_vote_count"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."bump_vote_count"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."can_view_audience"("p_creator" "uuid", "p_audience" "text", "p_group_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."can_view_audience"("p_creator" "uuid", "p_audience" "text", "p_group_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."can_view_audience"("p_creator" "uuid", "p_audience" "text", "p_group_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."cancel_friend_request"("p_request_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_friend_request"("p_request_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."cancel_friend_request"("p_request_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."claim_fit_check_drafts_for_cleanup_v1"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."claim_fit_check_drafts_for_cleanup_v1"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."claim_fit_check_drafts_for_cleanup_v1"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_fit_check_draft"("p_id" "uuid", "p_caption" "text", "p_group_id" "uuid", "p_occasion" "text", "p_tags" "text"[], "p_vote_prompt" "text", "p_audience" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_fit_check_draft"("p_id" "uuid", "p_caption" "text", "p_group_id" "uuid", "p_occasion" "text", "p_tags" "text"[], "p_vote_prompt" "text", "p_audience" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_fit_check_draft"("p_id" "uuid", "p_caption" "text", "p_group_id" "uuid", "p_occasion" "text", "p_tags" "text"[], "p_vote_prompt" "text", "p_audience" "text") TO "service_role";



GRANT ALL ON TABLE "public"."groups" TO "anon";
GRANT ALL ON TABLE "public"."groups" TO "authenticated";
GRANT ALL ON TABLE "public"."groups" TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_group_with_owner"("p_name" "text", "p_code" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_group_with_owner"("p_name" "text", "p_code" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_group_with_owner"("p_name" "text", "p_code" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."delete_my_account"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_my_account"() TO "service_role";
GRANT ALL ON FUNCTION "public"."delete_my_account"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."device_tokens_enforce_cap"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."device_tokens_enforce_cap"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."fetch_feed_page"("p_group_id" "uuid", "p_sort" "text", "p_offset" integer, "p_limit" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."fetch_feed_page"("p_group_id" "uuid", "p_sort" "text", "p_offset" integer, "p_limit" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."fetch_feed_page"("p_group_id" "uuid", "p_sort" "text", "p_offset" integer, "p_limit" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."find_profiles_by_contact"("p_contact" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."find_profiles_by_contact"("p_contact" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."find_profiles_by_contact"("p_contact" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_fit_check_results"("p_fit_check_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_fit_check_results"("p_fit_check_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_fit_check_results"("p_fit_check_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."get_live_vote_tally"("p_fit_check_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_live_vote_tally"("p_fit_check_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_live_vote_tally"("p_fit_check_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."get_mutual_friend_counts"("p_user_ids" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_mutual_friend_counts"("p_user_ids" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_mutual_friend_counts"("p_user_ids" "uuid"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."group_card_previews_v1"("p_group_ids" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."group_card_previews_v1"("p_group_ids" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."group_card_previews_v1"("p_group_ids" "uuid"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."home_feed_page_v1"("p_limit" integer, "p_before_created_at" timestamp with time zone, "p_before_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."home_feed_page_v1"("p_limit" integer, "p_before_created_at" timestamp with time zone, "p_before_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."home_feed_page_v1"("p_limit" integer, "p_before_created_at" timestamp with time zone, "p_before_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."is_blocked_pair"("p_other" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."is_blocked_pair"("p_other" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."is_blocked_pair"("p_other" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."is_friend_of"("p_other" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."is_friend_of"("p_other" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_friend_of"("p_other" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."is_group_member"("gid" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."is_group_member"("gid" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_group_member"("gid" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."join_group_by_code"("p_code" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."join_group_by_code"("p_code" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."join_group_by_code"("p_code" "text") TO "service_role";



GRANT ALL ON TABLE "public"."wardrobe_items" TO "authenticated";
GRANT ALL ON TABLE "public"."wardrobe_items" TO "service_role";



REVOKE ALL ON FUNCTION "public"."log_wardrobe_wear"("p_item_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."log_wardrobe_wear"("p_item_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."log_wardrobe_wear"("p_item_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."normalize_photo_tags"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."normalize_photo_tags"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."notify_on_comment"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."notify_on_comment"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."notify_on_vote"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."notify_on_vote"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."popular_fit_checks"("p_limit" integer, "p_offset" integer, "p_window_days" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."popular_fit_checks"("p_limit" integer, "p_offset" integer, "p_window_days" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."popular_fit_checks"("p_limit" integer, "p_offset" integer, "p_window_days" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."prevent_claimed_draft_publication"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."prevent_claimed_draft_publication"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."protect_fit_check_counts"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."protect_fit_check_counts"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."publish_fit_check"("p_id" "uuid", "p_duration_seconds" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."publish_fit_check"("p_id" "uuid", "p_duration_seconds" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."publish_fit_check"("p_id" "uuid", "p_duration_seconds" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."register_device_token"("p_token" "text", "p_platform" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."register_device_token"("p_token" "text", "p_platform" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."register_device_token"("p_token" "text", "p_platform" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."remove_vote_notification"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."remove_vote_notification"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."reserve_preview_hit"("p_key" "text", "p_max" integer, "p_window_seconds" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."reserve_preview_hit"("p_key" "text", "p_max" integer, "p_window_seconds" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."reserve_tryon_slot"("p_owner" "uuid", "p_max" integer, "p_window_seconds" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."reserve_tryon_slot"("p_owner" "uuid", "p_max" integer, "p_window_seconds" integer) TO "service_role";



GRANT ALL ON TABLE "public"."friendships" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."friendships" TO "authenticated";
GRANT ALL ON TABLE "public"."friendships" TO "service_role";



REVOKE ALL ON FUNCTION "public"."respond_friend_request"("p_request_id" "uuid", "p_accept" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."respond_friend_request"("p_request_id" "uuid", "p_accept" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."respond_friend_request"("p_request_id" "uuid", "p_accept" boolean) TO "service_role";



GRANT SELECT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT UPDATE("nickname") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("style_preferences") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("avatar_url") ON TABLE "public"."profiles" TO "authenticated";



REVOKE ALL ON FUNCTION "public"."save_onboarding"("p_nickname" "text", "p_style_preferences" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_onboarding"("p_nickname" "text", "p_style_preferences" "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."save_onboarding"("p_nickname" "text", "p_style_preferences" "text"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."save_vote_reason"("p_fit_check_id" "uuid", "p_photo_id" "uuid", "p_reason_tags" "text"[], "p_reason_comment" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_vote_reason"("p_fit_check_id" "uuid", "p_photo_id" "uuid", "p_reason_tags" "text"[], "p_reason_comment" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."save_vote_reason"("p_fit_check_id" "uuid", "p_photo_id" "uuid", "p_reason_tags" "text"[], "p_reason_comment" "text") TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."friend_requests" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."friend_requests" TO "authenticated";
GRANT ALL ON TABLE "public"."friend_requests" TO "service_role";



REVOKE ALL ON FUNCTION "public"."send_friend_request"("p_addressee_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."send_friend_request"("p_addressee_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."send_friend_request"("p_addressee_id" "uuid") TO "service_role";



GRANT ALL ON TABLE "public"."content_reports" TO "service_role";
GRANT SELECT,INSERT ON TABLE "public"."content_reports" TO "authenticated";



REVOKE ALL ON FUNCTION "public"."submit_content_report"("p_fit_check_id" "uuid", "p_comment_id" "uuid", "p_reported_user_id" "uuid", "p_reason" "text", "p_details" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_content_report"("p_fit_check_id" "uuid", "p_comment_id" "uuid", "p_reported_user_id" "uuid", "p_reason" "text", "p_details" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."submit_content_report"("p_fit_check_id" "uuid", "p_comment_id" "uuid", "p_reported_user_id" "uuid", "p_reason" "text", "p_details" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."sync_fit_check_audience"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."sync_fit_check_audience"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."terminate_fit_check"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."terminate_fit_check"("p_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."terminate_fit_check"("p_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."touch_outfit"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."touch_outfit"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."touch_tryon_poll"("p_job_id" "text", "p_owner" "uuid", "p_min_interval_seconds" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."touch_tryon_poll"("p_job_id" "text", "p_owner" "uuid", "p_min_interval_seconds" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."touch_wardrobe_item"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."touch_wardrobe_item"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."unblock_user"("p_blocked_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."unblock_user"("p_blocked_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."unblock_user"("p_blocked_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."validate_draft_photo"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."validate_draft_photo"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."validate_fit_check_activity"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."validate_fit_check_activity"() TO "service_role";
























GRANT ALL ON TABLE "public"."blocked_users" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."blocked_users" TO "authenticated";
GRANT ALL ON TABLE "public"."blocked_users" TO "service_role";



GRANT ALL ON TABLE "public"."catalog_items" TO "service_role";
GRANT SELECT ON TABLE "public"."catalog_items" TO "authenticated";



GRANT ALL ON TABLE "public"."contact_lookup_attempts" TO "service_role";



GRANT ALL ON TABLE "public"."device_tokens" TO "anon";
GRANT ALL ON TABLE "public"."device_tokens" TO "authenticated";
GRANT ALL ON TABLE "public"."device_tokens" TO "service_role";



GRANT ALL ON TABLE "public"."feed_events" TO "authenticated";
GRANT ALL ON TABLE "public"."feed_events" TO "service_role";



GRANT ALL ON TABLE "public"."fit_check_bookmarks" TO "service_role";
GRANT SELECT,INSERT,DELETE ON TABLE "public"."fit_check_bookmarks" TO "authenticated";



GRANT ALL ON TABLE "public"."fit_check_comments" TO "anon";
GRANT ALL ON TABLE "public"."fit_check_comments" TO "authenticated";
GRANT ALL ON TABLE "public"."fit_check_comments" TO "service_role";



GRANT ALL ON TABLE "public"."fit_check_likes" TO "service_role";
GRANT SELECT,INSERT,DELETE ON TABLE "public"."fit_check_likes" TO "authenticated";



GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."fit_check_photos" TO "anon";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."fit_check_photos" TO "authenticated";
GRANT ALL ON TABLE "public"."fit_check_photos" TO "service_role";



GRANT ALL ON TABLE "public"."fit_check_votes" TO "anon";
GRANT ALL ON TABLE "public"."fit_check_votes" TO "authenticated";
GRANT ALL ON TABLE "public"."fit_check_votes" TO "service_role";



GRANT ALL ON TABLE "public"."fit_check_worn_looks" TO "service_role";
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."fit_check_worn_looks" TO "authenticated";



GRANT SELECT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."fit_checks" TO "anon";
GRANT SELECT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."fit_checks" TO "authenticated";
GRANT ALL ON TABLE "public"."fit_checks" TO "service_role";



GRANT ALL ON TABLE "public"."group_join_attempts" TO "service_role";



GRANT ALL ON TABLE "public"."group_members" TO "anon";
GRANT ALL ON TABLE "public"."group_members" TO "authenticated";
GRANT ALL ON TABLE "public"."group_members" TO "service_role";



GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."notifications" TO "anon";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."notifications" TO "authenticated";
GRANT ALL ON TABLE "public"."notifications" TO "service_role";



GRANT UPDATE("is_read") ON TABLE "public"."notifications" TO "authenticated";



GRANT ALL ON TABLE "public"."outfits" TO "service_role";
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."outfits" TO "authenticated";



GRANT ALL ON TABLE "public"."preview_rate_limits" TO "service_role";



GRANT ALL ON TABLE "public"."profile_follows" TO "authenticated";
GRANT ALL ON TABLE "public"."profile_follows" TO "service_role";



GRANT ALL ON TABLE "public"."wardrobe_tryon_jobs" TO "service_role";









ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";































