-- Ceklis supervisi risiko: isi dari Risk Register unit (risiko Aktif + rencana penanganan),
-- syarat selesai, kepatuhan, kunci, hak akses, ganti nama unit.
select pg_temp.sebagai('komite');

-- Risk Register UNIT UJI A
insert into public.data_risiko (id_risiko, unit_kerja, tahun, risiko_teridentifikasi, kategori_risiko, dampak, frekuensi, status) values
  ('UJI-S1', 'UNIT UJI A', 2031, 'Pasien jatuh di kamar mandi',      'B. RISIKO KESELAMATAN PASIEN', 1, 1, 'aktif'),
  ('UJI-S2', 'UNIT UJI A', 2031, 'Salah pemberian obat high alert',  'A. RISIKO KLINIS',            5, 5, 'aktif'),
  ('UJI-S3', 'UNIT UJI A', 2031, 'Risiko draf (belum diverifikasi)', 'A. RISIKO KLINIS',            1, 1, 'draft'),
  ('UJI-S4', 'UNIT UJI A', 2031, 'Risiko aktif tanpa rencana',       'A. RISIKO KLINIS',            1, 1, 'aktif');
-- dibuat_pada diisi berurutan: dalam satu transaksi now() sama, sehingga urutan tanpa ini acak
insert into public.risiko_tindakan (id_risiko, opsi, tindakan, pic, tenggat, status, dibuat_pada) values
  ('UJI-S1', 'kurangi', 'Pasang pegangan di kamar mandi',      'IPSRS',       date '2031-03-31', 'berjalan', now() - interval '5 min'),
  ('UJI-S2', 'kurangi', 'Double check obat high alert',        'Kepala Ruang', date '2031-02-28', 'rencana',  now() - interval '4 min'),
  ('UJI-S2', 'kurangi', 'Label high alert pada semua ampul',   'Farmasi',     null,              'selesai',  now() - interval '3 min'),
  ('UJI-S2', 'hindari', 'Rencana yang dibatalkan',             null,          null,              'batal',    now() - interval '2 min'),
  ('UJI-S3', 'kurangi', 'Tindakan risiko draf',                null,          null,              'rencana',  now() - interval '1 min');

-- Unit tanpa risiko aktif berencana / unit tak terdaftar ditolak
select pg_temp.harus_gagal($q$select public.buat_sesi_supervisi('UNIT UJI B', current_date, '09:00', 'Komite Uji')$q$,
  'belum punya risiko Aktif', 'Unit tanpa risiko aktif berencana ditolak');
select pg_temp.harus_gagal($q$select public.buat_sesi_supervisi('UNIT TIDAK ADA', current_date, '09:00', 'Komite Uji')$q$,
  'tidak terdaftar', 'Unit tak terdaftar ditolak');

create temp table sesi_uji as
select public.buat_sesi_supervisi('unit uji a', current_date, '09:00', 'Komite Uji', 'Kepala Ruang') as id;
grant select on sesi_uji to authenticated;

select pg_temp.cek((select unit_kerja = 'UNIT UJI A' and jml_risiko = 2 and jml_butir = 3 and status = 'draft' and dibuat_oleh = 'Komite Uji'
                      from public.supervisi_sesi where id = (select id from sesi_uji)),
  'Sesi berisi 2 risiko aktif & 3 rencana (draf, risiko tanpa rencana, dan rencana batal tidak ikut)');
select pg_temp.cek((select string_agg(langkah, ' | ' order by urut) from public.supervisi_hasil where id_sesi = (select id from sesi_uji))
                   = 'Double check obat high alert | Label high alert pada semua ampul | Pasang pegangan di kamar mandi',
  'Urutan: kategori, lalu langkah sesuai urutan rencana');
