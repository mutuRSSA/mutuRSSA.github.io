-- =====================================================================
-- Migrasi: Risiko baru & draf bisa disimpan lagi
-- Tanggal : 2026-12-14
-- Syarat  : migrasi sampai 20261214190000 sudah dijalankan.
--
-- Masalah: di database, kolom data_risiko berikut masih NOT NULL dari tabel
-- lama, padahal alur Risk Register sekarang tidak mengisinya:
--   * kontrol            : angka kontrol 1-4 lama, sejak migrasi manajemen
--                          risiko hanya catatan dan tidak lagi dikirim aplikasi
--                          -> menyimpan risiko baru ditolak
--                          ("null value in column kontrol").
--   * dampak, frekuensi  : draf boleh disimpan sebelum dampak & probabilitas
--     skor_risiko,         dipilih; skor dihitung trigger dan kosong bila
--     skor_akhir           dampak/probabilitas belum diisi.
-- Perbaikan: kolom-kolom itu boleh kosong. Sebagai gantinya, database
-- mewajibkan dampak & probabilitas untuk risiko yang sudah keluar dari draf
-- (diajukan, aktif, ditutup), sama dengan aturan yang sudah ada di trigger
-- jaga_alur_risiko saat mengajukan.
-- Semua baris yang ada sekarang sudah terisi, jadi aturan baru langsung sah.
-- Aman dijalankan ulang.
-- =====================================================================

begin;

alter table public.data_risiko
  alter column kontrol     drop not null,
  alter column dampak      drop not null,
  alter column frekuensi   drop not null,
  alter column skor_risiko drop not null,
  alter column skor_akhir  drop not null;

alter table public.data_risiko drop constraint if exists data_risiko_skor_wajib_check;
alter table public.data_risiko add constraint data_risiko_skor_wajib_check
  check (status in ('draft', 'revisi') or (dampak is not null and frekuensi is not null));

commit;
