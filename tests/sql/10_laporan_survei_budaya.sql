-- Narasi laporan survei budaya: hanya Komite (admin) yang dapat membaca & menyimpan.
select pg_temp.sebagai('sistem');
update public.survei_budaya_periode set status = 'ditutup' where status = 'dibuka';

select pg_temp.sebagai('komite');
insert into public.survei_budaya_periode (nama, tanggal_mulai, tanggal_selesai, status) values ('Uji Laporan Survei', current_date - 30, current_date - 1, 'ditutup');
insert into public.survei_budaya_laporan (id_periode, cakupan, narasi)
  select id, 'SEMUA', '{"kesimpulan":"Uji"}'::jsonb from public.survei_budaya_periode where nama = 'Uji Laporan Survei';
select pg_temp.cek((select diperbarui_oleh is not null from public.survei_budaya_laporan l join public.survei_budaya_periode p on p.id = l.id_periode where p.nama = 'Uji Laporan Survei'),
  'Penyunting laporan survei tercatat');
select pg_temp.harus_gagal($q$insert into public.survei_budaya_laporan (id_periode, cakupan, narasi) select id, 'SEMUA', '[]'::jsonb from public.survei_budaya_periode where nama = 'Uji Laporan Survei'$q$,
  'duplicate|check', 'Satu narasi per periode x cakupan, narasi wajib objek');

select pg_temp.sebagai('petugas');
select pg_temp.cek((select count(*) from public.survei_budaya_laporan l join public.survei_budaya_periode p on p.id = l.id_periode where p.nama = 'Uji Laporan Survei') = 0,
  'Petugas unit tidak dapat membaca narasi laporan survei');
select pg_temp.harus_gagal($q$insert into public.survei_budaya_laporan (id_periode, cakupan, narasi) select id, 'UNIT UJI A', '{}'::jsonb from public.survei_budaya_periode where nama = 'Uji Laporan Survei'$q$,
  'row-level security', 'Narasi laporan survei hanya disimpan Komite');
