-- Remove leftover write privileges from signed-out users (anon).
-- Every RLS policy targets `authenticated`, so anon writes are already refused
-- today; these grants were a latent risk if a policy were ever written for
-- `public`. TRUNCATE also bypasses RLS entirely (not reachable via PostgREST,
-- but it should not be granted). SELECT is left as is: anon still gets no rows.
-- Additive in effect (privileges only, no schema change).
-- Rollback: supabase/rollback/20261206000300_revoke_anon_table_writes.sql

revoke insert, update, delete, truncate, references, trigger on
    public.blocked_users,
    public.device_tokens,
    public.fit_check_comments,
    public.fit_check_photos,
    public.fit_check_votes,
    public.fit_checks,
    public.friend_requests,
    public.friendships,
    public.group_members,
    public.groups,
    public.notifications
from anon;
