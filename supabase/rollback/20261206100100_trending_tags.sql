-- Rollback for supabase/migrations/20261206100100_trending_tags.sql
drop function if exists public.trending_tags(integer, integer);
