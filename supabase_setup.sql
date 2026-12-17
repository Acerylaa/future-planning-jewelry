-- NIKAYLA JEWELRY: jalankan seluruh skrip ini di Supabase > SQL Editor.
-- Tabel voting tidak dapat ditulis langsung dari browser; voting dikirim melalui RPC.

create extension if not exists pgcrypto;

create table if not exists public.ring_votes (
  id uuid primary key default gen_random_uuid(),
  voter_key text not null unique,
  selected_ring_ids jsonb not null,
  created_at timestamptz not null default now(),
  constraint selected_ids_array check (jsonb_typeof(selected_ring_ids) = 'array')
);

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.ring_photos (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  image_url text not null,
  storage_path text not null,
  created_at timestamptz not null default now()
);

alter table public.ring_votes enable row level security;
alter table public.admin_users enable row level security;
alter table public.ring_photos enable row level security;

-- Admin hanya dapat membaca daftar dirinya sendiri.
drop policy if exists "admin can read own row" on public.admin_users;
create policy "admin can read own row" on public.admin_users
for select to authenticated using (user_id = auth.uid());

-- Hasil voting hanya dapat dibaca akun admin.
drop policy if exists "admins can read votes" on public.ring_votes;
create policy "admins can read votes" on public.ring_votes
for select to authenticated using (
  exists (select 1 from public.admin_users a where a.user_id = auth.uid())
);

-- Foto tambahan boleh dilihat publik; hanya admin yang dapat menambahnya.
drop policy if exists "public can view ring photos" on public.ring_photos;
create policy "public can view ring photos" on public.ring_photos
for select to anon, authenticated using (true);
drop policy if exists "admins can add ring photos" on public.ring_photos;
create policy "admins can add ring photos" on public.ring_photos
for insert to authenticated with check (
  exists (select 1 from public.admin_users a where a.user_id = auth.uid())
);

-- Fungsi voting publik: maksimal 3 desain, satu pengiriman per browser/perangkat.
create or replace function public.submit_ring_vote(p_voter_key text, p_ring_ids text[])
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  inserted_count integer;
begin
  if p_voter_key is null or p_voter_key !~* '^[0-9a-f-]{36}$' then
    raise exception 'Kunci pemilih tidak valid';
  end if;
  if p_ring_ids is null or cardinality(p_ring_ids) < 1 or cardinality(p_ring_ids) > 3 then
    raise exception 'Pilih antara 1 sampai 3 desain';
  end if;
  if (select count(distinct value) from unnest(p_ring_ids) as t(value)) <> cardinality(p_ring_ids) then
    raise exception 'Ada desain yang dipilih lebih dari sekali';
  end if;
  insert into public.ring_votes(voter_key, selected_ring_ids)
  values (p_voter_key, to_jsonb(p_ring_ids))
  on conflict (voter_key) do nothing;
  get diagnostics inserted_count = row_count;
  if inserted_count = 0 then return 'already_voted'; end if;
  return 'success';
end;
$$;
revoke all on function public.submit_ring_vote(text, text[]) from public;
grant execute on function public.submit_ring_vote(text, text[]) to anon, authenticated;

-- Buat bucket foto publik untuk foto tambahan dari halaman admin.
insert into storage.buckets (id, name, public)
values ('ring-photos', 'ring-photos', true)
on conflict (id) do update set public = true;

drop policy if exists "public can view ring photo files" on storage.objects;
create policy "public can view ring photo files" on storage.objects
for select to anon, authenticated using (bucket_id = 'ring-photos');
drop policy if exists "admins can upload ring photo files" on storage.objects;
create policy "admins can upload ring photo files" on storage.objects
for insert to authenticated with check (
  bucket_id = 'ring-photos' and exists (
    select 1 from public.admin_users a where a.user_id = auth.uid()
  )
);
