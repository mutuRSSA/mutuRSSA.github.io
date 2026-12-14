-- =====================================================================
-- Migrasi: hapus tabel lama yang tidak dipakai lagi
-- Tanggal : 2026-12-14
-- Keputusan user (14/12/2026):
--   * public.users                   : tabel login sistem Google Sheet lama. Semua akun
--     sudah dipindahkan ke Supabase Auth + profiles; fitur "Migrasi Akun Lama" di
--     Manajemen Akun dan aksi migrasi_legacy Edge Function admin-manage-users dihapus.
--     Tabel ini menyimpan password lama sebagai TEKS BIASA.
--   * public.cadangan_kontrol_risiko : cadangan konversi "kontrol -> rencana penanganan"
--     risiko (alat/risiko_pindah_kontrol_ke_rencana.sql). Konversi sudah final;
--     skrip pembatalannya dihapus.
-- Tidak ada foreign key, view, maupun fungsi yang merujuk kedua tabel (dicek di
-- supabase/skema_lengkap.sql). Salinan terakhir ada di backup Drive sebelum tanggal ini.
-- Aman dijalankan ulang.
-- =====================================================================

begin;
drop table if exists public.users;
drop table if exists public.cadangan_kontrol_risiko;
commit;
