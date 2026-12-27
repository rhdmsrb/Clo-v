-- Rollback for 20261206000300_revoke_anon_table_writes.sql
-- Restores exactly the anon privileges recorded on the live database on 2026-12-06.

grant insert, update, delete, truncate, references, trigger on
    public.blocked_users,
    public.device_tokens,
    public.fit_check_comments,
    public.fit_check_votes,
    public.friendships,
    public.group_members,
    public.groups
to anon;

grant insert, delete, truncate, references, trigger on
    public.fit_check_photos,
    public.notifications
to anon;

grant delete, truncate, references, trigger on public.fit_checks to anon;

grant truncate, references, trigger on public.friend_requests to anon;
