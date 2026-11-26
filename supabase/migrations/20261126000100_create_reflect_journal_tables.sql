-- Reflect additive migration
-- Safe for the existing Behind the Code schema:
--   * Does not alter or delete existing tables, rows, policies, or storage buckets.
--   * Creates only new Reflect-owned tables and objects.
--   * Every new table is private to its owning authenticated user.

create table if not exists public.journal_entries (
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

create index if not exists reflect_journal_entries_user_date_idx
  on public.journal_entries (user_id, entry_date desc, created_at desc);

create index if not exists reflect_journal_entries_user_updated_idx
  on public.journal_entries (user_id, updated_at desc);

create table if not exists public.moods (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  recorded_on date not null default current_date,
  mood text not null check (mood in ('awful', 'bad', 'okay', 'good', 'great')),
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint reflect_moods_one_per_user_per_day unique (user_id, recorded_on)
);

create index if not exists reflect_moods_user_date_idx
  on public.moods (user_id, recorded_on desc);

create table if not exists public.tags (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 1 and 40),
  created_at timestamptz not null default now()
);

create unique index if not exists reflect_tags_user_name_unique
  on public.tags (user_id, lower(trim(name)));

create table if not exists public.entry_tags (
  entry_id uuid not null references public.journal_entries(id) on delete cascade,
  tag_id uuid not null references public.tags(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (entry_id, tag_id)
);

create index if not exists reflect_entry_tags_tag_idx
  on public.entry_tags (tag_id);

create or replace function public.reflect_set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = pg_catalog.now();
  return new;
end;
$$;

drop trigger if exists reflect_journal_entries_updated_at
  on public.journal_entries;
create trigger reflect_journal_entries_updated_at
  before update on public.journal_entries
  for each row execute function public.reflect_set_updated_at();

drop trigger if exists reflect_moods_updated_at
  on public.moods;
create trigger reflect_moods_updated_at
  before update on public.moods
  for each row execute function public.reflect_set_updated_at();

alter table public.journal_entries enable row level security;
alter table public.moods enable row level security;
alter table public.tags enable row level security;
alter table public.entry_tags enable row level security;

grant select, insert, update, delete on public.journal_entries to authenticated;
grant select, insert, update, delete on public.moods to authenticated;
grant select, insert, update, delete on public.tags to authenticated;
grant select, insert, update, delete on public.entry_tags to authenticated;

-- Policies are scoped to Reflect-owned tables and names only.
drop policy if exists reflect_journal_entries_select_own on public.journal_entries;
create policy reflect_journal_entries_select_own
  on public.journal_entries for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists reflect_journal_entries_insert_own on public.journal_entries;
create policy reflect_journal_entries_insert_own
  on public.journal_entries for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists reflect_journal_entries_update_own on public.journal_entries;
create policy reflect_journal_entries_update_own
  on public.journal_entries for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists reflect_journal_entries_delete_own on public.journal_entries;
create policy reflect_journal_entries_delete_own
  on public.journal_entries for delete to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists reflect_moods_select_own on public.moods;
create policy reflect_moods_select_own
  on public.moods for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists reflect_moods_insert_own on public.moods;
create policy reflect_moods_insert_own
  on public.moods for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists reflect_moods_update_own on public.moods;
create policy reflect_moods_update_own
  on public.moods for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists reflect_moods_delete_own on public.moods;
create policy reflect_moods_delete_own
  on public.moods for delete to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists reflect_tags_select_own on public.tags;
create policy reflect_tags_select_own
  on public.tags for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists reflect_tags_insert_own on public.tags;
create policy reflect_tags_insert_own
  on public.tags for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists reflect_tags_update_own on public.tags;
create policy reflect_tags_update_own
  on public.tags for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists reflect_tags_delete_own on public.tags;
create policy reflect_tags_delete_own
  on public.tags for delete to authenticated
  using ((select auth.uid()) = user_id);

-- A user may link a tag only to an entry and tag that both belong to them.
drop policy if exists reflect_entry_tags_select_own on public.entry_tags;
create policy reflect_entry_tags_select_own
  on public.entry_tags for select to authenticated
  using (
    exists (
      select 1
      from public.journal_entries e
      join public.tags t on t.id = entry_tags.tag_id
      where e.id = entry_tags.entry_id
        and e.user_id = (select auth.uid())
        and t.user_id = (select auth.uid())
    )
  );

drop policy if exists reflect_entry_tags_insert_own on public.entry_tags;
create policy reflect_entry_tags_insert_own
  on public.entry_tags for insert to authenticated
  with check (
    exists (
      select 1
      from public.journal_entries e
      join public.tags t on t.id = entry_tags.tag_id
      where e.id = entry_tags.entry_id
        and e.user_id = (select auth.uid())
        and t.user_id = (select auth.uid())
    )
  );

drop policy if exists reflect_entry_tags_delete_own on public.entry_tags;
create policy reflect_entry_tags_delete_own
  on public.entry_tags for delete to authenticated
  using (
    exists (
      select 1
      from public.journal_entries e
      join public.tags t on t.id = entry_tags.tag_id
      where e.id = entry_tags.entry_id
        and e.user_id = (select auth.uid())
        and t.user_id = (select auth.uid())
    )
  );
