-- =====================================================================
-- Migrasi: Analisis efisiensi biaya & sumber daya (laporan tahunan)
-- Tanggal : 2026-12-29
-- Syarat  : migrasi sampai 20261229090000 sudah dijalankan.
--
-- Satu proyek prioritas perbaikan per tahun; biaya & sumber daya sebelum
-- dan sesudah perbaikan (STARKES, PMKP 4: analisis efisiensi).
--   * komponen : [{jenis, uraian, satuan, basis: 'layanan'|'bulan',
--                  sebelum, sesudah, harga, sumber: 'data'|'asumsi', dasar}]
--   * investasi: [{uraian, jumlah, harga, sumber, dasar}]  (biaya sekali)
-- Perhitungan dilakukan di analisis_efisiensi.js dan disalin ke snapshot
-- laporan, sehingga laporan yang sudah disetujui tidak ikut berubah.
--
-- Akses: hanya Komite (role administrator). Aman dijalankan ulang.
-- =====================================================================

begin;

create table if not exists public.analisis_efisiensi (
  id                uuid primary key default gen_random_uuid(),
  tahun             int  not null unique check (tahun between 2000 and 2100),
  proyek            text not null check (length(btrim(proyek)) between 3 and 300),
  id_indikator      uuid,
  indikator         text check (length(indikator) <= 300),
  satuan            text check (length(satuan) <= 30),
  arah              text not null default 'naik' check (arah in ('naik', 'turun')),   -- naik = makin tinggi makin baik
  unit              text check (length(unit) <= 200),
  alasan            text check (length(alasan) <= 4000),
  masalah           text check (length(masalah) <= 4000),
  perubahan         text check (length(perubahan) <= 4000),
  sebelum_awal      text check (sebelum_awal  ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  sebelum_akhir     text check (sebelum_akhir ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  sesudah_awal      text check (sesudah_awal  ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  sesudah_akhir     text check (sesudah_akhir ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  satuan_layanan    text not null default 'pasien' check (length(btrim(satuan_layanan)) between 2 and 40),
  volume_sebelum    numeric check (volume_sebelum > 0),      -- rerata layanan per bulan
  volume_sesudah    numeric check (volume_sesudah > 0),
  capaian_sebelum   numeric,
  capaian_sesudah   numeric,
  komponen          jsonb not null default '[]' check (jsonb_typeof(komponen) = 'array'),
  investasi         jsonb not null default '[]' check (jsonb_typeof(investasi) = 'array'),
  kesimpulan        text check (length(kesimpulan) <= 6000),
  dibuat_pada       timestamptz not null default now(),
  diperbarui_pada   timestamptz not null default now()
);

alter table public.analisis_efisiensi enable row level security;
revoke all on public.analisis_efisiensi from anon;
grant select, insert, update, delete on public.analisis_efisiensi to authenticated;
drop policy if exists analisis_efisiensi_admin on public.analisis_efisiensi;
create policy analisis_efisiensi_admin on public.analisis_efisiensi for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

drop trigger if exists audit_analisis_efisiensi on public.analisis_efisiensi;
create trigger audit_analisis_efisiensi after insert or update or delete on public.analisis_efisiensi
  for each row execute function public.audit_catat('id');

commit;
