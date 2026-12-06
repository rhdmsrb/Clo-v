-- Saved outfits ("looks"), moved off the device so they survive reinstalls and can be
-- reused by the outfit builder, the collage canvas and the AI stylist.
-- Owner-only, like wardrobe_items; removed with the profile (account deletion cascades).
begin;

create table public.outfits (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 60),
  occasion text not null default 'Everyday' check (char_length(occasion) between 1 and 40),
  item_ids uuid[] not null check (cardinality(item_ids) between 1 and 12),
  -- Collage placement per piece (Phase 3); empty until a collage is arranged.
  layout jsonb not null default '{}'::jsonb check (jsonb_typeof(layout) = 'object'),
  background text check (background is null or char_length(background) <= 40),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index outfits_owner_created_idx on public.outfits (owner_id, created_at desc);

create function public.touch_outfit() returns trigger
language plpgsql
set search_path = ''
as $$ begin new.updated_at = now(); return new; end; $$;
revoke all on function public.touch_outfit() from public, anon, authenticated;

create trigger outfits_touch before update on public.outfits
  for each row execute function public.touch_outfit();

alter table public.outfits enable row level security;
revoke all on public.outfits from public, anon, authenticated;
grant select, insert, update, delete on public.outfits to authenticated;

create policy "outfits: owner read" on public.outfits for select to authenticated
  using (owner_id = auth.uid());
create policy "outfits: owner insert" on public.outfits for insert to authenticated
  with check (owner_id = auth.uid());
create policy "outfits: owner update" on public.outfits for update to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy "outfits: owner delete" on public.outfits for delete to authenticated
  using (owner_id = auth.uid());

commit;
