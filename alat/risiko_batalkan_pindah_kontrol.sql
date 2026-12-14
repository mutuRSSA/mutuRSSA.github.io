-- =====================================================================
-- Membatalkan risiko_pindah_kontrol_ke_rencana.sql (per batch).
--
-- CARA PAKAI (Supabase → SQL Editor, jalankan seluruh isi berkas):
--   1. Biarkan jalankan = false → pratinjau apa yang akan dikembalikan.
--   2. Isi batch (kosong = batch terakhir yang belum dibatalkan), lalu jalankan = true.
--
-- Yang dilakukan:
--   * Teks lama dikembalikan ke "Kontrol yang sudah ada" HANYA bila kolom itu
--     masih kosong (isian baru dari unit tidak ditimpa).
--   * Tindakan yang dibuat skrip dihapus HANYA bila belum disentuh unit
--     (teks sama, PIC & tenggat kosong, status Rencana, tanpa bukti).
--     Yang sudah dilengkapi unit dibiarkan dan ditandai di hasil.
-- =====================================================================

drop table if exists pg_temp._atur, pg_temp._batal;

create temp table _atur as select
  false     as jalankan,   -- false = pratinjau; true = benar-benar mengembalikan
  ''::text  as batch;      -- mis. '20261214-093000'; kosong = batch terakhir

create temp table _batal as
with pilih_batch as (
  select coalesce(nullif(a.batch, ''),
                  (select max(batch) from public.cadangan_kontrol_risiko where dibatalkan_pada is null)) as batch
    from _atur a
)
select c.id, c.batch, c.id_risiko, c.kontrol_lama, c.id_tindakan,
       r.penanganan_saat_ini as kontrol_sekarang,
       coalesce(btrim(r.penanganan_saat_ini), '') = '' as boleh_kembalikan,
       t.id is not null as tindakan_masih_ada,
       (t.id is not null and btrim(t.tindakan) = btrim(c.kontrol_lama)
         and coalesce(btrim(t.pic), '') = '' and t.tenggat is null
         and t.status = 'rencana' and coalesce(btrim(t.bukti), '') = '') as boleh_hapus_tindakan
  from public.cadangan_kontrol_risiko c
  join pilih_batch p on p.batch = c.batch
  left join public.data_risiko r on r.id_risiko = c.id_risiko
  left join public.risiko_tindakan t on t.id = c.id_tindakan
 where c.dibatalkan_pada is null;

delete from public.risiko_tindakan t
 using _batal b, _atur a
 where a.jalankan and b.boleh_hapus_tindakan and t.id = b.id_tindakan;

select set_config('mutu.review_risiko', 'on', false);
update public.data_risiko r
   set penanganan_saat_ini = b.kontrol_lama
  from _batal b, _atur a
 where a.jalankan and b.boleh_kembalikan and r.id_risiko = b.id_risiko;
select set_config('mutu.review_risiko', 'off', false);

update public.cadangan_kontrol_risiko c
   set dibatalkan_pada = now()
  from _batal b, _atur a
 where a.jalankan and c.id = b.id;

select b.batch, b.id_risiko,
       case when b.boleh_kembalikan then 'dikembalikan'
            else 'DIBIARKAN: kolom kontrol sudah diisi lagi' end
         || case when not a.jalankan then ' (pratinjau)' else '' end as kontrol,
       case when b.id_tindakan is null then 'tidak ada (teks sudah ada sebelumnya)'
            when not b.tindakan_masih_ada then 'sudah dihapus sebelumnya'
            when b.boleh_hapus_tindakan then 'dihapus'
            else 'DIBIARKAN: sudah dilengkapi/diubah unit' end
         || case when not a.jalankan and b.tindakan_masih_ada then ' (pratinjau)' else '' end as rencana_penanganan,
       b.kontrol_lama
  from _batal b cross join _atur a
 order by b.id_risiko;
