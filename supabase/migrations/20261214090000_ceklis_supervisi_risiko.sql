-- =====================================================================
-- Migrasi: Ceklis Supervisi Risiko (pemantauan rencana penanganan oleh Komite)
-- Tanggal : 2026-12-14
-- Syarat  : migrasi sampai 20261213090000 sudah dijalankan
--           (termasuk 20260928170000_manajemen_risiko).
--
-- Komite Mutu melakukan supervisi ke unit memakai ceklis berformat
-- "Supervisi Risiko": No | Jenis Risiko | Langkah Mitigasi | Status
-- (Sesuai / Tidak Sesuai) | Catatan/Temuan | Tindakan yang Diambil.
--
-- ISI ceklis diambil dari Risk Register unit yang disupervisi:
--   * Jenis Risiko     = risiko unit berstatus AKTIF (sudah diverifikasi),
--                        dikelompokkan per kategori risiko (A. Risiko Klinis, dst.)
--   * Langkah Mitigasi = rencana penanganan risiko itu (risiko_tindakan,
--                        selain yang Batal), beserta PIC dan tenggatnya.
-- Saat supervisi dibuat, butir DISALIN ke supervisi_hasil, sehingga perubahan
-- Risk Register sesudahnya tidak mengubah hasil supervisi yang sudah ada.
--
--   * supervisi_sesi  : satu kunjungan supervisi (unit x tanggal/jam, pelaksana,
--       pendamping unit). Draft -> Selesai; Selesai terkunci, bisa dibuka
--       kembali oleh Komite.
--   * supervisi_hasil : salinan butir + penilaian per langkah.
--   * RPC buat_sesi_supervisi(unit, tanggal, jam, pelaksana, pendamping,
--       id_risiko[] opsional) membuat sesi + menyalin butir sekaligus.
--
-- Aturan: menyelesaikan sesi wajib semua langkah dinilai, dan langkah
-- Tidak Sesuai wajib berisi catatan/temuan. Kepatuhan = Sesuai / jumlah
-- langkah x 100%.
-- Akses: tulis hanya role administrator (Komite). Unit kerja dapat MEMBACA
-- hasil supervisi unitnya sendiri yang sudah Selesai (umpan balik).
-- Halaman ceklis_supervisi.html ditambahkan ke role administrator.
-- Ganti Nama Unit otomatis ikut (kolom unit_kerja).
-- Aman dijalankan ulang. Bila rancangan awal (template ceklis, versi pagi
-- 14/12/2026) sempat dijalankan dan belum dipakai, objeknya dibersihkan.
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 0. Bersihkan rancangan awal berbasis template (bila sempat dijalankan)
-- ---------------------------------------------------------------------
do $$
declare v_n bigint;
begin
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'supervisi_sesi' and column_name = 'id_ceklis') then
    execute 'select count(*) from public.supervisi_sesi' into v_n;
    if v_n > 0 then
      raise exception 'Ada % supervisi dari rancangan awal (template ceklis). Hapus dulu (delete from public.supervisi_sesi) bila memang data uji, lalu jalankan ulang migrasi ini.', v_n;
    end if;
    drop table if exists public.supervisi_hasil cascade;
    drop table if exists public.supervisi_sesi cascade;
    raise notice 'Tabel supervisi rancangan awal dihapus.';
  end if;
  drop table if exists public.supervisi_ceklis cascade;
  drop function if exists public.buat_sesi_supervisi(uuid, text, date, time, text, text);
  drop function if exists public.jaga_supervisi_ceklis();
end $$;

-- ---------------------------------------------------------------------
-- 1. Tabel
-- ---------------------------------------------------------------------
create table if not exists public.supervisi_sesi (
  id               uuid primary key default gen_random_uuid(),
  unit_kerja       text not null,
  tanggal          date not null default current_date,
  jam              time,
  pelaksana        text not null check (length(btrim(pelaksana)) between 1 and 300),
  pendamping       text,
  catatan          text check (length(catatan) <= 8000),
  status           text not null default 'draft' check (status in ('draft', 'selesai')),
  jml_risiko       int not null default 0,
  jml_butir        int not null default 0,
  jml_sesuai       int not null default 0,
  jml_tidak_sesuai int not null default 0,
  kepatuhan        numeric(5,2),
  dibuat_oleh      text,
  dibuat_pada      timestamptz not null default now(),
  diperbarui_pada  timestamptz not null default now(),
  selesai_pada     timestamptz
);
create index if not exists supervisi_sesi_tanggal_idx on public.supervisi_sesi (tanggal desc);
create index if not exists supervisi_sesi_unit_idx    on public.supervisi_sesi (unit_kerja, status);

