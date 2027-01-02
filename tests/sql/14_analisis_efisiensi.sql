-- BERKAS UJI (dijalankan lewat `npm test`, BUKAN di SQL Editor Supabase).
-- Analisis efisiensi: satu proyek per tahun, isian diperiksa, hanya Komite.
select pg_temp.sebagai('komite');
insert into public.analisis_efisiensi (tahun, proyek, sebelum_awal, volume_sebelum, komponen)
  values (2099, 'Proyek uji', '2099-01', 100, '[{"jenis":"SDM","uraian":"Perawat"}]');
select pg_temp.harus_gagal($q$insert into public.analisis_efisiensi (tahun, proyek) values (2099, 'Proyek kedua')$q$, 'unique|duplicate', 'Satu proyek per tahun');
select pg_temp.harus_gagal($q$update public.analisis_efisiensi set volume_sebelum = 0 where tahun = 2099$q$, 'check', 'Volume nol ditolak');
select pg_temp.harus_gagal($q$update public.analisis_efisiensi set sesudah_awal = '2099-13' where tahun = 2099$q$, 'check', 'Bulan salah ditolak');
select pg_temp.harus_gagal($q$update public.analisis_efisiensi set komponen = '{}' where tahun = 2099$q$, 'check', 'Komponen harus daftar');
select pg_temp.sebagai('petugas');
select pg_temp.cek((select count(*) from public.analisis_efisiensi) = 0, 'Petugas unit tidak membaca analisis efisiensi');
select pg_temp.harus_gagal($q$insert into public.analisis_efisiensi (tahun, proyek) values (2098, 'Proyek lain')$q$, 'row-level security', 'Petugas unit tidak bisa menulis');
