-- Security attack suite. Run on a DISPOSABLE database only: it seeds users and posts.
-- Load 00_snapshot_bootstrap.sql + 05_storage_stub.sql, the live schema snapshot, then this file (see README).
-- Users: A = attacker, B = victim, C = bystander. Runs as superuser; each probe
-- switches to the anon/authenticated role with a forged JWT subject, like PostgREST.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
set client_min_messages = warning;

create table if not exists public.t_results(n serial, label text, ok boolean, detail text);
truncate public.t_results;

-- Run SQL as a role/user; returns 'OK:<rowcount>' or 'ERR:<message>'.
create or replace function public.t_run(p_user uuid, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare v_rows bigint; v_out text;
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  execute format('set local role %I', p_role);
  begin
    execute p_sql;
    get diagnostics v_rows = row_count;
    v_out := 'OK:' || v_rows;
  exception when others then
    v_out := 'ERR:' || sqlerrm;
  end;
  reset role;
  return v_out;
end $$;

-- Run a scalar query as a role/user.
create or replace function public.t_val(p_user uuid, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  execute format('set local role %I', p_role);
  begin
    execute p_sql into v;
  exception when others then
    v := 'ERR:' || sqlerrm;
  end;
  reset role;
  return v;
end $$;

create or replace function public.t_check(p_label text, p_ok boolean, p_detail text default null)
returns void language sql as $$ insert into public.t_results(label, ok, detail) values (p_label, coalesce(p_ok, false), p_detail) $$;

-- ---------- Seed (triggers off) ----------
set session_replication_role = replica;
\set A '''aaaaaaaa-0000-0000-0000-000000000001'''
\set B '''bbbbbbbb-0000-0000-0000-000000000002'''
\set C '''cccccccc-0000-0000-0000-000000000003'''
insert into auth.users(id, email, phone) values (:A, 'a@x.test', null), (:B, 'b@x.test', '+15550001111'), (:C, 'c@x.test', null);
insert into public.profiles(id, nickname) values (:A, 'attacker'), (:B, 'victim'), (:C, 'bystander');

-- B: public live post P1 (2 photos), friends-only live post P2, draft P3, group G with post P4.
insert into public.groups(id, name, creator_id, invite_code) values ('99999999-0000-0000-0000-000000000009', 'B group', :B, 'SECRET');
insert into public.group_members(group_id, profile_id) values ('99999999-0000-0000-0000-000000000009', :B);
insert into public.fit_checks(id, creator_id, status, audience, expires_at) values
  ('11111111-0000-0000-0000-000000000001', :B, 'live', 'public',  now() + interval '1 hour'),
  ('22222222-0000-0000-0000-000000000002', :B, 'live', 'friends', now() + interval '1 hour'),
  ('33333333-0000-0000-0000-000000000003', :B, 'draft', 'public', null);
insert into public.fit_checks(id, creator_id, status, audience, group_id, expires_at) values
  ('44444444-0000-0000-0000-000000000004', :B, 'live', 'group', '99999999-0000-0000-0000-000000000009', now() + interval '1 hour');
-- C: public live post P5 (to test cross-post photo ids).
insert into public.fit_checks(id, creator_id, status, audience, expires_at) values
  ('55555555-0000-0000-0000-000000000005', :C, 'live', 'public', now() + interval '1 hour');
insert into public.fit_check_photos(id, fit_check_id, image_url, position) values
  ('a1000000-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002/11111111-0000-0000-0000-000000000001/1.jpg', 1),
  ('a1000000-0000-0000-0000-000000000002', '11111111-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002/11111111-0000-0000-0000-000000000001/2.jpg', 2),
  ('a2000000-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000002/22222222-0000-0000-0000-000000000002/1.jpg', 1),
  ('a5000000-0000-0000-0000-000000000001', '55555555-0000-0000-0000-000000000005', 'cccccccc-0000-0000-0000-000000000003/55555555-0000-0000-0000-000000000005/1.jpg', 1);
insert into public.wardrobe_items(owner_id, image_url, category) select :B, 'bbbbbbbb-0000-0000-0000-000000000002/1.jpg', 'top';
-- C votes on P1 so there is a voter identity to protect.
insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('11111111-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', :C);
-- B comments on C's post, so block filtering of comments can be checked.
insert into public.fit_check_comments(fit_check_id, commenter_id, body) values ('55555555-0000-0000-0000-000000000005', :B, 'nice');
-- Triggers are off here, so set is_public the way sync_fit_check_audience would.
update public.fit_checks set is_public = (audience = 'public');

set session_replication_role = origin;

-- ---------- Signed-out (anon) ----------
select t_check('anon sees no posts', t_val(null, 'select count(*) from public.fit_checks', 'anon') in ('0') or t_val(null, 'select count(*) from public.fit_checks', 'anon') like 'ERR:%', t_val(null, 'select count(*) from public.fit_checks', 'anon'));
select t_check('anon sees no profiles', t_val(null, 'select count(*) from public.profiles', 'anon') like 'ERR:%' or t_val(null, 'select count(*) from public.profiles', 'anon') = '0', t_val(null, 'select count(*) from public.profiles', 'anon'));
select t_check('anon cannot create a group', t_run(null, $q$insert into public.groups(name, creator_id, invite_code) values ('x', 'bbbbbbbb-0000-0000-0000-000000000002', 'ANON01')$q$, 'anon') like 'ERR:%', t_run(null, $q$insert into public.groups(name, creator_id, invite_code) values ('x', 'bbbbbbbb-0000-0000-0000-000000000002', 'ANON01')$q$, 'anon'));
select t_check('anon cannot insert a block row', t_run(null, $q$insert into public.blocked_users values ('bbbbbbbb-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000003')$q$, 'anon') like 'ERR:%');
select t_check('anon cannot forge a friendship', t_run(null, $q$insert into public.friendships(user_low, user_high) values ('aaaaaaaa-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002')$q$, 'anon') like 'ERR:%');
select t_check('anon cannot delete posts', t_run(null, 'delete from public.fit_checks', 'anon') in ('OK:0') or t_run(null, 'delete from public.fit_checks', 'anon') like 'ERR:%');
select t_check('anon cannot cast a vote', t_run(null, $q$insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('11111111-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001')$q$, 'anon') like 'ERR:%');
select t_check('anon cannot call any RPC (publish)', t_run(null, $q$select public.publish_fit_check('33333333-0000-0000-0000-000000000003', 3600)$q$, 'anon') like 'ERR:%');

-- ---------- Audience and drafts ----------
select t_check('A sees B public post', t_val(:A, $q$select count(*) from public.fit_checks where id = '11111111-0000-0000-0000-000000000001'$q$) = '1');
select t_check('A cannot see B friends-only post', t_val(:A, $q$select count(*) from public.fit_checks where id = '22222222-0000-0000-0000-000000000002'$q$) = '0');
select t_check('A cannot see B friends-only photos', t_val(:A, $q$select count(*) from public.fit_check_photos where fit_check_id = '22222222-0000-0000-0000-000000000002'$q$) = '0');
select t_check('A cannot see B group post', t_val(:A, $q$select count(*) from public.fit_checks where id = '44444444-0000-0000-0000-000000000004'$q$) = '0');
select t_check('A cannot see B draft', t_val(:A, $q$select count(*) from public.fit_checks where id = '33333333-0000-0000-0000-000000000003'$q$) = '0');
select t_check('A cannot vote on friends-only post', t_run(:A, $q$insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('22222222-0000-0000-0000-000000000002', 'a2000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001')$q$) like 'ERR:%');
select t_check('A cannot comment on friends-only post', t_run(:A, $q$insert into public.fit_check_comments(fit_check_id, commenter_id, body) values ('22222222-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000001', 'hi')$q$) like 'ERR:%');
select t_check('A cannot add a photo to B draft', t_run(:A, $q$insert into public.fit_check_photos(fit_check_id, image_url, position) values ('33333333-0000-0000-0000-000000000003', 'aaaaaaaa-0000-0000-0000-000000000001/x/1.jpg', 1)$q$) like 'ERR:%');
select t_check('A cannot publish B draft', t_run(:A, $q$select public.publish_fit_check('33333333-0000-0000-0000-000000000003', 3600)$q$) like 'ERR:%');
select t_check('A cannot end B live post', t_run(:A, $q$select public.terminate_fit_check('11111111-0000-0000-0000-000000000001')$q$) like 'ERR:%');
select t_check('A cannot delete B post', t_run(:A, $q$delete from public.fit_checks where id = '11111111-0000-0000-0000-000000000001'$q$) = 'OK:0');
select t_check('A cannot draft into a group they are not in', t_run(:A, $q$select public.create_fit_check_draft('66666666-0000-0000-0000-000000000006', null, '99999999-0000-0000-0000-000000000009')$q$) like 'ERR:%');
select t_check('A cannot hijack B draft id via create_fit_check_draft', t_run(:A, $q$select public.create_fit_check_draft('33333333-0000-0000-0000-000000000003')$q$) like 'ERR:%');

-- ---------- Votes ----------
select t_check('A cannot read who voted on B post', t_val(:A, $q$select count(*) from public.fit_check_votes where fit_check_id = '11111111-0000-0000-0000-000000000001'$q$) = '0');
select t_check('A cannot see live tally before voting', t_val(:A, $q$select count(*) from public.get_live_vote_tally('11111111-0000-0000-0000-000000000001')$q$) = '0');
select t_check('A cannot see final results of a live post', t_val(:A, $q$select count(*) from public.get_fit_check_results('11111111-0000-0000-0000-000000000001')$q$) = '0');
select t_check('A cannot vote with a photo from another post', t_run(:A, $q$insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('11111111-0000-0000-0000-000000000001', 'a5000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001')$q$) like 'ERR:%');
select t_check('A cannot vote as someone else', t_run(:A, $q$insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('11111111-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000003')$q$) like 'ERR:%');
select t_check('A can vote on B public post (sanity)', t_run(:A, $q$insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('11111111-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000001')$q$) = 'OK:1');
select t_check('A cannot vote twice', t_run(:A, $q$insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('11111111-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001')$q$) like 'ERR:%');
select t_check('A cannot change their vote row (no UPDATE path)', t_run(:A, $q$update public.fit_check_votes set photo_id = 'a1000000-0000-0000-0000-000000000001' where voter_id = 'aaaaaaaa-0000-0000-0000-000000000001'$q$) in ('OK:0') or t_run(:A, $q$update public.fit_check_votes set photo_id = 'a1000000-0000-0000-0000-000000000001' where voter_id = 'aaaaaaaa-0000-0000-0000-000000000001'$q$) like 'ERR:%');
select t_check('A cannot inflate vote_count', t_run(:A, $q$update public.fit_checks set vote_count = 9999 where id = '11111111-0000-0000-0000-000000000001'$q$) like 'ERR:%' or t_run(:A, $q$update public.fit_checks set vote_count = 9999 where id = '11111111-0000-0000-0000-000000000001'$q$) = 'OK:0');
select t_check('A cannot inflate vote_count on own post', t_run(:A, $q$update public.fit_checks set vote_count = 9999 where creator_id = 'aaaaaaaa-0000-0000-0000-000000000001'$q$) like 'ERR:%');
select t_check('A cannot vote on own post', (select t_run(:A, $q$select public.create_fit_check_draft('77777777-0000-0000-0000-000000000007')$q$)) like 'OK:%'
  and t_run(:A, $q$insert into public.fit_check_photos(id, fit_check_id, image_url, position) values ('a7000000-0000-0000-0000-000000000001','77777777-0000-0000-0000-000000000007','aaaaaaaa-0000-0000-0000-000000000001/77777777-0000-0000-0000-000000000007/1.jpg',1)$q$) = 'OK:1'
  and t_run(null, $q$update public.fit_checks set status='live', expires_at=now()+interval '1 hour' where id='77777777-0000-0000-0000-000000000007'$q$, 'postgres') = 'OK:1'
  and t_run(:A, $q$insert into public.fit_check_votes(fit_check_id, photo_id, voter_id) values ('77777777-0000-0000-0000-000000000007', 'a7000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001')$q$) like 'ERR:%');

-- ---------- Profiles, wardrobe, notifications, groups ----------
select t_check('A cannot rename B', t_run(:A, $q$update public.profiles set nickname = 'pwned' where id = 'bbbbbbbb-0000-0000-0000-000000000002'$q$) = 'OK:0');
select t_check('A cannot point avatar at B folder', t_run(:A, $q$update public.profiles set avatar_url = 'https://exbozksjwpyvstqhcyqy.supabase.co/storage/v1/object/public/avatars/bbbbbbbb-0000-0000-0000-000000000002/a.jpg' where id = 'aaaaaaaa-0000-0000-0000-000000000001'$q$) like 'ERR:%');
select t_check('A cannot change own account_code', t_run(:A, $q$update public.profiles set account_code = 'ADMIN' where id = 'aaaaaaaa-0000-0000-0000-000000000001'$q$) like 'ERR:%');
select t_check('A cannot read B wardrobe', t_val(:A, $q$select count(*) from public.wardrobe_items$q$) = '0');
select t_check('A cannot read B notifications', t_val(:A, $q$select count(*) from public.notifications where recipient_id = 'bbbbbbbb-0000-0000-0000-000000000002'$q$) = '0');
select t_check('A cannot forge a notification', t_run(:A, $q$insert into public.notifications(recipient_id, actor_id, type) values ('bbbbbbbb-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000003', 'vote')$q$) like 'ERR:%');
select t_check('A cannot read B group or its invite code', t_val(:A, $q$select count(*) from public.groups$q$) = '0');
select t_check('A cannot add self to B group directly', t_run(:A, $q$insert into public.group_members(group_id, profile_id) values ('99999999-0000-0000-0000-000000000009', 'aaaaaaaa-0000-0000-0000-000000000001')$q$) like 'ERR:%');
select t_check('A cannot list B group members', t_val(:A, $q$select count(*) from public.group_members$q$) = '0');
select t_check('A cannot forge a friendship (signed in)', t_run(:A, $q$insert into public.friendships(user_low, user_high) values ('aaaaaaaa-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002')$q$) like 'ERR:%');
select t_check('A cannot accept a request addressed to C', t_run(:B, $q$select public.send_friend_request('cccccccc-0000-0000-0000-000000000003')$q$) like 'OK:%'
  and t_run(:A, $q$select public.respond_friend_request((select id from public.friend_requests limit 1), true)$q$) like 'ERR:%');
select t_check('A cannot read others'' block lists', t_val(:A, $q$select count(*) from public.blocked_users$q$) = '0');
select t_check('Invite code guessing is rate limited', (select bool_or(r like 'ERR:Too many%') from (select t_run(:A, $q$select public.join_group_by_code('ZZZZZ9')$q$) r from generate_series(1, 25)) s));

-- ---------- Blocks ----------
select t_run(:B, $q$select public.block_user('aaaaaaaa-0000-0000-0000-000000000001')$q$);
select t_check('Blocked A cannot see B public post', t_val(:A, $q$select count(*) from public.fit_checks where id = '11111111-0000-0000-0000-000000000001'$q$) = '0');
select t_check('Blocked A cannot comment on B post', t_run(:A, $q$insert into public.fit_check_comments(fit_check_id, commenter_id, body) values ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'hi')$q$) like 'ERR:%');
select t_check('Blocked A cannot like B post', t_run(:A, $q$insert into public.fit_check_likes(fit_check_id, user_id) values ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001')$q$) like 'ERR:%');
select t_check('Blocked A cannot follow B', t_run(:A, $q$insert into public.profile_follows(follower_id, following_id) values ('aaaaaaaa-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002')$q$) like 'ERR:%');
select t_check('Blocked A cannot friend-request B', t_run(:A, $q$select public.send_friend_request('bbbbbbbb-0000-0000-0000-000000000002')$q$) like 'ERR:%');
select t_check('A cannot read B block row', t_val(:A, $q$select count(*) from public.blocked_users$q$) = '0');
-- Block oracle (20261206000400): the helpers are not callable, but blocks still apply.
select t_check('A cannot ask is_blocked_pair whether B blocked them', t_val(:A, $q$select public.is_blocked_pair('bbbbbbbb-0000-0000-0000-000000000002')::text$q$) like 'ERR:permission denied%');
select t_check('A cannot use can_view_audience as a block oracle', t_val(:A, $q$select public.can_view_audience('bbbbbbbb-0000-0000-0000-000000000002', 'public', null)::text$q$) like 'ERR:permission denied%');
select t_check('Popular feed works and hides the blocker from A',
  t_val(:A, $q$select (bool_or(id = '55555555-0000-0000-0000-000000000005') and not bool_or(id = '11111111-0000-0000-0000-000000000001'))::text from public.popular_fit_checks()$q$) = 'true',
  t_val(:A, $q$select string_agg(id::text, ',' order by id) from public.popular_fit_checks()$q$));
select t_check('Popular feed still shows B posts to C', t_val(:C, $q$select count(*) from public.popular_fit_checks() where id = '11111111-0000-0000-0000-000000000001'$q$) = '1');
select t_check('Blocked A cannot read B comments', t_val(:A, $q$select count(*) from public.fit_check_comments where commenter_id = 'bbbbbbbb-0000-0000-0000-000000000002'$q$) = '0');
select t_check('C can read B comments', t_val(:C, $q$select count(*) from public.fit_check_comments where commenter_id = 'bbbbbbbb-0000-0000-0000-000000000002'$q$) = '1');

-- ---------- Fixed issues (20261206000100-400) and the flows they must keep working ----------
select t_run(:B, $q$select public.unblock_user('aaaaaaaa-0000-0000-0000-000000000001')$q$);
select t_check('After unblocking, A sees B public post again', t_val(:A, $q$select count(*) from public.fit_checks where id = '11111111-0000-0000-0000-000000000001'$q$) = '1');
-- Device tokens: no takeover of a fresh token owned by someone else.
select t_run(:B, $q$select public.register_device_token('VICTIM-APNS-TOKEN')$q$);
select t_check('B can re-register own token', t_run(:B, $q$select public.register_device_token('VICTIM-APNS-TOKEN')$q$) like 'OK:%');
select t_check('A cannot take over B fresh device token', t_run(:A, $q$select public.register_device_token('VICTIM-APNS-TOKEN')$q$) like 'ERR:This device is registered%'
);
select t_check('B still owns the token after the attempt', (select user_id::text from public.device_tokens where token = 'VICTIM-APNS-TOKEN') = 'bbbbbbbb-0000-0000-0000-000000000002');
select t_check('Switching accounts works after sign-out deletes the token',
  t_run(:B, $q$delete from public.device_tokens where token = 'VICTIM-APNS-TOKEN'$q$) = 'OK:1'
  and t_run(:C, $q$select public.register_device_token('VICTIM-APNS-TOKEN')$q$) like 'OK:%');
update public.device_tokens set updated_at = now() - interval '31 days' where token = 'VICTIM-APNS-TOKEN';
-- Two statements: a subquery in the same statement would read the pre-call snapshot.
select t_check('A stale token (sign-out delete lost) can be reclaimed', t_run(:B, $q$select public.register_device_token('VICTIM-APNS-TOKEN')$q$) like 'OK:%');
select t_check('The reclaimed token belongs to the new account', (select user_id::text from public.device_tokens where token = 'VICTIM-APNS-TOKEN') = 'bbbbbbbb-0000-0000-0000-000000000002');

-- Friend requests: send/cancel loops are capped per person and per hour.
delete from public.notifications where recipient_id = :B;
select t_run(:A, $q$select public.send_friend_request('bbbbbbbb-0000-0000-0000-000000000002'); select public.cancel_friend_request((select id from public.friend_requests where requester_id = 'aaaaaaaa-0000-0000-0000-000000000001' and status = 'pending'))$q$) from generate_series(1, 30);
select t_check('Send/cancel loops notify the same person at most 3 times a day', (select count(*) from public.notifications where recipient_id = :B and type = 'friend_request') <= 3,
  (select count(*) from public.notifications where recipient_id = :B and type = 'friend_request') || ' friend_request notifications to B after 30 send/cancel loops');
select t_check('The per-person limit gives a readable error', t_run(:A, $q$select public.send_friend_request('bbbbbbbb-0000-0000-0000-000000000002')$q$) like 'ERR:You''ve sent this person several requests today%');
insert into auth.users(id) select ('dddddddd-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid from generate_series(1, 31) g;
insert into public.profiles(id, nickname) select ('dddddddd-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'user' || g from generate_series(1, 31) g;
select t_check('Requests are capped at 30 an hour', (select bool_or(r like 'ERR:Too many friend requests%') from (
  select t_run(:A, format('select public.send_friend_request(%L)', ('dddddddd-0000-0000-0000-' || lpad(g::text, 12, '0')))) r from generate_series(1, 31) g) s));
select t_check('A normal friend request still works', t_run(:C, $q$select public.send_friend_request('dddddddd-0000-0000-0000-000000000001')$q$) like 'OK:%');

-- Signed-out users hold no write privileges.
select t_check('anon has no table write grants', not exists (
  select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and c.relname not like 't\_%'
     and (has_table_privilege('anon', c.oid, 'INSERT') or has_table_privilege('anon', c.oid, 'UPDATE')
       or has_table_privilege('anon', c.oid, 'DELETE') or has_table_privilege('anon', c.oid, 'TRUNCATE'))),
  (select string_agg(c.relname, ', ') from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and c.relname not like 't\_%'
      and (has_table_privilege('anon', c.oid, 'INSERT') or has_table_privilege('anon', c.oid, 'UPDATE')
        or has_table_privilege('anon', c.oid, 'DELETE') or has_table_privilege('anon', c.oid, 'TRUNCATE'))));

-- ---------- Report ----------
select case when ok then 'PASS  ' else 'FAIL  ' end || label || coalesce('  [' || detail || ']', '') from public.t_results order by n;
select (select count(*) from public.t_results where ok) || ' passed, ' || (select count(*) from public.t_results where not ok) || ' failed';