-- Salinan butir saat sesi dibuat (tanpa foreign key ke Risk Register, supaya
-- riwayat tetap utuh walau risiko/tindakan kemudian diubah, ditutup, atau dihapus)
create table if not exists public.supervisi_hasil (
  id               uuid primary key default gen_random_uuid(),
  id_sesi          uuid not null references public.supervisi_sesi(id) on delete cascade,
  urut             int not null,
  id_risiko        text not null,
  kategori_risiko  text,
  jenis_risiko     text not null,           -- pernyataan risiko (risiko_teridentifikasi)
  tingkat_risiko   text,
  id_tindakan      uuid not null,           -- risiko_tindakan.id
  opsi             text,
  langkah          text not null,           -- rencana penanganan (risiko_tindakan.tindakan)
  pic              text,
  tenggat          date,
  status_rencana   text,                    -- status rencana saat supervisi dibuat
  status           text check (status in ('sesuai', 'tidak_sesuai')),
  temuan           text check (length(temuan) <= 4000),
  tindakan_diambil text check (length(tindakan_diambil) <= 4000),
  diperbarui_pada  timestamptz not null default now(),
  unique (id_sesi, id_tindakan)
);
create index if not exists supervisi_hasil_sesi_idx     on public.supervisi_hasil (id_sesi, urut);
create index if not exists supervisi_hasil_tindakan_idx on public.supervisi_hasil (id_tindakan);

-- ---------------------------------------------------------------------
-- 2. Penjaga sesi: selesai terkunci, syarat selesai, hitung kepatuhan
-- ---------------------------------------------------------------------
create or replace function public.jaga_supervisi_sesi()
returns trigger language plpgsql set search_path = public as $$
declare
  v_bypass boolean := coalesce(current_setting('mutu.lewati_audit', true), '') = 'on';
  v_belum int; v_tanpa_temuan int; v_total int; v_sesuai int; v_tidak int; v_risiko int;
begin
  if tg_op = 'DELETE' then
    if old.status = 'selesai' and not v_bypass then
      raise exception 'Supervisi yang sudah selesai tidak dapat dihapus. Buka kembali dulu bila memang perlu dihapus.';
    end if;
    return old;
  end if;

  if v_bypass then return new; end if;

  if tg_op = 'INSERT' then
    if new.status <> 'draft' then raise exception 'Supervisi baru selalu dimulai sebagai draf.'; end if;
    new.dibuat_oleh := coalesce(new.dibuat_oleh, (select nama_lengkap from public.profiles where id = auth.uid()), 'sistem');
  else
    -- Unit & pembuat tidak berubah setelah sesi dibuat (isi ceklis berasal dari unit itu)
    new.unit_kerja := old.unit_kerja; new.dibuat_oleh := old.dibuat_oleh; new.dibuat_pada := old.dibuat_pada;
    if old.status = 'selesai' and new.status = 'selesai' then
      raise exception 'Supervisi sudah selesai dan terkunci. Buka kembali untuk mengubah.';
    end if;
  end if;

  select count(*), count(*) filter (where status = 'sesuai'), count(*) filter (where status = 'tidak_sesuai'),
         count(*) filter (where status is null),
         count(*) filter (where status = 'tidak_sesuai' and coalesce(btrim(temuan), '') = ''),
         count(distinct id_risiko)
    into v_total, v_sesuai, v_tidak, v_belum, v_tanpa_temuan, v_risiko
    from public.supervisi_hasil where id_sesi = new.id;
  new.jml_butir := v_total; new.jml_risiko := v_risiko;

  if new.status = 'selesai' then
    if v_total = 0 then raise exception 'Supervisi belum berisi langkah mitigasi.'; end if;
    if v_belum > 0 then raise exception 'Masih ada % langkah yang belum dinilai.', v_belum; end if;
    if v_tanpa_temuan > 0 then
      raise exception '% langkah Tidak Sesuai belum diisi catatan/temuan.', v_tanpa_temuan;
    end if;
    new.jml_sesuai := v_sesuai; new.jml_tidak_sesuai := v_tidak;
    new.kepatuhan := round(v_sesuai * 100.0 / v_total, 2);
    new.selesai_pada := now();
  else
    new.kepatuhan := null; new.selesai_pada := null;
    new.jml_sesuai := 0; new.jml_tidak_sesuai := 0;
  end if;
  new.diperbarui_pada := now();
  return new;
