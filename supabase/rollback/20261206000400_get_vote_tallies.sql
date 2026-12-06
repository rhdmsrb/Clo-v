-- Rollback for 20261206000400_get_vote_tallies.sql. Idempotent.
-- The app falls back to one get_live_vote_tally call per voted post when this is gone.
drop function if exists public.get_vote_tallies(uuid[]);
