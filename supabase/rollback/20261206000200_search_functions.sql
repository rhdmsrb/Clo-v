-- Rollback for supabase/migrations/20261206000200_search_functions.sql
drop function if exists public.search_people(text, integer);
drop function if exists public.search_tags(text, integer);
drop function if exists public.search_fit_checks(text, text, text, integer, integer);
drop function if exists public.search_like_pattern(text);