end $$;
drop trigger if exists jaga_supervisi_sesi on public.supervisi_sesi;
create trigger jaga_supervisi_sesi before insert or update or delete on public.supervisi_sesi
  for each row execute function public.jaga_supervisi_sesi();

-- Butir hanya bisa dinilai selama sesi masih draf; salinan butir tidak bisa diubah
create or replace function public.jaga_supervisi_hasil()
returns trigger language plpgsql set search_path = public as $$
declare v_status text;
begin
  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  select status into v_status from public.supervisi_sesi
   where id = case when tg_op = 'DELETE' then old.id_sesi else new.id_sesi end;
  if v_status = 'selesai' then
    raise exception 'Supervisi sudah selesai dan terkunci. Buka kembali untuk mengubah penilaian.';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' then
    new.id_sesi := old.id_sesi; new.urut := old.urut; new.id_risiko := old.id_risiko;
    new.kategori_risiko := old.kategori_risiko; new.jenis_risiko := old.jenis_risiko; new.tingkat_risiko := old.tingkat_risiko;
    new.id_tindakan := old.id_tindakan; new.opsi := old.opsi; new.langkah := old.langkah;
    new.pic := old.pic; new.tenggat := old.tenggat; new.status_rencana := old.status_rencana;
  end if;
  new.temuan := nullif(btrim(new.temuan), '');
  new.tindakan_diambil := nullif(btrim(new.tindakan_diambil), '');
  new.diperbarui_pada := now();
  return new;
end $$;
drop trigger if exists jaga_supervisi_hasil on public.supervisi_hasil;
create trigger jaga_supervisi_hasil before insert or update or delete on public.supervisi_hasil
  for each row execute function public.jaga_supervisi_hasil();

