-- Local-only stubs on top of 00_snapshot_bootstrap.sql, needed to load a full live
-- schema dump (find_profiles_by_contact reads auth.users.phone; publish and account
-- deletion read storage.objects). Disposable clusters only.
alter table auth.users add column if not exists phone text;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'postgres') then create role postgres; end if; end $$;
create schema if not exists storage;
create table if not exists storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text, owner uuid);
grant usage on schema storage to authenticated, anon, service_role;
grant select on storage.objects to authenticated, anon;
