-- !!! ARSIP: konversi ini SUDAH dijalankan dan dinyatakan final (14/12/2026).
-- !!! Tabel cadangan_kontrol_risiko dihapus (migrasi 20261214170000) dan skrip
-- !!! pembatalannya sudah tidak ada. Jangan dijalankan lagi.
-- =====================================================================
-- Risk Register: pindahkan "Kontrol yang sudah ada" yang ternyata berisi
-- RENCANA penanganan ke tabel Rencana penanganan (risiko_tindakan).
--
-- Kolom asal  : data_risiko.penanganan_saat_ini  (form: "Kontrol yang sudah ada")
-- Tujuan      : risiko_tindakan (opsi Kurangi, status Rencana, PIC & tenggat kosong)
--
-- CARA PAKAI (Supabase → SQL Editor, jalankan SELURUH isi berkas sekaligus):
--   1. Biarkan  jalankan = false  → hasilnya PRATINJAU saja, tidak ada yang berubah.
--      Periksa kolom "dugaan" dan "akan_dipindah".
--   2. Atur daftar di bagian PENGATURAN bila perlu (tambah / kecualikan id_risiko).
--   3. Ubah  jalankan = true  lalu jalankan lagi. Hasilnya daftar yang dipindah.
--   Seluruh berkas berjalan sebagai satu transaksi: bila ada error, tidak ada
--   yang berubah. (Lewat psql: psql -1 -f berkas.sql)
--
-- Aman:
--   * Teks lama disimpan di tabel public.cadangan_kontrol_risiko (per batch),
--     dan bisa dikembalikan dengan risiko_batalkan_pindah_kontrol.sql.
--   * Bila teks yang sama sudah ada di Rencana penanganan, tidak dibuat ganda;
--     kolom kontrol cukup dikosongkan.
--   * Perubahan tetap tercatat di Log Audit (sebagai "sistem (SQL Editor)").
--   * Status, skor, dan jadwal review risiko tidak diubah.
-- =====================================================================

drop table if exists pg_temp._atur, pg_temp._calon, pg_temp._baru;

-- ---------------------------------------------------------------------
-- PENGATURAN
-- ---------------------------------------------------------------------
create temp table _atur as select
  false            as jalankan,          -- false = pratinjau; true = benar-benar memindahkan
  true             as ikut_dugaan,       -- pindahkan semua yang dugaannya "rencana"
  false            as semua,             -- true = pindahkan SEMUA isian kontrol (abaikan dugaan)
  array[
    -- 'RISK-001', 'RISK-002'            -- id_risiko tambahan yang ingin dipindah (mis. dugaan "campuran")
  ]::text[]        as tambah,
  array[
    -- 'RISK-010'                        -- id_risiko yang JANGAN dipindah walau dugaannya "rencana"
  ]::text[]        as kecuali,
  true             as kosongkan,         -- true = kolom kontrol dikosongkan setelah dipindah
  false            as termasuk_ditutup,  -- true = risiko berstatus Ditutup ikut diproses
  to_char(now() at time zone 'Asia/Jakarta', 'YYYYMMDD-HH24MISS') as batch;

-- ---------------------------------------------------------------------
-- Tabel cadangan (sekali dibuat; tidak bisa dibaca lewat API aplikasi)
-- ---------------------------------------------------------------------
create table if not exists public.cadangan_kontrol_risiko (
  id              bigserial primary key,
  batch           text not null,
  id_risiko       text not null,
  kontrol_lama    text,
  id_tindakan     uuid,            -- tindakan yang dibuat skrip ini (null bila teksnya sudah ada)
  dikosongkan     boolean not null default false,
  dipindah_pada   timestamptz not null default now(),
  dibatalkan_pada timestamptz
);
alter table public.cadangan_kontrol_risiko enable row level security;
revoke all on public.cadangan_kontrol_risiko from anon, authenticated;

