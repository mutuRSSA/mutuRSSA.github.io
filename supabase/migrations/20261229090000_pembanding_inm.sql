-- =====================================================================
-- Migrasi: Pembanding INM dengan rumah sakit setara (Laporan Terintegrasi)
-- Tanggal : 2026-12-29
-- Syarat  : migrasi sampai 20261214200000 sudah dijalankan.
--
-- Sumber data: halaman publik "Indikator Nasional Mutu Rumah Sakit",
-- Ditjen Kesehatan Lanjutan Kemenkes (https://keslan.kemkes.go.id/inm).
--
--   * rs_pembanding  : daftar RS setara. nama_sumber = nama persis di situs,
--                      nama_tampil = nama di grafik laporan, kata_kunci =
--                      kata pencarian di situs.
--   * inm_pembanding : nilai per RS x bulan x indikator (persen, apa adanya).
--                      nilai kosong = sel kosong di situs. Angka 0 disimpan 0;
--                      penafsirannya dilakukan saat laporan dikompilasi.
--
-- Akses: hanya Komite (role administrator). Aman dijalankan ulang.
-- =====================================================================

begin;

create table if not exists public.rs_pembanding (
  id           uuid primary key default gen_random_uuid(),
  nama_sumber  text not null unique check (length(btrim(nama_sumber)) between 3 and 200),
  nama_tampil  text not null check (length(btrim(nama_tampil)) between 3 and 60),
  kata_kunci   text not null check (length(btrim(kata_kunci)) between 3 and 80),
  urut         int not null default 0,
  aktif        boolean not null default true,
  dibuat_pada  timestamptz not null default now()
);

create table if not exists public.inm_pembanding (
  id_rs        uuid not null references public.rs_pembanding(id) on delete cascade,
  tahun        int  not null check (tahun between 2020 and 2100),
  bulan        int  not null check (bulan between 1 and 12),
  kode         text not null check (kode in ('kebersihan_tangan', 'apd', 'identifikasi', 'sc', 'rawat_jalan', 'operasi_elektif', 'visite',
                                             'hasil_kritis', 'fornas', 'clinical_pathway', 'pasien_jatuh', 'komplain', 'kepuasan')),
  nilai        numeric(6,2) check (nilai between 0 and 100),
  cara_ambil   text not null default 'otomatis' check (cara_ambil in ('otomatis', 'tempel')),
  diambil_pada timestamptz not null default now(),
  primary key (id_rs, tahun, bulan, kode)
);
create index if not exists inm_pembanding_periode_idx on public.inm_pembanding (tahun, bulan);

insert into public.rs_pembanding (nama_sumber, nama_tampil, kata_kunci, urut) values
  ('RS Umum Rachma Husada',           'RS Rachma Husada',       'rachma husada', 1),
  ('RS Umum Daerah Nyi Ageng Serang', 'RSUD Nyi Ageng Serang',  'nyi ageng',     2)
on conflict (nama_sumber) do nothing;

alter table public.rs_pembanding  enable row level security;
alter table public.inm_pembanding enable row level security;
revoke all on public.rs_pembanding, public.inm_pembanding from anon;
grant select, insert, update, delete on public.rs_pembanding, public.inm_pembanding to authenticated;

drop policy if exists rs_pembanding_admin on public.rs_pembanding;
create policy rs_pembanding_admin on public.rs_pembanding for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));
drop policy if exists inm_pembanding_admin on public.inm_pembanding;
create policy inm_pembanding_admin on public.inm_pembanding for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

drop trigger if exists audit_rs_pembanding on public.rs_pembanding;
create trigger audit_rs_pembanding after insert or update or delete on public.rs_pembanding
  for each row execute function public.audit_catat('id');

commit;
