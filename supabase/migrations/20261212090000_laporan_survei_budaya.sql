-- =====================================================================
-- Migrasi: Narasi Laporan Hasil Survei Budaya Keselamatan Pasien
-- Tanggal : 2026-12-12
-- Syarat  : migrasi sampai 20261009090000 sudah dijalankan.
--
-- Dasbor Budaya > "Susun Laporan Lengkap" menyusun laporan utuh
-- (Bab I-VI + lampiran) per periode survei, untuk seluruh RS atau satu unit.
-- Angka laporan selalu dihitung ulang dari data survei saat dokumen dibuat;
-- yang disimpan di sini hanya NARASI (draf agen AI yang disunting Komite):
-- kata pengantar, pembahasan per dimensi, kesimpulan, saran, saran responden.
--   * survei_budaya_laporan : satu baris per periode x cakupan
--       cakupan = 'SEMUA' (seluruh RS) atau nama unit kerja.
-- Hanya role administrator (Komite) yang dapat membaca & mengubah.
-- Aman dijalankan ulang.
-- =====================================================================

begin;

create table if not exists public.survei_budaya_laporan (
  id_periode       uuid not null references public.survei_budaya_periode(id) on delete cascade,
  cakupan          text not null default 'SEMUA',
  narasi           jsonb not null default '{}'::jsonb,
  ai_model         text,
  diperbarui_oleh  text,
  diperbarui_pada  timestamptz not null default now(),
  primary key (id_periode, cakupan),
  check (length(cakupan) between 1 and 200),
  check (jsonb_typeof(narasi) = 'object' and length(narasi::text) <= 200000)
);

alter table public.survei_budaya_laporan enable row level security;
grant select, insert, update, delete on public.survei_budaya_laporan to authenticated;
revoke all on public.survei_budaya_laporan from anon;

drop policy if exists laporan_survei_admin on public.survei_budaya_laporan;
create policy laporan_survei_admin on public.survei_budaya_laporan for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

create or replace function public.isi_pengubah_laporan_survei()
returns trigger language plpgsql set search_path = public as $$
begin
  new.diperbarui_oleh := coalesce((select nama_lengkap from public.profiles where id = auth.uid()), 'sistem');
  new.diperbarui_pada := now();
  return new;
end $$;
drop trigger if exists isi_pengubah_laporan_survei on public.survei_budaya_laporan;
create trigger isi_pengubah_laporan_survei before insert or update on public.survei_budaya_laporan
  for each row execute function public.isi_pengubah_laporan_survei();

drop trigger if exists audit_survei_budaya_laporan on public.survei_budaya_laporan;
create trigger audit_survei_budaya_laporan after insert or update or delete on public.survei_budaya_laporan
  for each row execute function public.audit_catat('id_periode');

commit;
