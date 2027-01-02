-- BERKAS UJI (dijalankan lewat `npm test`, BUKAN di SQL Editor Supabase).
-- Pembanding INM: dua RS bawaan, nilai per RS x bulan x indikator, hanya Komite.
select pg_temp.sebagai('komite');
select pg_temp.cek((select count(*) from public.rs_pembanding where nama_sumber in ('RS Umum Rachma Husada', 'RS Umum Daerah Nyi Ageng Serang')) = 2, 'Dua RS setara bawaan ada');

insert into public.rs_pembanding (nama_sumber, nama_tampil, kata_kunci) values ('RS Uji Pembanding', 'RS Uji', 'uji');
insert into public.inm_pembanding (id_rs, tahun, bulan, kode, nilai)
  select id, 2099, 1, 'apd', 97.5 from public.rs_pembanding where nama_sumber = 'RS Uji Pembanding';
insert into public.inm_pembanding (id_rs, tahun, bulan, kode, nilai)
  select id, 2099, 1, 'apd', null from public.rs_pembanding where nama_sumber = 'RS Uji Pembanding'
  on conflict (id_rs, tahun, bulan, kode) do update set nilai = excluded.nilai;
select pg_temp.cek((select count(*) = 1 and bool_and(nilai is null) from public.inm_pembanding where tahun = 2099), 'Pengambilan ulang menimpa nilai lama');
select pg_temp.harus_gagal($q$insert into public.inm_pembanding (id_rs, tahun, bulan, kode, nilai) select id, 2099, 2, 'apd', 180 from public.rs_pembanding limit 1$q$, 'check', 'Nilai di atas 100 ditolak');
select pg_temp.harus_gagal($q$insert into public.inm_pembanding (id_rs, tahun, bulan, kode, nilai) select id, 2099, 2, 'lain', 80 from public.rs_pembanding limit 1$q$, 'check', 'Kode indikator asing ditolak');

select pg_temp.sebagai('petugas');
select pg_temp.cek((select count(*) from public.rs_pembanding) = 0 and (select count(*) from public.inm_pembanding) = 0, 'Petugas unit tidak membaca data pembanding');
select pg_temp.harus_gagal($q$insert into public.rs_pembanding (nama_sumber, nama_tampil, kata_kunci) values ('RS Lain', 'RS Lain', 'lain')$q$, 'row-level security', 'Petugas unit tidak bisa menambah RS');
