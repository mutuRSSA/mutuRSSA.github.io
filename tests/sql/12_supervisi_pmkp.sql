-- Ceklis supervisi PMKP: unsur dari template (aktif saja, urut), salinan tidak berubah
-- saat template diubah, syarat selesai (semua dinilai, Tidak wajib permasalahan,
-- isian tambahan wajib bila Ya), kepatuhan, kunci, hak akses, ganti nama unit.
select pg_temp.sebagai('komite');

-- Template uji tersendiri: nonaktifkan unsur yang ada, tambah 3 unsur uji
update public.supervisi_pmkp_butir set aktif = false;
insert into public.supervisi_pmkp_butir (urut, nomor, unsur, label_keterangan, kode_data) values
  (1, '1', 'Uji: profil indikator tersedia', null, 'profil'),
  (2, ' ', 'Uji: PIC mutu ditunjuk', null, 'pic'),
  (3, '2', 'Uji: metode sosialisasi', 'Metode', null);
select pg_temp.cek((select nomor is null from public.supervisi_pmkp_butir where unsur = 'Uji: PIC mutu ditunjuk'), 'Nomor kosong disimpan sebagai sub-unsur');

select pg_temp.harus_gagal($q$select public.buat_sesi_supervisi_pmkp('UNIT TIDAK ADA', current_date, '09:00', 'Komite Uji')$q$,
  'tidak terdaftar', 'Unit tak terdaftar ditolak');
select pg_temp.harus_gagal($q$select public.buat_sesi_supervisi_pmkp('UNIT UJI A', current_date, '09:00', '  ')$q$,
  'petugas', 'Petugas wajib diisi');

create temp table sesi_pmkp as
select public.buat_sesi_supervisi_pmkp('unit uji a', current_date, '09:00', 'Komite Uji', 'Kepala Ruang') as id;
grant select on sesi_pmkp to authenticated;

select pg_temp.cek((select unit_kerja = 'UNIT UJI A' and jml_butir = 3 and status = 'draft' and pj_unit = 'Kepala Ruang' and dibuat_oleh = 'Komite Uji'
                      from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)),
  'Sesi berisi 3 unsur aktif (unsur nonaktif tidak ikut)');
select pg_temp.cek((select string_agg(coalesce(nomor, '-') || ':' || unsur, ' | ' order by urut) from public.supervisi_pmkp_hasil where id_sesi = (select id from sesi_pmkp))
                   = '1:Uji: profil indikator tersedia | -:Uji: PIC mutu ditunjuk | 2:Uji: metode sosialisasi', 'Urutan & nomor sesuai template');

-- Template diubah: salinan tetap
update public.supervisi_pmkp_butir set unsur = 'Diubah' where unsur = 'Uji: profil indikator tersedia';
select pg_temp.cek((select count(*) from public.supervisi_pmkp_hasil where id_sesi = (select id from sesi_pmkp) and unsur = 'Uji: profil indikator tersedia') = 1,
  'Sesi memakai salinan unsur');
update public.supervisi_pmkp_hasil set unsur = 'x', permasalahan = '  catatan  ' where id_sesi = (select id from sesi_pmkp) and urut = 1;
select pg_temp.cek((select unsur <> 'x' and permasalahan = 'catatan' from public.supervisi_pmkp_hasil where id_sesi = (select id from sesi_pmkp) and urut = 1),
  'Salinan unsur tidak bisa diubah; isian dirapikan');
update public.supervisi_pmkp_hasil set permasalahan = null where id_sesi = (select id from sesi_pmkp);

-- Data pendukung bisa disimpan selama draf
update public.supervisi_pmkp_sesi set data_pendukung = '{"profil": {"ringkas": "3 indikator"}}' where id = (select id from sesi_pmkp);

-- Syarat selesai
select pg_temp.harus_gagal($q$update public.supervisi_pmkp_sesi set status = 'selesai' where id = (select id from sesi_pmkp)$q$,
  'belum dinilai', 'Belum semua unsur dinilai');
update public.supervisi_pmkp_hasil set hasil = 'ya' where id_sesi = (select id from sesi_pmkp) and urut in (1, 3);
update public.supervisi_pmkp_hasil set hasil = 'tidak', permasalahan = ' ' where id_sesi = (select id from sesi_pmkp) and urut = 2;
select pg_temp.harus_gagal($q$update public.supervisi_pmkp_sesi set status = 'selesai' where id = (select id from sesi_pmkp)$q$,
  'permasalahan', 'Unsur Tidak wajib permasalahan');