-- ---------------------------------------------------------------------
-- Calon: semua risiko yang kolom kontrolnya berisi
-- ---------------------------------------------------------------------
create temp table _calon as
with dasar as (
  select r.id_risiko, r.unit_kerja, r.tahun, r.status, r.tingkat_risiko,
         btrim(r.penanganan_saat_ini) as kontrol_sekarang,
         lower(regexp_replace(btrim(r.penanganan_saat_ini), '\s+', ' ', 'g')) as normal
    from public.data_risiko r
   where lower(regexp_replace(coalesce(btrim(r.penanganan_saat_ini), ''), '\s+', ' ', 'g'))
         not in ('', '-', '--', '0', 'tidak', 'tidak ada', 'belum ada', 'nihil', 'none', 'n/a')
), kata as (
  select d.*,
    -- Kata yang menandakan sesuatu yang BELUM dilakukan
    (select string_agg(distinct m[1], ', ') from regexp_matches(d.normal,
       '\m(akan|rencana|direncanakan|merencanakan|usul|usulan|diusulkan|mengusulkan|pengajuan|mengajukan|diajukan'
       '|perlu|perlunya|diperlukan|harus|sebaiknya|pengadaan|mengadakan|diadakan|menyusun|penyusunan|disusun'
       '|pembuatan|membuat|meningkatkan|peningkatan|ditingkatkan|optimalisasi|mengoptimalkan|dioptimalkan'
       '|menambah|penambahan|ditambah|ditambahkan|melengkapi|dilengkapi|pengembangan|mengembangkan'
       '|merevisi|direvisi|memperbaiki|diperbaiki|mengganti|penggantian|diganti|segera|kedepan|ke depan)\M', 'g') m) as kata_rencana,
    -- Kata yang menandakan kontrol yang SUDAH berjalan
    (select string_agg(distinct m[1], ', ') from regexp_matches(d.normal,
       '\m(sudah|telah|tersedia|terpasang|berjalan|rutin|dilaksanakan|terlaksana|eksisting|selama ini|saat ini)\M', 'g') m) as kata_sudah,
    exists (select 1 from public.risiko_tindakan t
             where t.id_risiko = d.id_risiko
               and lower(regexp_replace(btrim(t.tindakan), '\s+', ' ', 'g')) = d.normal) as sama_dengan_rencana,
    (select count(*) from public.risiko_tindakan t where t.id_risiko = d.id_risiko and t.status <> 'batal') as jml_tindakan
  from dasar d
), dugaan as (
  select k.*,
    case when k.sama_dengan_rencana                               then 'rencana (teks sama sudah ada di Rencana)'
         when k.kata_rencana is not null and k.kata_sudah is null then 'rencana'
         when k.kata_rencana is not null                          then 'campuran (cek manual)'
         else 'kontrol' end as dugaan
  from kata k
)
select g.*,
  case
    when g.id_risiko = any (a.kecuali)                           then false
    when g.status = 'ditutup' and not a.termasuk_ditutup          then false
    when a.semua or g.id_risiko = any (a.tambah)                  then true
    when a.ikut_dugaan and g.dugaan like 'rencana%'               then true
    else false end as pilih,
  case
    when g.id_risiko = any (a.kecuali)                           then 'dikecualikan'
    when g.status = 'ditutup' and not a.termasuk_ditutup          then 'risiko sudah ditutup'
    when a.semua                                                  then 'mode semua'
    when g.id_risiko = any (a.tambah)                             then 'ditambahkan manual'
    when a.ikut_dugaan and g.dugaan like 'rencana%'               then 'sesuai dugaan'
    else 'tidak dipilih' end as alasan
from dugaan g cross join _atur a;

-- ---------------------------------------------------------------------
-- Eksekusi (hanya bila jalankan = true)
-- ---------------------------------------------------------------------
create temp table _baru (id_risiko text, id_tindakan uuid);

with ins as (
  insert into public.risiko_tindakan (id_risiko, opsi, tindakan, status)
  select c.id_risiko, 'kurangi', c.kontrol_sekarang, 'rencana'
    from _calon c cross join _atur a
   where a.jalankan and c.pilih and not c.sama_dengan_rencana
  returning id_risiko, id
)
insert into _baru select id_risiko, id from ins;

insert into public.cadangan_kontrol_risiko (batch, id_risiko, kontrol_lama, id_tindakan, dikosongkan)
select a.batch, c.id_risiko, c.kontrol_sekarang, b.id_tindakan, a.kosongkan
  from _calon c cross join _atur a
  left join _baru b on b.id_risiko = c.id_risiko
 where a.jalankan and c.pilih;

-- Lewati pemeriksaan alur (risiko diajukan/aktif tetap boleh dirapikan; status tidak berubah).
-- Log Audit tetap mencatat.
select set_config('mutu.review_risiko', 'on', false);
update public.data_risiko r
   set penanganan_saat_ini = null
  from _calon c cross join _atur a
 where a.jalankan and a.kosongkan and c.pilih and r.id_risiko = c.id_risiko;
select set_config('mutu.review_risiko', 'off', false);

-- ---------------------------------------------------------------------
-- Hasil
-- ---------------------------------------------------------------------
select case when a.jalankan
            then case when c.pilih then 'DIPINDAH' else '-' end
            else case when c.pilih then 'akan dipindah' else '-' end end as hasil,
       c.alasan,
       c.dugaan,
       c.id_risiko, c.unit_kerja, c.tahun, c.status, c.tingkat_risiko,
       c.kontrol_sekarang as teks_kontrol,
       c.kata_rencana, c.kata_sudah,
       c.jml_tindakan as tindakan_sebelumnya,
       case when c.pilih and c.sama_dengan_rencana then 'tidak dibuat (sudah ada)'
            when c.pilih then 'dibuat baru' end as rencana_penanganan,
       case when a.jalankan and c.pilih then a.batch end as batch
  from _calon c cross join _atur a
 order by c.pilih desc, c.dugaan, c.unit_kerja, c.id_risiko;
