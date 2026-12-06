-- Rollback for supabase/migrations/20261206000100_trending_tags.sql
drop function if exists public.trending_tags(integer, integer);