-- ---------------------------------------------------------------------
-- 3. RPC: buat sesi + salin risiko aktif & rencana penanganan unit
--    p_id_risiko kosong = semua risiko aktif unit yang punya rencana.
-- ---------------------------------------------------------------------
create or replace function public.buat_sesi_supervisi(
  p_unit text, p_tanggal date, p_jam time, p_pelaksana text,
  p_pendamping text default null, p_id_risiko text[] default null
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare v_id uuid; v_unit text; v_n int;
begin
  if auth.uid() is not null and not public.mutu_is_admin() then
    raise exception 'Hanya Komite Mutu yang dapat melakukan supervisi.';
  end if;
  select nama_unit into v_unit from public.master_unit where lower(btrim(nama_unit)) = lower(btrim(p_unit)) limit 1;
  if v_unit is null then raise exception 'Unit "%" tidak terdaftar di Pengaturan Unit Kerja.', p_unit; end if;

  insert into public.supervisi_sesi (unit_kerja, tanggal, jam, pelaksana, pendamping)
  values (v_unit, coalesce(p_tanggal, current_date), p_jam, btrim(p_pelaksana), nullif(btrim(p_pendamping), ''))
  returning id into v_id;

  insert into public.supervisi_hasil (id_sesi, urut, id_risiko, kategori_risiko, jenis_risiko, tingkat_risiko,
                                      id_tindakan, opsi, langkah, pic, tenggat, status_rencana)
  select v_id,
         row_number() over (order by coalesce(nullif(btrim(r.kategori_risiko), ''), 'L'),
                                     case r.tingkat_risiko when 'Ekstrem' then 1 when 'Tinggi' then 2 when 'Moderat' then 3 else 4 end,
                                     r.id_risiko, t.dibuat_pada, t.id)::int,
         r.id_risiko, nullif(btrim(r.kategori_risiko), ''), btrim(r.risiko_teridentifikasi), r.tingkat_risiko,
         t.id, t.opsi, btrim(t.tindakan), nullif(btrim(t.pic), ''), t.tenggat, t.status
    from public.data_risiko r
    join public.risiko_tindakan t on t.id_risiko = r.id_risiko and t.status <> 'batal' and coalesce(btrim(t.tindakan), '') <> ''
   where lower(btrim(r.unit_kerja)) = lower(v_unit)
     and r.status = 'aktif'
     and coalesce(btrim(r.risiko_teridentifikasi), '') <> ''
     and (p_id_risiko is null or cardinality(p_id_risiko) = 0 or r.id_risiko = any (p_id_risiko));
  get diagnostics v_n = row_count;
  if v_n = 0 then
    raise exception 'Unit % belum punya risiko Aktif dengan rencana penanganan di Risk Register.', v_unit;
  end if;

  update public.supervisi_sesi set status = 'draft' where id = v_id;  -- hitung jumlah risiko & langkah
  return v_id;
end $$;
revoke all on function public.buat_sesi_supervisi(text, date, time, text, text, text[]) from public, anon;
grant execute on function public.buat_sesi_supervisi(text, date, time, text, text, text[]) to authenticated;

-- ---------------------------------------------------------------------
-- 4. Hak akses (RLS)
-- ---------------------------------------------------------------------
alter table public.supervisi_sesi  enable row level security;
alter table public.supervisi_hasil enable row level security;
grant select, insert, update, delete on public.supervisi_sesi, public.supervisi_hasil to authenticated;
revoke all on public.supervisi_sesi, public.supervisi_hasil from anon;

drop policy if exists supervisi_sesi_baca on public.supervisi_sesi;
create policy supervisi_sesi_baca on public.supervisi_sesi for select to authenticated
  using ((select public.mutu_is_admin()) or (status = 'selesai' and unit_kerja = (select public.mutu_unit())));
drop policy if exists supervisi_sesi_tulis on public.supervisi_sesi;
create policy supervisi_sesi_tulis on public.supervisi_sesi for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

drop policy if exists supervisi_hasil_baca on public.supervisi_hasil;
create policy supervisi_hasil_baca on public.supervisi_hasil for select to authenticated
  using ((select public.mutu_is_admin())
         or exists (select 1 from public.supervisi_sesi s
                     where s.id = supervisi_hasil.id_sesi and s.status = 'selesai'
                       and s.unit_kerja = (select public.mutu_unit())));
drop policy if exists supervisi_hasil_tulis on public.supervisi_hasil;
create policy supervisi_hasil_tulis on public.supervisi_hasil for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

-- Log Audit: pembuatan, perubahan status, dan penghapusan sesi
-- (penilaian per langkah tidak dicatat satu per satu karena tersimpan otomatis)
drop trigger if exists audit_supervisi_sesi on public.supervisi_sesi;
create trigger audit_supervisi_sesi after insert or update or delete on public.supervisi_sesi
  for each row execute function public.audit_catat('id');

-- ---------------------------------------------------------------------
-- 5. Halaman untuk role administrator
-- ---------------------------------------------------------------------
update public.role_permissions
   set allowed_pages = concat_ws(',', nullif(allowed_pages, ''), 'ceklis_supervisi.html')
 where is_admin
   and coalesce(allowed_pages, '') not like '%ceklis_supervisi.html%';

commit;

-- Periksa unit yang sudah bisa disupervisi (punya risiko Aktif dengan rencana):
--   select r.unit_kerja, count(distinct r.id_risiko) as risiko, count(t.id) as langkah
--     from public.data_risiko r join public.risiko_tindakan t on t.id_risiko = r.id_risiko and t.status <> 'batal'
--    where r.status = 'aktif' group by 1 order by 1;