update public.supervisi_pmkp_hasil set permasalahan = 'PIC belum ada SK', tindak_lanjut = 'Kepala unit menerbitkan SK PIC' where id_sesi = (select id from sesi_pmkp) and urut = 2;
select pg_temp.harus_gagal($q$update public.supervisi_pmkp_sesi set status = 'selesai' where id = (select id from sesi_pmkp)$q$,
  'keterangan', 'Unsur Ya dengan isian tambahan wajib diisi');
update public.supervisi_pmkp_hasil set keterangan = 'Rapat bulanan, grup WA' where id_sesi = (select id from sesi_pmkp) and urut = 3;
update public.supervisi_pmkp_sesi set status = 'selesai', unit_kerja = 'UNIT UJI B' where id = (select id from sesi_pmkp);
select pg_temp.cek((select jml_ya = 2 and jml_tidak = 1 and kepatuhan = 66.67 and selesai_pada is not null and unit_kerja = 'UNIT UJI A'
                      and data_pendukung -> 'profil' ->> 'ringkas' = '3 indikator'
                      from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)), 'Kepatuhan 2/3 = 66,67%; unit tidak bisa diganti');

-- Selesai = terkunci
select pg_temp.harus_gagal($q$update public.supervisi_pmkp_hasil set hasil = 'ya' where id_sesi = (select id from sesi_pmkp) and urut = 2$q$,
  'terkunci', 'Penilaian terkunci setelah selesai');
select pg_temp.harus_gagal($q$update public.supervisi_pmkp_sesi set catatan = 'ubah' where id = (select id from sesi_pmkp)$q$,
  'terkunci', 'Sesi selesai terkunci');
select pg_temp.harus_gagal($q$delete from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)$q$,
  'tidak dapat dihapus', 'Sesi selesai tidak bisa dihapus');

-- Unit: hanya membaca hasil unitnya sendiri yang sudah selesai; tidak bisa menulis
select pg_temp.sebagai('petugas');
select pg_temp.cek((select count(*) from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)) = 1, 'Unit membaca hasil supervisi unitnya');
select pg_temp.cek((select count(*) from public.supervisi_pmkp_hasil where id_sesi = (select id from sesi_pmkp)) = 3, 'Unit membaca rincian unsur');
select pg_temp.harus_gagal($q$select public.buat_sesi_supervisi_pmkp('UNIT UJI A', current_date, null, 'Petugas')$q$,
  'Hanya Komite', 'Unit tidak dapat membuat supervisi');
update public.supervisi_pmkp_sesi set status = 'draft' where id = (select id from sesi_pmkp);   -- RLS: 0 baris
update public.supervisi_pmkp_butir set aktif = true;                                             -- RLS: 0 baris
select pg_temp.sebagai('komite');
select pg_temp.cek((select status = 'selesai' from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)), 'Status tetap selesai setelah percobaan unit');
select pg_temp.cek((select count(*) from public.supervisi_pmkp_butir where aktif) = 3, 'Unit tidak dapat mengubah template');
select pg_temp.sebagai('petugas2');
select pg_temp.cek((select count(*) from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)) = 0, 'Unit lain tidak membaca hasil');

-- Buka kembali -> draf (unit tidak lagi melihat), ubah, selesai lagi
select pg_temp.sebagai('komite');
update public.supervisi_pmkp_sesi set status = 'draft' where id = (select id from sesi_pmkp);
select pg_temp.cek((select kepatuhan is null and selesai_pada is null from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)), 'Buka kembali mengosongkan hasil');
select pg_temp.sebagai('petugas');
select pg_temp.cek((select count(*) from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)) = 0, 'Draf tidak terlihat unit');
select pg_temp.sebagai('komite');
update public.supervisi_pmkp_hasil set hasil = 'ya' where id_sesi = (select id from sesi_pmkp) and urut = 2;
update public.supervisi_pmkp_sesi set status = 'selesai' where id = (select id from sesi_pmkp);
select pg_temp.cek((select kepatuhan = 100 from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)), 'Kepatuhan dihitung ulang 100%');

-- Riwayat tetap utuh walau unsur template dihapus
delete from public.supervisi_pmkp_butir where unsur like 'Uji:%' or unsur = 'Diubah';
select pg_temp.cek((select count(*) from public.supervisi_pmkp_hasil where id_sesi = (select id from sesi_pmkp) and id_butir is null) = 3, 'Hasil tetap ada setelah unsur dihapus');

-- Ganti nama unit ikut
select public.ganti_nama_unit('UNIT UJI A', 'UNIT UJI A2', false, false);
select pg_temp.cek((select unit_kerja = 'UNIT UJI A2' from public.supervisi_pmkp_sesi where id = (select id from sesi_pmkp)), 'Ganti nama unit ikut ke supervisi PMKP');
