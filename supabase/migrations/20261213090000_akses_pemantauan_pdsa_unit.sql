-- =====================================================================
-- Migrasi: Unit dapat memantau & melanjutkan PDSA-nya sendiri
-- Tanggal : 2026-12-13
-- Syarat  : migrasi sampai 20261212090000 sudah dijalankan.
--
-- Halaman Pemantauan PDSA (daftar_pdsa.html) sebelumnya hanya diberikan
-- kepada role Komite, sehingga unit yang sudah membuat PLAN tidak dapat
-- membuka PDSA-nya lagi untuk mengisi DO / STUDY / ACT (formulir PDSA juga
-- mengarahkan ke halaman ini setelah disimpan).
-- Setiap role yang memiliki Ruang Kerja PDSA (form_pdsa.html) kini juga
-- mendapat daftar_pdsa.html. Pembatasan data tetap oleh RLS pdsa_per_unit:
-- unit hanya melihat & mengubah PDSA unit_kerja-nya sendiri.
-- Aman dijalankan ulang.
-- =====================================================================

begin;

update public.role_permissions
   set allowed_pages = concat_ws(',', nullif(allowed_pages, ''), 'daftar_pdsa.html')
 where coalesce(allowed_pages, '') like '%form_pdsa.html%'
   and coalesce(allowed_pages, '') not like '%daftar_pdsa.html%';

commit;

-- Periksa: select role, allowed_pages from public.role_permissions order by role;