select pg_temp.cek((select pic = 'IPSRS' and status_rencana = 'berjalan' and jenis_risiko = 'Pasien jatuh di kamar mandi'
                      from public.supervisi_hasil where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1'),
  'PIC, status rencana, dan pernyataan risiko ikut tersalin');

-- Pilih sebagian risiko saja
create temp table sesi_sebagian as
select public.buat_sesi_supervisi('UNIT UJI A', current_date, null, 'Komite Uji', null, array['UJI-S1']) as id;
select pg_temp.cek((select jml_butir = 1 and jml_risiko = 1 from public.supervisi_sesi where id = (select id from sesi_sebagian)), 'Supervisi untuk risiko terpilih saja');
delete from public.supervisi_sesi where id = (select id from sesi_sebagian);

-- Mengubah Risk Register tidak mengubah supervisi yang sudah dibuat
update public.risiko_tindakan set tindakan = 'Pegangan diganti model baru' where id_risiko = 'UJI-S1';
select pg_temp.cek((select langkah from public.supervisi_hasil where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1') = 'Pasang pegangan di kamar mandi',
  'Sesi memakai salinan rencana saat dibuat');
update public.supervisi_hasil set langkah = 'diubah', temuan = 'x' where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1';
select pg_temp.cek((select langkah = 'Pasang pegangan di kamar mandi' and temuan = 'x' from public.supervisi_hasil where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1'),
  'Salinan langkah tidak bisa diubah, temuan bisa');
update public.supervisi_hasil set temuan = null where id_sesi = (select id from sesi_uji);

-- Syarat selesai
select pg_temp.harus_gagal($q$update public.supervisi_sesi set status = 'selesai' where id = (select id from sesi_uji)$q$,
  'belum dinilai', 'Belum semua langkah dinilai');
update public.supervisi_hasil set status = 'sesuai' where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S2';
update public.supervisi_hasil set status = 'tidak_sesuai', temuan = '   ' where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1';
select pg_temp.harus_gagal($q$update public.supervisi_sesi set status = 'selesai' where id = (select id from sesi_uji)$q$,
  'temuan', 'Tidak Sesuai wajib temuan');
update public.supervisi_hasil set temuan = 'Pegangan belum terpasang', tindakan_diambil = 'Dilaporkan ke IPSRS' where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1';
update public.supervisi_sesi set status = 'selesai', unit_kerja = 'UNIT UJI B' where id = (select id from sesi_uji);
select pg_temp.cek((select jml_sesuai = 2 and jml_tidak_sesuai = 1 and kepatuhan = 66.67 and selesai_pada is not null and unit_kerja = 'UNIT UJI A'
                      from public.supervisi_sesi where id = (select id from sesi_uji)), 'Kepatuhan 2/3 = 66,67%; unit tidak bisa diganti');

-- Selesai = terkunci
select pg_temp.harus_gagal($q$update public.supervisi_hasil set status = 'sesuai' where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1'$q$,
  'terkunci', 'Penilaian terkunci setelah selesai');
select pg_temp.harus_gagal($q$update public.supervisi_sesi set catatan = 'ubah' where id = (select id from sesi_uji)$q$,
  'terkunci', 'Sesi selesai terkunci');
select pg_temp.harus_gagal($q$delete from public.supervisi_sesi where id = (select id from sesi_uji)$q$,
  'tidak dapat dihapus', 'Sesi selesai tidak bisa dihapus');

-- Unit: hanya membaca hasil unitnya sendiri yang sudah selesai; tidak bisa menulis
select pg_temp.sebagai('petugas');
select pg_temp.cek((select count(*) from public.supervisi_sesi where id = (select id from sesi_uji)) = 1, 'Unit membaca hasil supervisi unitnya');
select pg_temp.cek((select count(*) from public.supervisi_hasil where id_sesi = (select id from sesi_uji)) = 3, 'Unit membaca rincian langkah');
select pg_temp.harus_gagal($q$select public.buat_sesi_supervisi('UNIT UJI A', current_date, null, 'Petugas')$q$,
  'Hanya Komite', 'Unit tidak dapat membuat supervisi');
update public.supervisi_sesi set status = 'draft' where id = (select id from sesi_uji);   -- RLS: 0 baris
select pg_temp.sebagai('komite');
select pg_temp.cek((select status = 'selesai' from public.supervisi_sesi where id = (select id from sesi_uji)), 'Status tetap selesai setelah percobaan unit');
select pg_temp.sebagai('petugas2');
select pg_temp.cek((select count(*) from public.supervisi_sesi where id = (select id from sesi_uji)) = 0, 'Unit lain tidak membaca hasil');

-- Buka kembali -> draf (unit tidak lagi melihat), ubah, selesai lagi
select pg_temp.sebagai('komite');
update public.supervisi_sesi set status = 'draft' where id = (select id from sesi_uji);
select pg_temp.cek((select kepatuhan is null and selesai_pada is null from public.supervisi_sesi where id = (select id from sesi_uji)), 'Buka kembali mengosongkan hasil');
select pg_temp.sebagai('petugas');
select pg_temp.cek((select count(*) from public.supervisi_sesi where id = (select id from sesi_uji)) = 0, 'Draf tidak terlihat unit');
select pg_temp.sebagai('komite');
update public.supervisi_hasil set status = 'sesuai' where id_sesi = (select id from sesi_uji) and id_risiko = 'UJI-S1';
update public.supervisi_sesi set status = 'selesai' where id = (select id from sesi_uji);
select pg_temp.cek((select kepatuhan = 100 from public.supervisi_sesi where id = (select id from sesi_uji)), 'Kepatuhan dihitung ulang 100%');

-- Riwayat tetap utuh walau rencana dihapus dari Risk Register
delete from public.risiko_tindakan where id_risiko = 'UJI-S1';
select pg_temp.cek((select count(*) from public.supervisi_hasil where id_sesi = (select id from sesi_uji)) = 3, 'Hasil supervisi tidak ikut terhapus');

-- Ganti nama unit ikut mengubah supervisi yang sudah selesai
select public.ganti_nama_unit('UNIT UJI A', 'UNIT UJI A2', false, false);
select pg_temp.cek((select unit_kerja = 'UNIT UJI A2' from public.supervisi_sesi where id = (select id from sesi_uji)), 'Ganti nama unit ikut ke supervisi');
