-- Reflect: fresh-project baseline schema
-- Apply ONLY to the new, empty Reflect Supabase project.
-- This migration is intentionally independent of the old Behind the Code schema.
-- It creates private user-owned data tables and does not expose public content.

begin;

create extension if not exists pgcrypto with schema extensions;

-- Private profile: one row per Supabase Auth user.
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Private journal entries.
create table public.journal_entries (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null default '',
  content text not null default '',
  entry_date date not null default current_date,
  is_favorite boolean not null default false,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index journal_entries_user_date_idx
  on public.journal_entries (user_id, entry_date desc, created_at desc);
create index journal_entries_user_updated_idx
  on public.journal_entries (user_id, updated_at desc);

-- One mood record per user per calendar day.
create table public.moods (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  recorded_on date not null default current_date,
  mood text not null check (mood in ('awful', 'bad', 'okay', 'good', 'great')),
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint moods_one_per_user_per_day unique (user_id, recorded_on)
);

create index moods_user_date_idx on public.moods (user_id, recorded_on desc);

-- Tags are private and unique per user, case-insensitively.
create table public.tags (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 1 and 40),
  created_at timestamptz not null default now()
);

create unique index tags_user_name_unique
  on public.tags (user_id, lower(trim(name)));

-- The policies below ensure both linked records belong to the same user.
create table public.entry_tags (
  entry_id uuid not null references public.journal_entries(id) on delete cascade,
  tag_id uuid not null references public.tags(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (entry_id, tag_id)
);

create index entry_tags_tag_idx on public.entry_tags (tag_id);

-- Shared updated_at trigger function.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = pg_catalog.now();
  return new;
end;
$$;

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();
create trigger journal_entries_set_updated_at
  before update on public.journal_entries
  for each row execute function public.set_updated_at();
create trigger moods_set_updated_at
  before update on public.moods
  for each row execute function public.set_updated_at();

-- Create a private profile automatically after successful Auth sign-up.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(
      nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
      nullif(trim(new.raw_user_meta_data ->> 'name'), ''),
      ''
    )
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Enable RLS on every user-owned table.
alter table public.profiles enable row level security;
alter table public.journal_entries enable row level security;
alter table public.moods enable row level security;
alter table public.tags enable row level security;
alter table public.entry_tags enable row level security;

-- Authenticated users receive table privileges; RLS still limits every row.
grant select, insert, update, delete on public.profiles to authenticated;
grant select, insert, update, delete on public.journal_entries to authenticated;
grant select, insert, update, delete on public.moods to authenticated;
grant select, insert, update, delete on public.tags to authenticated;
grant select, insert, update, delete on public.entry_tags to authenticated;

create policy profiles_select_own on public.profiles
  for select to authenticated using ((select auth.uid()) = id);
create policy profiles_insert_own on public.profiles
  for insert to authenticated with check ((select auth.uid()) = id);
create policy profiles_update_own on public.profiles
  for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);
create policy profiles_delete_own on public.profiles
  for delete to authenticated using ((select auth.uid()) = id);

create policy journal_entries_select_own on public.journal_entries
  for select to authenticated using ((select auth.uid()) = user_id);
create policy journal_entries_insert_own on public.journal_entries
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy journal_entries_update_own on public.journal_entries
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy journal_entries_delete_own on public.journal_entries
  for delete to authenticated using ((select auth.uid()) = user_id);

create policy moods_select_own on public.moods
  for select to authenticated using ((select auth.uid()) = user_id);
create policy moods_insert_own on public.moods
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy moods_update_own on public.moods
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy moods_delete_own on public.moods
  for delete to authenticated using ((select auth.uid()) = user_id);

create policy tags_select_own on public.tags
  for select to authenticated using ((select auth.uid()) = user_id);
create policy tags_insert_own on public.tags
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy tags_update_own on public.tags
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy tags_delete_own on public.tags
  for delete to authenticated using ((select auth.uid()) = user_id);

create policy entry_tags_select_own on public.entry_tags
  for select to authenticated using (
    exists (
      select 1
      from public.journal_entries e
      join public.tags t on t.id = entry_tags.tag_id
      where e.id = entry_tags.entry_id
        and e.user_id = (select auth.uid())
        and t.user_id = (select auth.uid())
    )
  );
create policy entry_tags_insert_own on public.entry_tags
  for insert to authenticated with check (
    exists (
      select 1
      from public.journal_entries e
      join public.tags t on t.id = entry_tags.tag_id
      where e.id = entry_tags.entry_id
        and e.user_id = (select auth.uid())
        and t.user_id = (select auth.uid())
    )
  );
create policy entry_tags_delete_own on public.entry_tags
  for delete to authenticated using (
    exists (
      select 1
      from public.journal_entries e
      join public.tags t on t.id = entry_tags.tag_id
      where e.id = entry_tags.entry_id
        and e.user_id = (select auth.uid())
        and t.user_id = (select auth.uid())
    )
  );

commit;
