-- =====================================================================
-- Migrasi: Ceklis Supervisi PMKP (supervisi indikator mutu ke unit)
-- Tanggal : 2026-12-14
-- Syarat  : migrasi sampai 20261214170000 sudah dijalankan.
--
-- Mengikuti formulir "CHECKLIST SUPERVISI PENINGKATAN MUTU DAN KESELAMATAN
-- PASIEN": Hari/Tanggal, Jam, Unit; tabel No | Unsur yang Disupervisi/
-- Diobservasi | Hasil Supervisi (Ya / Tidak) | Permasalahan | Tindak Lanjut;
-- tanda tangan PJ Unit, Petugas Supervisi, dan Ketua Komite Mutu dan
-- Keselamatan Pasien.
--
--   * supervisi_pmkp_butir : daftar unsur ceklis (template). Diisi 11 unsur
--       sesuai formulir; Komite dapat mengubah/menambah/menonaktifkan unsur.
--       Unsur dengan label_keterangan meminta isian tambahan (mis. "Metode
--       yang digunakan untuk mensosialisasikan hasil data").
--       kode_data menautkan unsur ke data pendukung yang dihitung aplikasi
--       (profil indikator, PIC, formulir & rumus, kelengkapan & ketepatan lapor,
--       validasi) -- hanya bantuan bagi petugas, bukan penilaian otomatis.
--   * supervisi_pmkp_sesi  : satu kunjungan supervisi (unit x tanggal/jam,
--       petugas supervisi, PJ unit). Draf -> Selesai; Selesai terkunci, bisa
--       dibuka kembali oleh Komite. data_pendukung = potret data aplikasi
--       saat supervisi (jsonb).
--   * supervisi_pmkp_hasil : salinan unsur saat sesi dibuat + penilaian.
--   * RPC buat_sesi_supervisi_pmkp(unit, tanggal, jam, petugas, pj_unit).
--
-- Aturan selesai: semua unsur dinilai; unsur "Tidak" wajib berisi
-- permasalahan; unsur dengan isian tambahan yang dinilai "Ya" wajib diisi
-- keterangannya. Kepatuhan = jumlah "Ya" / jumlah unsur x 100%.
-- Akses: tulis hanya Komite (role administrator). Unit membaca hasil
-- supervisi unitnya sendiri yang sudah Selesai (umpan balik).
-- Halaman supervisi_pmkp.html ditambahkan ke role administrator.
-- Ganti Nama Unit otomatis ikut (kolom unit_kerja). Aman dijalankan ulang.
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 1. Tabel
-- ---------------------------------------------------------------------
create table if not exists public.supervisi_pmkp_butir (
  id               uuid primary key default gen_random_uuid(),
  urut             int not null default 0,
  nomor            text check (length(nomor) <= 10),          -- kosong = sub-unsur tanpa nomor (seperti di formulir)
  unsur            text not null check (length(btrim(unsur)) between 1 and 500),
  label_keterangan text check (length(label_keterangan) <= 200),
  kode_data        text check (kode_data in ('profil', 'pic', 'definisi', 'formulir', 'kesesuaian', 'ketepatan', 'validasi')),
  aktif            boolean not null default true,
  diperbarui_pada  timestamptz not null default now()
);
create index if not exists supervisi_pmkp_butir_urut_idx on public.supervisi_pmkp_butir (urut);

create table if not exists public.supervisi_pmkp_sesi (
  id               uuid primary key default gen_random_uuid(),
  unit_kerja       text not null,
  tanggal          date not null default current_date,
  jam              time,
  petugas          text not null check (length(btrim(petugas)) between 1 and 300),
  pj_unit          text check (length(pj_unit) <= 300),
  catatan          text check (length(catatan) <= 8000),
  status           text not null default 'draft' check (status in ('draft', 'selesai')),
  jml_butir        int not null default 0,
  jml_ya           int not null default 0,
  jml_tidak        int not null default 0,
  kepatuhan        numeric(5,2),
  data_pendukung   jsonb,
  dibuat_oleh      text,
  dibuat_pada      timestamptz not null default now(),
  diperbarui_pada  timestamptz not null default now(),
  selesai_pada     timestamptz
);
create index if not exists supervisi_pmkp_sesi_tanggal_idx on public.supervisi_pmkp_sesi (tanggal desc);
create index if not exists supervisi_pmkp_sesi_unit_idx    on public.supervisi_pmkp_sesi (unit_kerja, status);

create table if not exists public.supervisi_pmkp_hasil (
  id               uuid primary key default gen_random_uuid(),
  id_sesi          uuid not null references public.supervisi_pmkp_sesi(id) on delete cascade,
  id_butir         uuid references public.supervisi_pmkp_butir(id) on delete set null,
  urut             int not null,
  nomor            text,
  unsur            text not null,
  label_keterangan text,
  kode_data        text,
  hasil            text check (hasil in ('ya', 'tidak')),
  keterangan       text check (length(keterangan) <= 2000),
  permasalahan     text check (length(permasalahan) <= 4000),
  tindak_lanjut    text check (length(tindak_lanjut) <= 4000),
  diperbarui_pada  timestamptz not null default now()
);
create index if not exists supervisi_pmkp_hasil_sesi_idx  on public.supervisi_pmkp_hasil (id_sesi, urut);
create index if not exists supervisi_pmkp_hasil_butir_idx on public.supervisi_pmkp_hasil (id_butir);

-- ---------------------------------------------------------------------
-- 2. Unsur bawaan sesuai formulir (hanya bila daftar masih kosong)
-- ---------------------------------------------------------------------
insert into public.supervisi_pmkp_butir (urut, nomor, unsur, label_keterangan, kode_data)
select v.urut, v.nomor, v.unsur, v.label_keterangan, v.kode_data
  from (values
    (10,  '1', 'Profil Indikator Mutu (Kamus Indikator) tersedia di unit kerja', null, 'profil'),
    (15,  '',  'Penunjukan PIC Mutu', null, 'pic'),
    (20,  '2', 'PIC Mutu memahami definisi operasional, numerator, dan denominator indikator', null, 'definisi'),
    (30,  '3', 'Ketersediaan form pengumpulan data indikator mutu', null, 'formulir'),
    (40,  '4', 'Kesesuaian form pengumpulan data indikator mutu', null, 'kesesuaian'),
    (45,  '',  'Pengumpul data memahami cara mengisi form pengumpulan data', null, null),
    (50,  '5', 'Ketepatan waktu pengiriman laporan indikator mutu', null, 'ketepatan'),
    (60,  '6', 'Ketepatan penginputan data', null, 'validasi'),
    (70,  '7', 'Pengetahuan dan pemahaman seluruh anggota mengenai indikator mutu yang dimiliki', null, null),
    (80,  '8', 'Sosialisasi hasil capaian data indikator mutu kepada seluruh anggota', null, null),
    (90,  '9', 'Metode yang digunakan untuk mensosialisasikan hasil data', 'Metode sosialisasi', null)
  ) as v(urut, nomor, unsur, label_keterangan, kode_data)
 where not exists (select 1 from public.supervisi_pmkp_butir);

-- ---------------------------------------------------------------------
-- 3. Penjaga: selesai terkunci, syarat selesai, hitung kepatuhan
-- ---------------------------------------------------------------------
create or replace function public.jaga_supervisi_pmkp_sesi()
returns trigger language plpgsql set search_path = public as $$
declare
  v_bypass boolean := coalesce(current_setting('mutu.lewati_audit', true), '') = 'on';
  v_total int; v_ya int; v_tidak int; v_belum int; v_tanpa_masalah int; v_tanpa_ket int;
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
    new.unit_kerja := old.unit_kerja; new.dibuat_oleh := old.dibuat_oleh; new.dibuat_pada := old.dibuat_pada;
    if old.status = 'selesai' and new.status = 'selesai' then
      raise exception 'Supervisi sudah selesai dan terkunci. Buka kembali untuk mengubah.';
    end if;
  end if;

  select count(*), count(*) filter (where hasil = 'ya'), count(*) filter (where hasil = 'tidak'),
         count(*) filter (where hasil is null),
         count(*) filter (where hasil = 'tidak' and coalesce(btrim(permasalahan), '') = ''),
         count(*) filter (where hasil = 'ya' and label_keterangan is not null and coalesce(btrim(keterangan), '') = '')
    into v_total, v_ya, v_tidak, v_belum, v_tanpa_masalah, v_tanpa_ket
    from public.supervisi_pmkp_hasil where id_sesi = new.id;
  new.jml_butir := v_total;

  if new.status = 'selesai' then
    if v_total = 0 then raise exception 'Supervisi belum berisi unsur ceklis.'; end if;
    if v_belum > 0 then raise exception 'Masih ada % unsur yang belum dinilai.', v_belum; end if;
    if v_tanpa_masalah > 0 then raise exception '% unsur bernilai Tidak belum diisi permasalahannya.', v_tanpa_masalah; end if;
    if v_tanpa_ket > 0 then raise exception '% unsur bernilai Ya belum diisi keterangan tambahannya (mis. metode sosialisasi).', v_tanpa_ket; end if;
    new.jml_ya := v_ya; new.jml_tidak := v_tidak;
    new.kepatuhan := round(v_ya * 100.0 / v_total, 2);
    new.selesai_pada := now();
  else
    new.kepatuhan := null; new.selesai_pada := null; new.jml_ya := 0; new.jml_tidak := 0;
  end if;
  new.diperbarui_pada := now();
  return new;
end $$;
drop trigger if exists jaga_supervisi_pmkp_sesi on public.supervisi_pmkp_sesi;
create trigger jaga_supervisi_pmkp_sesi before insert or update or delete on public.supervisi_pmkp_sesi
  for each row execute function public.jaga_supervisi_pmkp_sesi();

-- Penilaian hanya selama sesi draf; salinan unsur tidak bisa diubah
create or replace function public.jaga_supervisi_pmkp_hasil()
returns trigger language plpgsql set search_path = public as $$
declare v_status text;
begin
  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  -- Unsur template dihapus (on delete set null): tautan dilepas, riwayat tetap
  if tg_op = 'UPDATE' and old.id_butir is not null and new.id_butir is null
     and (new.hasil, new.keterangan, new.permasalahan, new.tindak_lanjut)
         is not distinct from (old.hasil, old.keterangan, old.permasalahan, old.tindak_lanjut) then
    return new;
  end if;
  select status into v_status from public.supervisi_pmkp_sesi
   where id = case when tg_op = 'DELETE' then old.id_sesi else new.id_sesi end;
  if v_status = 'selesai' then
    raise exception 'Supervisi sudah selesai dan terkunci. Buka kembali untuk mengubah penilaian.';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' then
    new.id_sesi := old.id_sesi; new.id_butir := old.id_butir; new.urut := old.urut; new.nomor := old.nomor;
    new.unsur := old.unsur; new.label_keterangan := old.label_keterangan; new.kode_data := old.kode_data;
  end if;
  new.keterangan := nullif(btrim(new.keterangan), '');
  new.permasalahan := nullif(btrim(new.permasalahan), '');
  new.tindak_lanjut := nullif(btrim(new.tindak_lanjut), '');
  new.diperbarui_pada := now();
  return new;
end $$;
drop trigger if exists jaga_supervisi_pmkp_hasil on public.supervisi_pmkp_hasil;
create trigger jaga_supervisi_pmkp_hasil before insert or update or delete on public.supervisi_pmkp_hasil
  for each row execute function public.jaga_supervisi_pmkp_hasil();

create or replace function public.jaga_supervisi_pmkp_butir()
returns trigger language plpgsql set search_path = public as $$
begin
  new.unsur := btrim(new.unsur);
  new.nomor := nullif(btrim(new.nomor), '');
  new.label_keterangan := nullif(btrim(new.label_keterangan), '');
  new.diperbarui_pada := now();
  return new;
end $$;
drop trigger if exists jaga_supervisi_pmkp_butir on public.supervisi_pmkp_butir;
create trigger jaga_supervisi_pmkp_butir before insert or update on public.supervisi_pmkp_butir
  for each row execute function public.jaga_supervisi_pmkp_butir();
-- rapikan nomor kosong pada data bawaan
update public.supervisi_pmkp_butir set nomor = nomor where nomor = '';

-- ---------------------------------------------------------------------
-- 4. RPC: buat sesi + salin unsur aktif
-- ---------------------------------------------------------------------
create or replace function public.buat_sesi_supervisi_pmkp(
  p_unit text, p_tanggal date, p_jam time, p_petugas text, p_pj_unit text default null
) returns uuid
language plpgsql security invoker set search_path = public as $$
declare v_id uuid; v_unit text; v_n int;
begin
  if auth.uid() is not null and not public.mutu_is_admin() then
    raise exception 'Hanya Komite Mutu yang dapat melakukan supervisi.';
  end if;
  select nama_unit into v_unit from public.master_unit where lower(btrim(nama_unit)) = lower(btrim(p_unit)) limit 1;
  if v_unit is null then raise exception 'Unit "%" tidak terdaftar di Pengaturan Unit Kerja.', p_unit; end if;
  if coalesce(btrim(p_petugas), '') = '' then raise exception 'Nama petugas supervisi wajib diisi.'; end if;

  insert into public.supervisi_pmkp_sesi (unit_kerja, tanggal, jam, petugas, pj_unit)
  values (v_unit, coalesce(p_tanggal, current_date), p_jam, btrim(p_petugas), nullif(btrim(p_pj_unit), ''))
  returning id into v_id;

  insert into public.supervisi_pmkp_hasil (id_sesi, id_butir, urut, nomor, unsur, label_keterangan, kode_data)
  select v_id, b.id, row_number() over (order by b.urut, b.id)::int, b.nomor, b.unsur, b.label_keterangan, b.kode_data
    from public.supervisi_pmkp_butir b
   where b.aktif;
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'Belum ada unsur ceklis yang aktif. Atur di Kelola Unsur Ceklis.'; end if;

  update public.supervisi_pmkp_sesi set status = 'draft' where id = v_id;   -- hitung jumlah unsur
  return v_id;
end $$;
revoke all on function public.buat_sesi_supervisi_pmkp(text, date, time, text, text) from public, anon;
grant execute on function public.buat_sesi_supervisi_pmkp(text, date, time, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 5. Hak akses (RLS)
-- ---------------------------------------------------------------------
alter table public.supervisi_pmkp_butir enable row level security;
alter table public.supervisi_pmkp_sesi  enable row level security;
alter table public.supervisi_pmkp_hasil enable row level security;
grant select, insert, update, delete on public.supervisi_pmkp_butir, public.supervisi_pmkp_sesi, public.supervisi_pmkp_hasil to authenticated;
revoke all on public.supervisi_pmkp_butir, public.supervisi_pmkp_sesi, public.supervisi_pmkp_hasil from anon;

drop policy if exists supervisi_pmkp_butir_baca on public.supervisi_pmkp_butir;
create policy supervisi_pmkp_butir_baca on public.supervisi_pmkp_butir for select to authenticated using (true);
drop policy if exists supervisi_pmkp_butir_tulis on public.supervisi_pmkp_butir;
create policy supervisi_pmkp_butir_tulis on public.supervisi_pmkp_butir for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

drop policy if exists supervisi_pmkp_sesi_baca on public.supervisi_pmkp_sesi;
create policy supervisi_pmkp_sesi_baca on public.supervisi_pmkp_sesi for select to authenticated
  using ((select public.mutu_is_admin()) or (status = 'selesai' and unit_kerja = (select public.mutu_unit())));
drop policy if exists supervisi_pmkp_sesi_tulis on public.supervisi_pmkp_sesi;
create policy supervisi_pmkp_sesi_tulis on public.supervisi_pmkp_sesi for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

drop policy if exists supervisi_pmkp_hasil_baca on public.supervisi_pmkp_hasil;
create policy supervisi_pmkp_hasil_baca on public.supervisi_pmkp_hasil for select to authenticated
  using ((select public.mutu_is_admin())
         or exists (select 1 from public.supervisi_pmkp_sesi s
                     where s.id = supervisi_pmkp_hasil.id_sesi and s.status = 'selesai'
                       and s.unit_kerja = (select public.mutu_unit())));
drop policy if exists supervisi_pmkp_hasil_tulis on public.supervisi_pmkp_hasil;
create policy supervisi_pmkp_hasil_tulis on public.supervisi_pmkp_hasil for all to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

-- Log Audit: sesi (buat, ubah status, hapus) dan perubahan daftar unsur
drop trigger if exists audit_supervisi_pmkp_sesi on public.supervisi_pmkp_sesi;
create trigger audit_supervisi_pmkp_sesi after insert or update or delete on public.supervisi_pmkp_sesi
  for each row execute function public.audit_catat('id');
drop trigger if exists audit_supervisi_pmkp_butir on public.supervisi_pmkp_butir;
create trigger audit_supervisi_pmkp_butir after insert or update or delete on public.supervisi_pmkp_butir
  for each row execute function public.audit_catat('id');

-- ---------------------------------------------------------------------
-- 6. Halaman untuk role administrator
-- ---------------------------------------------------------------------
update public.role_permissions
   set allowed_pages = concat_ws(',', nullif(allowed_pages, ''), 'supervisi_pmkp.html')
 where is_admin
   and coalesce(allowed_pages, '') not like '%supervisi_pmkp.html%';

commit;
