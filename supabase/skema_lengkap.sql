--
-- PostgreSQL database dump
--


-- Dumped from database version 17.6
-- Dumped by pg_dump version 17.12 (Debian 17.12-1.pgdg13+1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: _cek_batas_kiriman(text, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._cek_batas_kiriman(p_jenis text, p_maks integer, p_menit integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_ip    text;
  v_kunci text;
  v_hitung int;
begin
  v_ip := split_part(coalesce(
            current_setting('request.headers', true)::json ->> 'x-forwarded-for',
            current_setting('request.headers', true)::json ->> 'x-real-ip', ''), ',', 1);
  v_ip := trim(v_ip);
  if v_ip = '' then return; end if;   -- tidak lewat API (mis. SQL Editor)

  v_kunci := p_jenis || ':' || md5(v_ip || ':pmkp');

  delete from public.batas_kiriman where waktu < now() - interval '1 day';

  select count(*) into v_hitung
    from public.batas_kiriman
   where kunci = v_kunci and waktu > now() - make_interval(mins => p_menit);

  if v_hitung >= p_maks then
    raise exception 'Terlalu banyak kiriman dari jaringan ini. Silakan coba lagi dalam % menit.', p_menit
      using errcode = 'P0001';
  end if;

  insert into public.batas_kiriman (kunci) values (v_kunci);
end $$;


--
-- Name: _ganti_unit_di_akses_kolom(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._ganti_unit_di_akses_kolom(p_lama text, p_baru text) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_lama text := lower(btrim(coalesce(p_lama, '')));
  v_baru text := btrim(coalesce(p_baru, ''));
  v_n int := 0;
begin
  if v_lama = '' or v_baru = '' or v_lama = lower(v_baru) then
    return 0;
  end if;

  with kolom_baru as (
    select f.id_form,
           jsonb_agg(
             case
               when jsonb_typeof(k.v) = 'object'
                and exists (select 1 from unnest(string_to_array(coalesce(k.v ->> 'akses', ''), ',')) x
                             where lower(btrim(x)) = v_lama)
               then jsonb_set(k.v, '{akses}', to_jsonb((
                      select string_agg(d.nm, ', ' order by d.urut)
                        from (select distinct on (lower(a.nm)) a.nm, a.urut
                                from (select case when lower(btrim(x)) = v_lama then v_baru else btrim(x) end as nm, o as urut
                                        from unnest(string_to_array(k.v ->> 'akses', ',')) with ordinality u(x, o)
                                       where btrim(x) <> '') a
                               order by lower(a.nm), a.urut) d)))
               else k.v
             end order by k.o) as kolom
      from public.setup_formulir f
      cross join lateral jsonb_array_elements(f.kolom) with ordinality k(v, o)
     where jsonb_typeof(f.kolom) = 'array'
     group by f.id_form
  )
  update public.setup_formulir s
     set kolom = kb.kolom
    from kolom_baru kb
   where s.id_form = kb.id_form
     and s.kolom is distinct from kb.kolom;
  get diagnostics v_n = row_count;
  return v_n;
end $$;


--
-- Name: _mutu_hitung(jsonb, integer, integer[], text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._mutu_hitung(p_ind jsonb, p_tahun integer, p_bulan integer[] DEFAULT NULL::integer[], p_unit text DEFAULT NULL::text) RETURNS TABLE(kunci text, id_form text, unit_kerja text, bulan integer, jumlah_baris bigint, numerator numeric, denominator numeric, capaian numeric)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  with ind as materialized (
    select x ->> 'kunci' as kunci, x ->> 'id_form' as id_form, x ->> 'satuan' as satuan,
           nullif(btrim(x ->> 'unit_pelaksana'), '') as unit_pelaksana,
           public.mutu_template(x ->> 'tn') as tn, public.mutu_template(x ->> 'td') as td
      from jsonb_array_elements(p_ind) x
     where nullif(x ->> 'id_form', '') is not null
  ),
  -- Satu baris per (indikator, formulir yang dibaca). Rumus sederhana: N & D
  -- dihitung dalam SATU lintasan data formulir indikator (baris "utama").
  jenis as (
    select i.*,
           (i.tn ->> 'tipe' in ('GABUNGAN', 'KONSTAN')) as n_khusus,
           (i.td ->> 'tipe' in ('GABUNGAN', 'KONSTAN')) as d_khusus
      from ind i
  ),
  bagian as materialized (
    select j.kunci, j.id_form as form, true as utama,
           case when j.n_khusus then null else j.tn end as rn, 1::numeric as sn,
           case when j.d_khusus then null else j.td end as rd, 1::numeric as sd
      from jenis j
    union all
    select j.kunci, coalesce(b.id_form, j.id_form), false, b.rumus, b.tanda, null, 0
      from jenis j cross join lateral public.mutu_bagian(j.tn) b
     where j.tn ->> 'tipe' = 'GABUNGAN' and b.rumus ->> 'tipe' is distinct from 'KONSTAN'
    union all
    select j.kunci, coalesce(b.id_form, j.id_form), false, null, 0, b.rumus, b.tanda
      from jenis j cross join lateral public.mutu_bagian(j.td) b
     where j.td ->> 'tipe' = 'GABUNGAN' and b.rumus ->> 'tipe' is distinct from 'KONSTAN'
  ),
  nilai as (
    select b.kunci, d.unit_kerja, d.bulan,
           sum(case when b.rn is null then 0 else b.sn * public.mutu_nilai_rumus(b.rn, d.data_input) end) as vn,
           sum(case when b.rd is null then 0 else b.sd * public.mutu_nilai_rumus(b.rd, d.data_input) end) as vd,
           count(*) filter (where b.utama) as n_utama
      from bagian b
      join public.data_mutu_harian d on d.id_indikator = b.form
     where d.tahun = p_tahun
       and (p_bulan is null or d.bulan = any (p_bulan))
       and (p_unit is null or d.unit_kerja = p_unit)
     group by b.kunci, d.unit_kerja, d.bulan
  ),
  unit_sah as (
    select distinct n.kunci, n.unit_kerja from nilai n where n.n_utama > 0
    union
    select i.kunci, i.unit_pelaksana from ind i where i.unit_pelaksana is not null
  ),
  -- Angka tetap (KONSTAN), baik sebagai rumus utuh maupun bagian dari GABUNGAN
  konst as (
    select k.kunci, k.sisi, sum(k.tanda * coalesce(public.mutu_angka(k.rumus ->> 'nilai'), 0)) as v
      from (
        select j.kunci, s.sisi, b.tanda, b.rumus
          from jenis j
          cross join lateral (values ('N', j.tn), ('D', j.td)) s(sisi, t)
          cross join lateral public.mutu_bagian(s.t) b
         where s.t is not null and b.rumus ->> 'tipe' = 'KONSTAN'
      ) k
     group by k.kunci, k.sisi
  ),
  hasil as (
    select n.kunci, i.id_form, n.unit_kerja, n.bulan, n.n_utama as jumlah_baris, i.satuan,
           case when i.tn is null then 0 else n.vn + coalesce(kn.v, 0) end as n,
           case when i.td is null then 0 else n.vd + coalesce(kd.v, 0) end as d
      from nilai n
      join ind i on i.kunci = n.kunci
      left join konst kn on kn.kunci = n.kunci and kn.sisi = 'N'
      left join konst kd on kd.kunci = n.kunci and kd.sisi = 'D'
     where n.n_utama > 0
        or exists (select 1 from unit_sah s where s.kunci = n.kunci and s.unit_kerja = n.unit_kerja)
  )
  select h.kunci, h.id_form, h.unit_kerja, h.bulan, h.jumlah_baris, h.n, h.d,
         public.mutu_capaian(h.n, h.d, h.satuan)
    from hasil h
$$;


--
-- Name: _mutu_kolom_unit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._mutu_kolom_unit() RETURNS TABLE(tabel text, kolom text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_catalog'
    AS $$
  select c.relname::text, a.attname::text
    from pg_attribute a
    join pg_class c on c.oid = a.attrelid and c.relkind in ('r', 'p')
    join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
   where a.attnum > 0 and not a.attisdropped
     and a.atttypid in ('text'::regtype, 'varchar'::regtype)
     and a.attname in ('unit_kerja', 'unit_pelaksana', 'unit_pelapor', 'unit_terkait', 'unit_penyebab')
     and c.relname not in ('audit_log')
   order by 1, 2
$$;


--
-- Name: _notifikasi_panggil(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public._notifikasi_panggil(p jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_url text; v_aktif boolean; v_token text;
begin
  select url_fungsi, (wa_aktif or email_aktif) into v_url, v_aktif
    from public.pengaturan_notifikasi where id = 1;
  if not coalesce(v_aktif, false) or coalesce(v_url, '') = '' then return; end if;
  select decrypted_secret into v_token from vault.decrypted_secrets where name = 'notifikasi_token';
  if v_token is null then return; end if;
  perform net.http_post(
    url := v_url,
    body := p,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-notifikasi-token', v_token),
    timeout_milliseconds := 20000);
exception when others then
  -- Notifikasi tidak boleh menggagalkan penyimpanan laporan
  raise warning 'Notifikasi tidak dijadwalkan: %', sqlerrm;
end $$;


--
-- Name: akses_kolom_ikut_ganti_nama_unit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.akses_kolom_ikut_ganti_nama_unit() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if coalesce(new.data_baru ->> 'status', '') = 'ok' then
    perform public._ganti_unit_di_akses_kolom(new.data_baru ->> 'lama', new.data_baru ->> 'baru');
  end if;
  return null;
end $$;


--
-- Name: audit_catat(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.audit_catat() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_kolom_id text := tg_argv[0];
  v_lama     jsonb;
  v_baru     jsonb;
  v_berubah  text[];
  v_uid      uuid := auth.uid();   -- NULL jika tanpa login / SQL Editor / service role
  v_nama     text;
  v_role     text;
  v_email    text;
  v_jwt_role text := coalesce(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '');
begin
  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then
    return null;
  end if;

  if tg_op in ('UPDATE', 'DELETE') then v_lama := to_jsonb(old); end if;
  if tg_op in ('INSERT', 'UPDATE') then v_baru := to_jsonb(new); end if;

  if tg_op = 'UPDATE' then
    select array_agg(k order by k) into v_berubah
      from jsonb_object_keys(v_baru) k
     where v_baru -> k is distinct from v_lama -> k;
    if v_berubah is null then
      return null;
    end if;
  end if;

  if v_uid is not null then
    select nama_lengkap, role into v_nama, v_role from public.profiles where id = v_uid;
    select email into v_email from auth.users where id = v_uid;
  elsif v_jwt_role = 'anon' then
    v_email := 'publik (tanpa login)';
  else
    v_email := 'sistem (SQL Editor / Edge Function)';
  end if;

  insert into public.audit_log
    (user_id, user_email, user_nama, user_role, tabel, aksi, id_baris, kolom_berubah, data_lama, data_baru)
  values (v_uid, v_email, v_nama, v_role, tg_table_name, tg_op,
          coalesce(v_baru ->> v_kolom_id, v_lama ->> v_kolom_id),
          v_berubah, v_lama, v_baru);
  return null;
end $$;


--
-- Name: buat_sesi_supervisi(text, date, time without time zone, text, text, text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.buat_sesi_supervisi(p_unit text, p_tanggal date, p_jam time without time zone, p_pelaksana text, p_pendamping text DEFAULT NULL::text, p_id_risiko text[] DEFAULT NULL::text[]) RETURNS uuid
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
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


--
-- Name: buat_sesi_supervisi_pmkp(text, date, time without time zone, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.buat_sesi_supervisi_pmkp(p_unit text, p_tanggal date, p_jam time without time zone, p_petugas text, p_pj_unit text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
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


--
-- Name: buat_sesi_validasi(uuid, text, integer, integer, numeric, integer[], uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.buat_sesi_validasi(p_id_indikator uuid, p_unit text, p_tahun integer, p_bulan integer, p_margin numeric DEFAULT 0.05, p_kolom integer[] DEFAULT NULL::integer[], p_ulang_dari uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  v_ind   record;
  v_rs    boolean := p_unit in ('RS_ALL', 'SELURUH RUMAH SAKIT');
  v_unit  text := case when p_unit in ('RS_ALL', 'SELURUH RUMAH SAKIT') then 'SELURUH RUMAH SAKIT' else p_unit end;
  v_ada   uuid;
  v_pop     int;
  v_jml     int;
  v_A     numeric;
  v_sesi  uuid;
  v_nama  text;
  v_kolom int[];
begin
  if not public.mutu_is_admin() then raise exception 'Validasi hanya dapat dilakukan oleh Komite Mutu (administrator).'; end if;
  if p_margin not in (0.05, 0.10) then raise exception 'Margin error hanya 5%% atau 10%%.'; end if;
  if coalesce(p_unit, '') = '' then raise exception 'Unit wajib dipilih.'; end if;

  select m.id_indikator, m.id_form, m.judul_indikator, m.satuan into v_ind
    from public.master_indikator m where m.id_indikator = p_id_indikator;
  if v_ind.id_indikator is null or coalesce(v_ind.id_form, '') = '' then raise exception 'Indikator tidak ditemukan.'; end if;

  -- Sesi draft yang sudah ada: lanjutkan
  select id into v_ada from public.validasi_sesi
   where id_indikator = p_id_indikator and unit_kerja = v_unit and tahun = p_tahun and bulan = p_bulan and status = 'draft';
  if v_ada is not null then
    return jsonb_build_object('id', v_ada, 'baru', false);
  end if;

  -- Populasi
  select count(*) into v_pop from public.data_mutu_harian d
   where d.id_indikator = v_ind.id_form and d.tahun = p_tahun and d.bulan = p_bulan
     and (v_rs or d.unit_kerja = v_unit);
  if v_pop = 0 then raise exception 'Tidak ada data % untuk % bulan %/%.', v_ind.judul_indikator, v_unit, p_bulan, p_tahun; end if;

  -- Slovin
  v_jml := least(v_pop, ceil(v_pop / (1 + v_pop * p_margin * p_margin))::int);

  -- Capaian populasi (A) dari mesin rumus database
  if v_rs then
    select case when v_ind.judul_indikator ilike '%kepuasan%'
                then round(avg(h.capaian), 2)
                else public.mutu_capaian(sum(h.numerator), sum(h.denominator), v_ind.satuan) end
      into v_A
      from public.hitung_capaian_mutu(p_tahun, array[p_bulan]) h
     where h.id_indikator = p_id_indikator;
  else
    select h.capaian into v_A
      from public.hitung_capaian_mutu(p_tahun, array[p_bulan], v_unit) h
     where h.id_indikator = p_id_indikator and h.unit_kerja = v_unit;
  end if;

  v_kolom := coalesce(p_kolom, public.kolom_rumus_indikator(p_id_indikator), '{}');
  select nama_lengkap into v_nama from public.profiles where id = auth.uid();

  insert into public.validasi_sesi (tahun, bulan, unit_kerja, id_indikator, id_form, judul_indikator, satuan,
                                    margin_error, kolom_cek, populasi, jumlah_sampel, capaian_populasi,
                                    ulang_dari, validator_nama)
  values (p_tahun, p_bulan, v_unit, p_id_indikator, v_ind.id_form, v_ind.judul_indikator, v_ind.satuan,
          p_margin, v_kolom, v_pop, v_jml, v_A, p_ulang_dari, v_nama)
  returning id into v_sesi;

  -- Sampel acak. Seluruh RS: urutan "jatah adil" rn/jumlah_unit membagi sampel
  -- proporsional per unit. Validasi ulang: baris yang pernah jadi sampel sesi
  -- sebelumnya diletakkan paling belakang (dipakai hanya bila populasi kurang).
  insert into public.validasi_sampel (sesi_id, urutan, id_data, unit_kerja, petugas_input, data_petugas)
  select v_sesi, row_number() over (order by x.pernah, x.jatah, x.acak), x.id, x.unit_kerja, x.petugas_input, x.data_input
    from (
      select y.*,
             (row_number() over (partition by y.unit_kerja order by y.acak))::numeric
               / count(*) over (partition by y.unit_kerja) as jatah
        from (
          select d.id, d.unit_kerja, d.petugas_input, d.data_input, random() as acak,
                 (p_ulang_dari is not null and exists (
                    select 1 from public.validasi_sampel s join public.validasi_sesi v on v.id = s.sesi_id
                     where s.id_data = d.id and v.id_indikator = p_id_indikator
                       and v.tahun = p_tahun and v.bulan = p_bulan and v.unit_kerja = v_unit)) as pernah
            from public.data_mutu_harian d
           where d.id_indikator = v_ind.id_form and d.tahun = p_tahun and d.bulan = p_bulan
             and (v_rs or d.unit_kerja = v_unit)
        ) y
    ) x
   order by x.pernah, x.jatah, x.acak
   limit v_jml;

  return jsonb_build_object('id', v_sesi, 'baru', true);
end $$;


--
-- Name: buat_tindak_lanjut_insiden(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.buat_tindak_lanjut_insiden() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then return null; end if;
  if new.status_investigasi = 'Tindak Lanjut' and old.status_investigasi is distinct from 'Tindak Lanjut'
     and coalesce(btrim(new.investigasi_komite->>'tindakan_dilakukan'), btrim(new.investigasi_komite->>'rekomendasi'), '') <> ''
     and not exists (select 1 from public.insiden_tindak_lanjut t where t.id_insiden = new.id_insiden) then
    insert into public.insiden_tindak_lanjut (id_insiden, rekomendasi, tindakan, pic, tenggat)
    values (new.id_insiden,
            nullif(btrim(new.investigasi_komite->>'rekomendasi'), ''),
            coalesce(nullif(btrim(new.investigasi_komite->>'tindakan_dilakukan'), ''), btrim(new.investigasi_komite->>'rekomendasi')),
            nullif(btrim(new.investigasi_komite->>'pj_tindakan'), ''),
            nullif(new.investigasi_komite->>'tenggat_tindakan', '')::date);
  end if;
  return null;
end $$;


--
-- Name: catat_versi_indikator(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catat_versi_indikator() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_mulai date := coalesce(date_trunc('month', new.berlaku_mulai)::date, date '2000-01-01');
  v_nama  text := (select nama_lengkap from public.profiles where id = auth.uid());
begin
  if tg_op = 'UPDATE' and (
     new.id_form is distinct from old.id_form or
     new.template_numerator is distinct from old.template_numerator or
     new.template_denominator is distinct from old.template_denominator or
     new.satuan is distinct from old.satuan or
     new.target is distinct from old.target or
     new.arah_target is distinct from old.arah_target or
     new.unit_pelaksana is distinct from old.unit_pelaksana) then
    delete from public.master_indikator_versi where id_indikator = new.id_indikator and berlaku_mulai >= v_mulai;
    insert into public.master_indikator_versi (id_indikator, berlaku_mulai, id_form, template_numerator, template_denominator,
                                               satuan, target, arah_target, unit_pelaksana, catatan, dibuat_oleh)
    values (new.id_indikator, v_mulai, new.id_form, new.template_numerator, new.template_denominator,
            new.satuan, new.target, new.arah_target, new.unit_pelaksana,
            coalesce(nullif(btrim(new.catatan_perubahan), ''),
                     case when v_mulai = date '2000-01-01' then 'Koreksi untuk seluruh periode'
                          else 'Perubahan mulai ' || to_char(v_mulai, 'MM/YYYY') end),
            coalesce(v_nama, 'sistem'));
  end if;
  new.berlaku_mulai := null;
  new.catatan_perubahan := null;
  return new;
end $$;


--
-- Name: catat_versi_indikator_baru(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catat_versi_indikator_baru() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into public.master_indikator_versi (id_indikator, berlaku_mulai, id_form, template_numerator, template_denominator,
                                             satuan, target, arah_target, unit_pelaksana, catatan, dibuat_oleh)
  values (new.id_indikator, date '2000-01-01', new.id_form, new.template_numerator, new.template_denominator,
          new.satuan, new.target, new.arah_target, new.unit_pelaksana, 'Indikator baru',
          coalesce((select nama_lengkap from public.profiles where id = auth.uid()), 'sistem'))
  on conflict (id_indikator, berlaku_mulai) do nothing;
  return null;
end $$;


--
-- Name: current_role_mutu(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.current_role_mutu() RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select role from public.profiles where id = auth.uid();
$$;


--
-- Name: daftar_duplikat_mutu(integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.daftar_duplikat_mutu(p_tahun integer, p_id_form text DEFAULT NULL::text) RETURNS TABLE(unit_kerja text, id_form text, tahun integer, bulan integer, jumlah bigint, id_simpan uuid, id_hapus uuid[], contoh_isi jsonb, pertama timestamp with time zone, terakhir timestamp with time zone)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  with g as (
    select d.id, d.unit_kerja, d.id_indikator, d.tahun, d.bulan, d.data_input, d.created_at,
           public.mutu_isi_normal(d.data_input) as isi
      from public.data_mutu_harian d
     where d.tahun = p_tahun and (p_id_form is null or d.id_indikator = p_id_form)
  )
  select g.unit_kerja, g.id_indikator, g.tahun, g.bulan, count(*),
         (array_agg(g.id order by g.created_at, g.id))[1],
         (array_agg(g.id order by g.created_at, g.id))[2:],
         (array_agg(g.data_input order by g.created_at, g.id))[1],
         min(g.created_at), max(g.created_at)
    from g
   group by g.unit_kerja, g.id_indikator, g.tahun, g.bulan, g.isi
  having count(*) > 1
   order by count(*) desc, g.id_indikator, g.unit_kerja, g.bulan
$$;


--
-- Name: daftar_unit_publik(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.daftar_unit_publik() RETURNS TABLE(nama_unit text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select nama_unit from public.master_unit
   where coalesce(trim(nama_unit), '') <> ''
   order by nama_unit
$$;


--
-- Name: daftar_unit_tak_terdaftar(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.daftar_unit_tak_terdaftar() RETURNS TABLE(nama text, total bigint, rincian jsonb)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  r record;
  v_sql text := '';
begin
  if not public.mutu_is_admin() then
    raise exception 'Hanya administrator yang boleh melihat daftar ini.';
  end if;

  for r in select * from public._mutu_kolom_unit() loop
    v_sql := v_sql || case when v_sql = '' then '' else ' union all ' end
          || format('select %I::text as nama, %L as asal, count(*) as n from public.%I where %I is not null group by 1',
                    r.kolom, r.tabel || '.' || r.kolom, r.tabel, r.kolom);
  end loop;
  if v_sql = '' then return; end if;

  return query execute
    'select s.nama, sum(s.n)::bigint, jsonb_object_agg(s.asal, s.n)
       from (' || v_sql || ') s
      where btrim(s.nama) <> ''''
        and lower(btrim(s.nama)) not in (''non-unit'', ''-'', ''semua'', ''semua unit'', ''rs_all'')
        and lower(btrim(s.nama)) not like ''semua unit%''
        and not exists (select 1 from public.master_unit m where m.nama_unit = s.nama)
      group by s.nama
      order by 2 desc, 1';
end $$;


--
-- Name: ganti_nama_unit(text, text, boolean, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ganti_nama_unit(p_lama text, p_baru text, p_gabung boolean DEFAULT false, p_uji boolean DEFAULT false) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  v_baru      text := btrim(coalesce(p_baru, ''));
  v_id_lama   uuid;
  v_id_target uuid;
  v_nama_ada  text;
  v_gabung    boolean := false;
  v_jumlah    jsonb := '{}'::jsonb;
  v_total     bigint := 0;
  v_n         bigint;
  r           record;
  v_ada_detail boolean;
  v_form_lama text;
  v_form_target text;
  v_hasil     jsonb;
begin
  if not public.mutu_is_admin() then
    raise exception 'Hanya administrator yang boleh mengganti nama unit.';
  end if;
  if coalesce(p_lama, '') = '' then raise exception 'Nama unit lama wajib diisi.'; end if;
  if v_baru = '' then raise exception 'Nama unit baru wajib diisi.'; end if;
  if v_baru = p_lama then
    return jsonb_build_object('status', 'sama', 'jumlah', '{}'::jsonb, 'total', 0);
  end if;

  -- Satu proses ganti nama pada satu waktu
  perform pg_advisory_xact_lock(hashtextextended('mutu|ganti_nama_unit', 0));

  select id into v_id_lama from public.master_unit where nama_unit = p_lama limit 1;

  -- Nama baru sudah dipakai unit LAIN? (tanpa beda huruf besar/kecil)
  select id, nama_unit into v_id_target, v_nama_ada
    from public.master_unit
   where lower(btrim(nama_unit)) = lower(v_baru)
     and id is distinct from v_id_lama
   limit 1;

  if v_id_target is not null then
    if not p_gabung then
      return jsonb_build_object('status', 'sudah_ada', 'nama_ada', v_nama_ada);
    end if;
    v_gabung := true;
    v_baru := v_nama_ada;   -- ikuti ejaan unit yang sudah ada
  end if;

  if p_uji then
    return jsonb_build_object('status', 'uji', 'lama', p_lama, 'baru', v_baru, 'gabung', v_gabung,
                              'unit_terdaftar', v_id_lama is not null)
           || public.pemakaian_unit(p_lama);
  end if;

  -- Lewati penjaga kunci periode & audit per baris (diganti 1 entri ringkasan)
  perform set_config('mutu.lewati_audit', 'on', true);

  -- Kunci periode: bila digabung, kunci unit lama yang bentrok dengan unit tujuan dibuang
  if to_regclass('public.kunci_periode_mutu') is not null then
    delete from public.kunci_periode_mutu k
     where k.unit_kerja = p_lama
       and exists (select 1 from public.kunci_periode_mutu k2
                    where k2.unit_kerja = v_baru and k2.tahun = k.tahun and k2.bulan = k.bulan);
  end if;

  for r in select * from public._mutu_kolom_unit() loop
    execute format('update public.%I set %I = $2 where %I = $1', r.tabel, r.kolom, r.kolom) using p_lama, v_baru;
    get diagnostics v_n = row_count;
    if v_n > 0 then
      v_jumlah := v_jumlah || jsonb_build_object(r.tabel || '.' || r.kolom, v_n);
      v_total := v_total + v_n;
    end if;
  end loop;

  -- Unit penyebab di detail laporan insiden (JSON)
  select exists (select 1 from pg_attribute
                  where attrelid = to_regclass('public.data_insiden') and attname = 'detail_spesifik'
                    and atttypid = 'jsonb'::regtype and not attisdropped)
    into v_ada_detail;
  if v_ada_detail then
    execute $q$update public.data_insiden
                  set detail_spesifik = jsonb_set(detail_spesifik, '{unit_penyebab}', to_jsonb($2::text))
                where detail_spesifik ->> 'unit_penyebab' = $1$q$ using p_lama, v_baru;
    get diagnostics v_n = row_count;
    if v_n > 0 then
      v_jumlah := v_jumlah || jsonb_build_object('data_insiden.detail_spesifik.unit_penyebab', v_n);
      v_total := v_total + v_n;
    end if;
  end if;

  -- Master unit
  if v_id_lama is not null then
    if v_gabung then
      -- Satukan daftar formulir (urutan: milik unit tujuan dulu), lalu hapus unit lama
      select daftar_form into v_form_target from public.master_unit where id = v_id_target;
      select daftar_form into v_form_lama   from public.master_unit where id = v_id_lama;
      update public.master_unit
         set daftar_form = (
               select string_agg(f, ',' order by urut)
                 from (select f, min(urut) as urut
                         from (select btrim(x) as f, o as urut
                                 from unnest(string_to_array(coalesce(v_form_target, ''), ',')) with ordinality u(x, o)
                               union all
                               select btrim(x), 100000 + o
                                 from unnest(string_to_array(coalesce(v_form_lama, ''), ',')) with ordinality u(x, o)) s
                        where f <> ''
                        group by f) g)
       where id = v_id_target;
      delete from public.master_unit where id = v_id_lama;
    else
      update public.master_unit set nama_unit = v_baru where id = v_id_lama;
    end if;
  end if;

  v_hasil := jsonb_build_object(
    'status', 'ok',
    'lama', p_lama, 'baru', v_baru,
    'gabung', v_gabung,
    'unit_terdaftar', v_id_lama is not null,
    'jumlah', v_jumlah, 'total', v_total);

  perform set_config('mutu.lewati_audit', 'off', true);
  insert into public.audit_log (user_id, user_email, user_nama, user_role, tabel, aksi, id_baris, data_lama, data_baru)
  select auth.uid(), u.email, p.nama_lengkap, p.role, 'master_unit', 'GANTI_NAMA_UNIT', p_lama,
         jsonb_build_object('nama_unit', p_lama), v_hasil
    from (select 1) x
    left join public.profiles p on p.id = auth.uid()
    left join auth.users u on u.id = auth.uid();

  return v_hasil;
end $_$;


--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into public.profiles (id, email, nama_lengkap, role, unit_kerja, status)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'nama_lengkap', new.email),
    coalesce(new.raw_user_meta_data->>'role', 'Staff'),
    new.raw_user_meta_data->>'unit_kerja',
    coalesce(new.raw_user_meta_data->>'status', 'Aktif')
  );
  return new;
end;
$$;


--
-- Name: hitung_capaian_mutu(integer, integer[], text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.hitung_capaian_mutu(p_tahun integer, p_bulan integer[] DEFAULT NULL::integer[], p_unit text DEFAULT NULL::text) RETURNS TABLE(id_indikator uuid, id_form text, unit_kerja text, bulan integer, jumlah_baris bigint, numerator numeric, denominator numeric, capaian numeric, target text, arah_target text)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  with v as (
    select x.*, lead(x.berlaku_mulai) over (partition by x.id_indikator order by x.berlaku_mulai) as berikut
      from public.master_indikator_versi x
      join public.master_indikator m on m.id_indikator = x.id_indikator
  ),
  vb as materialized (
    select v.*,
           array(select b from generate_series(1, 12) b
                  where make_date(p_tahun, b, 1) >= v.berlaku_mulai
                    and (v.berikut is null or make_date(p_tahun, b, 1) < v.berikut)
                    and (p_bulan is null or b = any (p_bulan))
                  order by b) as bln
      from v
     where v.id_form is not null
       and (public.mutu_template(v.template_numerator) is not null
            or public.mutu_template(v.template_denominator) is not null)
  ),
  grp as (
    select vb.bln, jsonb_agg(jsonb_build_object(
             'kunci', vb.id, 'id_form', vb.id_form, 'satuan', vb.satuan,
             'unit_pelaksana', vb.unit_pelaksana,
             'tn', vb.template_numerator, 'td', vb.template_denominator)) as ind
      from vb
     where cardinality(vb.bln) > 0
     group by vb.bln
  )
  select vb.id_indikator, h.id_form, h.unit_kerja, h.bulan, h.jumlah_baris, h.numerator, h.denominator, h.capaian,
         vb.target, vb.arah_target
    from grp
    cross join lateral public._mutu_hitung(grp.ind, p_tahun, grp.bln, p_unit) h
    join vb on vb.id::text = h.kunci
$$;


--
-- Name: impor_data_mutu(jsonb, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.impor_data_mutu(p_rows jsonb, p_sumber text DEFAULT NULL::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_masuk      int := 0;
  v_dilewati   int := 0;
  v_komb_skip  jsonb;
  v_salah      text;
  v_hasil      jsonb;
begin
  if not public.mutu_is_admin() then
    raise exception 'Hanya role administrator yang dapat mengimpor data.';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'Format data tidak valid.';
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    raise exception 'Satu batch maksimal 5.000 baris.';
  end if;

  create temp table _impor on commit drop as
  select x.unit_kerja, x.id_indikator, x.bulan, x.tahun,
         coalesce(nullif(trim(x.petugas_input), ''), 'Impor Google Sheet') as petugas_input,
         x.data_input
    from jsonb_to_recordset(p_rows)
      as x(unit_kerja text, id_indikator text, bulan int, tahun int, petugas_input text, data_input jsonb);

  -- Validasi
  select format('unit "%s" tidak ada di daftar unit', unit_kerja) into v_salah
    from _impor i where not exists (select 1 from public.master_unit u where u.nama_unit = i.unit_kerja) limit 1;
  if v_salah is null then
    select format('formulir "%s" tidak ada di Form Builder', id_indikator) into v_salah
      from _impor i where not exists (select 1 from public.setup_formulir f where f.id_form = i.id_indikator) limit 1;
  end if;
  if v_salah is null then
    select 'bulan/tahun tidak valid' into v_salah
      from _impor where bulan not between 1 and 12 or tahun not between 2000 and 2100 limit 1;
  end if;
  if v_salah is null then
    select 'data_input harus berupa array' into v_salah
      from _impor where jsonb_typeof(data_input) is distinct from 'array' limit 1;
  end if;
  if v_salah is not null then
    raise exception 'Impor dibatalkan: %', v_salah;
  end if;

  -- Cegah input bersamaan saat pengecekan kombinasi
  lock table public.data_mutu_harian in share row exclusive mode;

  -- Kombinasi yang sudah ada di Supabase -> dilewati
  create temp table _ada on commit drop as
  select distinct i.unit_kerja, i.id_indikator, i.bulan, i.tahun
    from _impor i
   where exists (select 1 from public.data_mutu_harian d
                  where d.unit_kerja = i.unit_kerja and d.id_indikator = i.id_indikator
                    and d.bulan = i.bulan and d.tahun = i.tahun);

  select count(*) into v_dilewati
    from _impor i join _ada a using (unit_kerja, id_indikator, bulan, tahun);

  select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) into v_komb_skip from _ada a;

  -- Audit per baris dimatikan untuk impor massal (diganti 1 entri ringkasan)
  perform set_config('mutu.lewati_audit', 'on', true);

  insert into public.data_mutu_harian (unit_kerja, id_indikator, bulan, tahun, petugas_input, data_input)
  select i.unit_kerja, i.id_indikator, i.bulan, i.tahun, i.petugas_input, i.data_input
    from _impor i
   where not exists (select 1 from _ada a
                      where a.unit_kerja = i.unit_kerja and a.id_indikator = i.id_indikator
                        and a.bulan = i.bulan and a.tahun = i.tahun);
  get diagnostics v_masuk = row_count;

  perform set_config('mutu.lewati_audit', 'off', true);

  v_hasil := jsonb_build_object(
    'dimasukkan', v_masuk,
    'dilewati', v_dilewati,
    'kombinasi_dilewati', v_komb_skip
  );

  insert into public.audit_log (user_id, user_email, user_nama, user_role, tabel, aksi, id_baris, data_baru)
  select auth.uid(), u.email, p.nama_lengkap, p.role, 'data_mutu_harian', 'IMPOR',
         left(coalesce(p_sumber, 'Google Sheet'), 200),
         v_hasil - 'kombinasi_dilewati' || jsonb_build_object('jumlah_kombinasi_dilewati', jsonb_array_length(v_komb_skip))
    from (select 1) x
    left join public.profiles p on p.id = auth.uid()
    left join auth.users u on u.id = auth.uid();

  return v_hasil;
end $$;


--
-- Name: institusi_publik(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.institusi_publik() RETURNS TABLE(nama_rs text, nama_singkat text, logo_data text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select nama_rs, nama_singkat, logo_data from public.pengaturan_institusi where id = 1
$$;


--
-- Name: isi_pdsa_terstruktur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_pdsa_terstruktur() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare v_bln text[] := array['Januari','Februari','Maret','April','Mei','Juni','Juli','Agustus','September','Oktober','November','Desember'];
begin
  if new.periode_tahun is null and new.periode_bulan is null and new.periode_analisis is not null then
    select tahun, bulan into new.periode_tahun, new.periode_bulan from public.mutu_baca_periode(new.periode_analisis);
  end if;
  if new.periode_tahun is not null and new.periode_bulan is not null then
    new.periode_analisis := v_bln[new.periode_bulan] || ' ' || new.periode_tahun;
  end if;
  if new.id_profil is not null then
    select coalesce(m.id_form, new.id_indikator), coalesce(m.judul_indikator, new.judul_indikator)
      into new.id_indikator, new.judul_indikator
      from public.master_indikator m where m.id_indikator = new.id_profil;
  end if;
  new.diperbarui_pada := now();
  return new;
end $$;


--
-- Name: isi_pembaru_institusi(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_pembaru_institusi() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  new.id := 1;
  new.diperbarui_pada := now();
  new.diperbarui_oleh := coalesce((select nama_lengkap from public.profiles where id = auth.uid()), new.diperbarui_oleh);
  return new;
end $$;


--
-- Name: isi_pembuat_periode_survei(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_pembuat_periode_survei() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if tg_op = 'INSERT' then
    new.dibuat_oleh := coalesce((select nama_lengkap from public.profiles where id = auth.uid()), new.dibuat_oleh, 'sistem');
  end if;
  return new;
end $$;


--
-- Name: isi_pengubah_laporan_survei(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_pengubah_laporan_survei() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  new.diperbarui_oleh := coalesce((select nama_lengkap from public.profiles where id = auth.uid()), 'sistem');
  new.diperbarui_pada := now();
  return new;
end $$;


--
-- Name: isi_pengubah_notifikasi(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_pengubah_notifikasi() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  new.id := 1;
  new.diperbarui_pada := now();
  new.diperbarui_oleh := coalesce((select nama_lengkap from public.profiles where id = auth.uid()), new.diperbarui_oleh);
  return new;
end $$;


--
-- Name: isi_pengunci_periode(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_pengunci_periode() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  new.dikunci_oleh := auth.uid();
  new.dikunci_nama := (select nama_lengkap from public.profiles where id = auth.uid());
  new.dikunci_pada := now();
  return new;
end $$;


--
-- Name: isi_review_risiko(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_review_risiko() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare v_status text;
begin
  select status into v_status from public.data_risiko where id_risiko = new.id_risiko;
  if v_status is distinct from 'aktif' and coalesce(current_setting('mutu.lewati_audit', true), '') <> 'on' then
    raise exception 'Review hanya untuk risiko yang Aktif.';
  end if;
  new.tingkat := public.mutu_tingkat_risiko(new.dampak, new.probabilitas);
  if new.peninjau_nama is null then
    new.peninjau_nama := (select nama_lengkap from public.profiles where id = auth.uid());
  end if;
  return new;
end $$;


--
-- Name: isi_tindak_lanjut_laporan(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.isi_tindak_lanjut_laporan() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  new.diperbarui_pada := now();
  if new.status = 'selesai' and (tg_op = 'INSERT' or old.status is distinct from 'selesai') then new.selesai_pada := now(); end if;
  if new.status <> 'selesai' then new.selesai_pada := null; end if;
  return new;
end $$;


--
-- Name: jaga_alur_insiden(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_alur_insiden() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  v_nama text;
  v_hari int;
  v_terbuka int;
  v_grading text;
  v_wajib boolean;
  v_verif_ulang boolean;
begin
  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then return new; end if;

  -- Grading dari skor TERBARU (trigger jaga_grading_insiden berjalan sesudah trigger ini)
  v_grading := coalesce(public.mutu_grading_insiden(new.jenis_insiden, new.skor_dampak, new.skor_probabilitas), new.grading_risiko);

  -- Laporan baru selalu masuk sebagai "Baru" (belum diverifikasi); isian pelapor disimpan
  if tg_op = 'INSERT' then
    new.status_investigasi := 'Baru';
    new.jenis_investigasi := null; new.batas_investigasi := null;
    new.diverifikasi_oleh := null; new.diverifikasi_pada := null; new.selesai_pada := null;
    new.catatan_verifikasi := null;
    new.jenis_insiden_pelapor := new.jenis_insiden;
    new.skor_dampak_pelapor := new.skor_dampak;
    new.skor_probabilitas_pelapor := new.skor_probabilitas;
    new.grading_pelapor := v_grading;
    return new;
  end if;

  -- Isian pelapor tidak bisa diubah setelah laporan masuk
  new.jenis_insiden_pelapor := old.jenis_insiden_pelapor;
  new.skor_dampak_pelapor := old.skor_dampak_pelapor;
  new.skor_probabilitas_pelapor := old.skor_probabilitas_pelapor;
  new.grading_pelapor := old.grading_pelapor;

  select nama_lengkap into v_nama from public.profiles where id = auth.uid();
  v_wajib := public.mutu_wajib_rca(new.jenis_insiden, v_grading);

  -- Verifikasi (Baru -> Investigasi) atau verifikasi ulang sebelum hasil investigasi disimpan
  v_verif_ulang := new.status_investigasi = 'Investigasi'
                   and (old.status_investigasi is distinct from 'Investigasi'
                        or new.jenis_insiden is distinct from old.jenis_insiden
                        or new.skor_dampak is distinct from old.skor_dampak
                        or new.skor_probabilitas is distinct from old.skor_probabilitas
                        or new.catatan_verifikasi is distinct from old.catatan_verifikasi);

  if new.status_investigasi = 'Investigasi' then
    -- Jenis investigasi mengikuti jenis insiden & grading terverifikasi; Komite boleh menaikkan ke RCA.
    if v_wajib then new.jenis_investigasi := 'rca';
    elsif new.jenis_investigasi is distinct from 'rca' then new.jenis_investigasi := 'sederhana';
    end if;
  elsif new.status_investigasi = 'Tindak Lanjut' then
    if new.jenis_investigasi is null then new.jenis_investigasi := case when v_wajib then 'rca' else 'sederhana' end; end if;
  end if;

  if new.status_investigasi in ('Investigasi', 'Tindak Lanjut') then
    -- Batas waktu investigasi (dari tanggal insiden): RCA 45 hari, Hijau 14 hari, Biru 7 hari
    if new.batas_investigasi is null or new.jenis_investigasi is distinct from old.jenis_investigasi
       or v_grading is distinct from old.grading_risiko then
      v_hari := case when new.jenis_investigasi = 'rca' then 45 when v_grading = 'Hijau' then 14 else 7 end;
      new.batas_investigasi := coalesce(new.waktu_insiden::date, new.waktu_lapor::date, current_date) + v_hari;
    end if;
    if new.diverifikasi_pada is null or v_verif_ulang then
      new.diverifikasi_oleh := coalesce(v_nama, 'Komite Mutu');
      new.diverifikasi_pada := now();
    end if;
    if new.status_investigasi = 'Tindak Lanjut' and new.investigasi_komite is null then
      raise exception 'Simpan hasil investigasi terlebih dahulu.';
    end if;
    new.alasan_ditolak := null;
    new.selesai_pada := null;
  elsif new.status_investigasi = 'Ditolak' then
    if coalesce(btrim(new.alasan_ditolak), '') = '' then raise exception 'Alasan penolakan wajib diisi.'; end if;
    if old.status_investigasi is distinct from 'Ditolak' then
      new.diverifikasi_oleh := coalesce(v_nama, 'Komite Mutu');
      new.diverifikasi_pada := now();
    end if;
  elsif new.status_investigasi = 'Selesai' then
    if new.investigasi_komite is null then raise exception 'Kasus belum diinvestigasi.'; end if;
    select count(*) into v_terbuka from public.insiden_tindak_lanjut
     where id_insiden = new.id_insiden and status in ('rencana', 'berjalan');
    if v_terbuka > 0 then raise exception 'Masih ada % tindak lanjut yang belum selesai.', v_terbuka; end if;
    if old.status_investigasi is distinct from 'Selesai' then new.selesai_pada := now(); end if;
  elsif new.status_investigasi = 'Baru' then
    new.jenis_investigasi := null;
    new.batas_investigasi := null; new.diverifikasi_oleh := null; new.diverifikasi_pada := null; new.selesai_pada := null;
  end if;
  return new;
end $$;


--
-- Name: jaga_alur_risiko(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_alur_risiko() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  -- auth.uid() kosong = SQL Editor / service role (anon tidak punya akses ke tabel ini)
  v_admin boolean := auth.uid() is null or public.mutu_is_admin();
  v_bypass boolean := coalesce(current_setting('mutu.lewati_audit', true), '') = 'on'
                   or coalesce(current_setting('mutu.review_risiko', true), '') = 'on';
  v_nama text;
begin
  if tg_op = 'DELETE' then
    if not v_admin and not v_bypass and old.status not in ('draft', 'revisi') then
      raise exception 'Risiko yang sudah diajukan atau aktif tidak dapat dihapus. Minta Komite menutupnya.';
    end if;
    return old;
  end if;

  -- Skor & tingkat selalu dihitung ulang dari dampak x probabilitas
  new.skor_risiko := case when new.dampak between 1 and 5 and new.frekuensi between 1 and 5 then new.dampak * new.frekuensi end;
  new.skor_akhir := new.skor_risiko;
  new.tingkat_risiko := public.mutu_tingkat_risiko(new.dampak::int, new.frekuensi::int);
  if new.status = 'terkirim' then new.status := 'aktif'; end if;
  if new.tanggal_identifikasi is null then
    new.tanggal_identifikasi := case when tg_op = 'UPDATE' then coalesce(old.tanggal_identifikasi, current_date) else current_date end;
  end if;
  new.diperbarui_pada := now();
  if new.status = 'aktif' and new.review_berikutnya is null then
    new.review_berikutnya := (current_date + public.mutu_interval_review(new.tingkat_risiko))::date;
  end if;

  if v_bypass then return new; end if;

  if not v_admin then
    -- Staf unit: hanya boleh mengubah risiko draf/revisi; kolom Komite tidak bisa diubah
    if tg_op = 'UPDATE' then
      if old.status not in ('draft', 'revisi') then
        raise exception 'Risiko berstatus % tidak dapat diubah langsung. Gunakan review berkala.', old.status;
      end if;
      new.is_profil_rs := old.is_profil_rs;
      new.catatan_verifikasi := old.catatan_verifikasi;
      new.diverifikasi_oleh := old.diverifikasi_oleh;
      new.diverifikasi_pada := old.diverifikasi_pada;
    else
      new.is_profil_rs := false;
      new.catatan_verifikasi := null; new.diverifikasi_oleh := null; new.diverifikasi_pada := null;
    end if;
    if new.status not in ('draft', 'diajukan') then
      raise exception 'Unit hanya dapat menyimpan risiko sebagai draf atau mengajukannya.';
    end if;
  end if;

  if new.status = 'diajukan' then
    if new.tingkat_risiko is null then raise exception 'Dampak dan probabilitas wajib diisi sebelum diajukan.'; end if;
    if coalesce(btrim(new.risiko_teridentifikasi), '') = '' or coalesce(btrim(new.kategori_risiko), '') = '' then
      raise exception 'Pernyataan risiko dan kategori wajib diisi sebelum diajukan.';
    end if;
    -- Moderat ke atas: wajib punya minimal satu tindakan dengan PIC dan tenggat
    if new.tingkat_risiko <> 'Rendah' and not exists (
         select 1 from public.risiko_tindakan t
          where t.id_risiko = new.id_risiko and t.status <> 'batal'
            and coalesce(btrim(t.pic), '') <> '' and t.tenggat is not null) then
      raise exception 'Risiko % wajib memiliki minimal satu rencana tindakan dengan PIC dan tenggat sebelum diajukan.', new.tingkat_risiko;
    end if;
    new.diajukan_pada := now();
    -- Keputusan: risiko Rendah langsung Aktif tanpa verifikasi Komite
    if new.tingkat_risiko = 'Rendah' then
      new.status := 'aktif';
      new.diverifikasi_oleh := 'Otomatis (tingkat Rendah)';
      new.diverifikasi_pada := now();
    end if;
  end if;

  if v_admin and tg_op = 'UPDATE' and old.status is distinct from new.status then
    select nama_lengkap into v_nama from public.profiles where id = auth.uid();
    if new.status = 'revisi' and coalesce(btrim(new.catatan_verifikasi), '') = '' then
      raise exception 'Catatan revisi wajib diisi.';
    end if;
    if new.status in ('aktif', 'revisi') and old.status = 'diajukan' then
      new.diverifikasi_oleh := coalesce(v_nama, 'Komite Mutu');
      new.diverifikasi_pada := now();
    end if;
    if new.status = 'ditutup' then
      if coalesce(btrim(new.alasan_tutup), '') = '' then raise exception 'Alasan penutupan risiko wajib diisi.'; end if;
      new.ditutup_pada := now();
    end if;
  end if;

  if new.status = 'aktif' and (tg_op = 'INSERT' or old.status is distinct from 'aktif') and new.review_berikutnya is null then
    new.review_berikutnya := (current_date + public.mutu_interval_review(new.tingkat_risiko))::date;
  end if;
  return new;
end $$;


--
-- Name: jaga_grading_insiden(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_grading_insiden() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare v text;
begin
  v := public.mutu_grading_insiden(new.jenis_insiden, new.skor_dampak, new.skor_probabilitas);
  if v is not null then new.grading_risiko := v; end if;   -- tanpa skor (mis. KPC): biarkan
  return new;
end $$;


--
-- Name: jaga_hapus_laporan(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_hapus_laporan() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if old.status <> 'draf' and coalesce(current_setting('mutu.lewati_audit', true), '') <> 'on' then
    raise exception 'Hanya laporan berstatus draf yang dapat dihapus.';
  end if;
  return old;
end $$;


--
-- Name: jaga_kunci_periode(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_kunci_periode() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  -- Proses massal resmi (Tutup Tahun, Impor Data Lama) tidak diblokir
  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if tg_op in ('UPDATE', 'DELETE') and public.mutu_periode_terkunci(old.unit_kerja, old.tahun, old.bulan) then
    raise exception 'Data bulan %/% untuk % sudah dikunci. Minta admin membuka kunci periode terlebih dahulu.',
      old.bulan, old.tahun, old.unit_kerja using errcode = 'P0001', hint = 'KUNCI_PERIODE';
  end if;
  if tg_op in ('INSERT', 'UPDATE') and public.mutu_periode_terkunci(new.unit_kerja, new.tahun, new.bulan) then
    raise exception 'Data bulan %/% untuk % sudah dikunci. Minta admin membuka kunci periode terlebih dahulu.',
      new.bulan, new.tahun, new.unit_kerja using errcode = 'P0001', hint = 'KUNCI_PERIODE';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;


--
-- Name: jaga_laporan_periodik(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_laporan_periodik() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_nama text := (select nama_lengkap from public.profiles where id = auth.uid());
  v_ket  text;
begin
  if tg_op = 'INSERT' then
    new.status := 'draf';
    new.versi := case when new.data is null then 0 else 1 end;
    new.dibuat_oleh := coalesce(v_nama, new.dibuat_oleh, 'sistem');
    new.diperbarui_oleh := new.dibuat_oleh;
    new.diajukan_pada := null; new.disetujui_pada := null;
    if new.data is not null then new.dikompilasi_pada := now(); new.dikompilasi_oleh := new.dibuat_oleh; end if;
    return new;
  end if;

  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then return new; end if;

  if old.status = 'disetujui' then
    -- Laporan disetujui terkunci; hanya boleh dibuka kembali menjadi draf (isi tetap)
    if new.status <> 'draf' then
      if new.data is distinct from old.data or new.narasi is distinct from old.narasi
         or new.disposisi_direktur is distinct from old.disposisi_direktur
         or new.tanggapan_direktur is distinct from old.tanggapan_direktur then
        raise exception 'Laporan sudah disetujui dan terkunci. Buka kembali (menjadi draf) bila perlu revisi.';
      end if;
    else
      new.data := old.data; new.narasi := old.narasi; new.tanggapan_direktur := old.tanggapan_direktur;
      v_ket := 'Dibuka kembali untuk revisi';
    end if;
  elsif old.status = 'diajukan' and new.status = 'diajukan'
        and (new.data is distinct from old.data or new.narasi is distinct from old.narasi) then
    raise exception 'Laporan sedang diajukan ke Direktur. Kembalikan ke draf untuk mengubah isi.';
  end if;

  -- Kompilasi ulang = versi baru
  if new.data is distinct from old.data then
    new.versi := old.versi + 1;
    new.dikompilasi_pada := now();
    new.dikompilasi_oleh := coalesce(v_nama, 'sistem');
  end if;

  if new.status is distinct from old.status then
    if new.status = 'diajukan' then
      if new.data is null then raise exception 'Kompilasi data terlebih dahulu sebelum laporan diajukan.'; end if;
      new.diajukan_oleh := coalesce(v_nama, 'Komite Mutu');
      new.diajukan_pada := now();
      v_ket := 'Diajukan ke Direktur';
    elsif new.status = 'disetujui' then
      if old.status <> 'diajukan' then raise exception 'Laporan harus diajukan ke Direktur terlebih dahulu.'; end if;
      if coalesce(btrim(new.disposisi_direktur), '') = '' then
        raise exception 'Isi disposisi / arahan Direktur sebelum menandai laporan disetujui.';
      end if;
      new.disetujui_oleh := coalesce(nullif(btrim(new.disetujui_oleh), ''), (select direktur_nama from public.pengaturan_institusi where id = 1), 'Direktur');
      new.disetujui_pada := now();
      new.tanggal_disposisi := coalesce(new.tanggal_disposisi, current_date);
      v_ket := 'Disetujui Direktur';
    elsif new.status = 'draf' then
      v_ket := coalesce(v_ket, 'Dikembalikan ke draf');
      new.disetujui_pada := null;
    end if;
  end if;

  if v_ket is not null then
    insert into public.laporan_periodik_riwayat (id_laporan, versi, status, keterangan, data, narasi, disposisi_direktur, tanggapan_direktur, dicatat_oleh)
    values (new.id, new.versi, new.status, v_ket, new.data, new.narasi, new.disposisi_direktur, new.tanggapan_direktur, coalesce(v_nama, 'sistem'));
  end if;
  new.diperbarui_oleh := coalesce(v_nama, 'sistem');
  new.diperbarui_pada := now();
  return new;
end $$;


--
-- Name: jaga_minimal_satu_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_minimal_satu_admin() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if not exists (
    select 1
      from public.role_permissions rp
      join public.profiles p on p.role = rp.role
     where rp.is_admin and p.status = 'Aktif'
  ) then
    raise exception 'Ditolak: minimal harus ada satu role administrator yang memiliki akun aktif.'
      using errcode = 'P0001';
  end if;
  return null;
end $$;


--
-- Name: jaga_profil_risiko(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_profil_risiko() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if tg_op = 'INSERT' and coalesce(current_setting('mutu.lewati_audit', true), '') <> 'on'
     and (select count(*) from public.profil_risiko_item where tahun = new.tahun) >= 20 then
    raise exception 'Profil risiko RS tahun % sudah berisi 20 risiko (batas maksimal).', new.tahun;
  end if;
  -- Hanya risiko Tinggi / Ekstrem yang masih berjalan yang boleh masuk profil RS
  if tg_op = 'INSERT' and coalesce(current_setting('mutu.lewati_audit', true), '') <> 'on'
     and not exists (select 1 from public.data_risiko r where r.id_risiko = new.id_risiko
                      and r.tingkat_risiko in ('Tinggi', 'Ekstrem') and r.status in ('aktif', 'terkirim')) then
    raise exception 'Profil risiko RS hanya untuk risiko Tinggi atau Ekstrem yang berstatus Aktif.';
  end if;
  if tg_op = 'INSERT' and new.kategori is null then
    new.kategori := (select kategori_risiko from public.data_risiko where id_risiko = new.id_risiko);
  end if;
  if tg_op = 'INSERT' and exists (select 1 from public.profil_risiko_sk where tahun = new.tahun) then
    new.status := 'ditetapkan';
  end if;
  return new;
end $$;


--
-- Name: jaga_supervisi_hasil(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_supervisi_hasil() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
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


--
-- Name: jaga_supervisi_pmkp_butir(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_supervisi_pmkp_butir() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  new.unsur := btrim(new.unsur);
  new.nomor := nullif(btrim(new.nomor), '');
  new.label_keterangan := nullif(btrim(new.label_keterangan), '');
  new.diperbarui_pada := now();
  return new;
end $$;


--
-- Name: jaga_supervisi_pmkp_hasil(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_supervisi_pmkp_hasil() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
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


--
-- Name: jaga_supervisi_pmkp_sesi(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_supervisi_pmkp_sesi() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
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


--
-- Name: jaga_supervisi_sesi(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_supervisi_sesi() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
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


--
-- Name: jaga_tindak_lanjut_insiden(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_tindak_lanjut_insiden() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if new.status = 'selesai' and (tg_op = 'INSERT' or old.status is distinct from 'selesai') then new.selesai_pada := now(); end if;
  if new.status <> 'selesai' then new.selesai_pada := null; end if;
  return new;
end $$;


--
-- Name: jaga_tindakan_risiko(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_tindakan_risiko() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if new.status = 'selesai' and (tg_op = 'INSERT' or old.status is distinct from 'selesai') then new.selesai_pada := now(); end if;
  if new.status <> 'selesai' then new.selesai_pada := null; end if;
  return new;
end $$;


--
-- Name: jaga_umpan_balik_unit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_umpan_balik_unit() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare v_status text;
begin
  if coalesce(current_setting('mutu.lewati_audit', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  select status into v_status from public.laporan_periodik
   where id = case when tg_op = 'DELETE' then old.id_laporan else new.id_laporan end;
  if v_status in ('diajukan', 'disetujui') then
    raise exception 'Umpan balik unit tidak dapat diubah karena laporan sudah %.', v_status;
  end if;
  if tg_op <> 'DELETE' then
    new.diperbarui_pada := now();
    new.diperbarui_oleh := coalesce((select nama_lengkap from public.profiles where id = auth.uid()), 'sistem');
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;


--
-- Name: jaga_validasi_selesai(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.jaga_validasi_selesai() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare v_status text;
begin
  if tg_table_name = 'validasi_sesi' then
    if old.status = 'selesai' then
      raise exception 'Sesi validasi yang sudah selesai tidak dapat diubah atau dihapus.';
    end if;
  else
    select status into v_status from public.validasi_sesi
     where id = case when tg_op = 'DELETE' then old.sesi_id else new.sesi_id end;
    if v_status = 'selesai' then
      raise exception 'Sampel dari sesi validasi yang sudah selesai tidak dapat diubah.';
    end if;
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;


--
-- Name: kepatuhan_pelaporan_mutu(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kepatuhan_pelaporan_mutu(p_tahun integer) RETURNS TABLE(unit_kerja text, id_form text, bulan integer, jumlah bigint)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select d.unit_kerja, d.id_indikator, d.bulan, count(*)
    from public.data_mutu_harian d
   where d.tahun = p_tahun
   group by d.unit_kerja, d.id_indikator, d.bulan
$$;


--
-- Name: kirim_survei_budaya(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kirim_survei_budaya(p jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_periode uuid;
begin
  -- Anti-spam: maks. 300 / 60 menit per IP (survei massal dari jaringan RS).
  perform public._cek_batas_kiriman('survei', 300, 60);

  select id into v_periode from public.survei_budaya_periode_publik();
  if v_periode is null then
    raise exception 'Survei budaya keselamatan sedang tidak dibuka.';
  end if;
  if not exists (select 1 from public.master_unit where nama_unit = trim(coalesce(p ->> 'unit_kerja', ''))) then
    raise exception 'Unit kerja wajib dipilih dari daftar.';
  end if;
  if length(coalesce(p ->> 'profesi', '')) = 0 or length(p ->> 'profesi') > 100 then
    raise exception 'Profesi wajib diisi.';
  end if;
  if jsonb_typeof(p -> 'jawaban_survey') <> 'object' or length((p -> 'jawaban_survey')::text) > 30000 then
    raise exception 'Format jawaban survei tidak valid.';
  end if;

  insert into public.data_survey_budaya (unit_kerja, profesi, jawaban_survey, id_periode)
  values (trim(p ->> 'unit_kerja'), trim(p ->> 'profesi'), p -> 'jawaban_survey', v_periode);
end $$;


--
-- Name: kolom_rumus_indikator(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kolom_rumus_indikator(p_id_indikator uuid) RETURNS integer[]
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  with ind as (
    select m.id_form, public.mutu_template(m.template_numerator) as tn,
           public.mutu_template(m.template_denominator) as td
      from public.master_indikator m where m.id_indikator = p_id_indikator
  ),
  rumus as (   -- rumus yang membaca formulir indikator itu sendiri
    select b.rumus as r
      from ind i
      cross join lateral (values (i.tn), (i.td)) s(t)
      cross join lateral public.mutu_bagian(s.t) b
     where s.t is not null and coalesce(b.id_form, i.id_form) = i.id_form
  ),
  idx as (
    select public.mutu_indeks(r ->> 'target_kolom') as k from rumus
    union select public.mutu_indeks(r ->> 'syarat_kolom') from rumus
    union select public.mutu_indeks(s ->> 'kolom')
            from rumus cross join lateral jsonb_array_elements(
                   case when jsonb_typeof(r -> 'syarat') = 'array' then r -> 'syarat' else '[]'::jsonb end) s
  )
  select coalesce(array_agg(k order by k), '{}') from idx where k is not null
$$;


--
-- Name: lapor_insiden(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.lapor_insiden(p jsonb) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_uid     uuid := auth.uid();
  v_p_nama  text;   -- nama & unit dari profil (hanya jika login)
  v_p_unit  text;
  v_anonim  boolean := coalesce((p ->> 'anonim')::boolean, false);
  v_unit    text;
  v_nama    text;
  v_waktu   timestamp;
  v_detail  jsonb := coalesce(p -> 'detail_spesifik', '{}'::jsonb);
  v_id      uuid;
  v_jenis   text := trim(coalesce(p ->> 'jenis_insiden', ''));
  v_grading text := trim(coalesce(p ->> 'grading_risiko', ''));
begin
  -- Anti-spam: maks. 30 laporan / 60 menit per IP.
  -- (Longgar karena seluruh jaringan RS biasanya keluar lewat 1 IP publik.)
  perform public._cek_batas_kiriman('insiden', 30, 60);

  if v_jenis not in ('KNC', 'KTC', 'KTD', 'Sentinel', 'KPC') then
    raise exception 'Jenis insiden tidak valid.';
  end if;
  if v_grading not in ('Biru', 'Hijau', 'Kuning', 'Merah') then
    raise exception 'Grading risiko tidak valid.';
  end if;
  if length(coalesce(p ->> 'kronologi', '')) < 10 then
    raise exception 'Kronologi wajib diisi (minimal 10 karakter).';
  end if;
  if length(coalesce(p ->> 'kronologi', '')) > 10000
     or length(coalesce(p ->> 'tindakan_segera', '')) > 5000
     or length(coalesce(p ->> 'nama_pasien', '')) > 200
     or length(coalesce(p ->> 'no_rm', '')) > 50
     or length(coalesce(p ->> 'nama_pelapor', '')) > 150
     or length(coalesce(p ->> 'pelaksana_tindakan', '')) > 300
     or length(coalesce(p ->> 'lokasi_kejadian', '')) > 200
     or jsonb_typeof(v_detail) <> 'object'
     or length(v_detail::text) > 20000 then
    raise exception 'Isian terlalu panjang atau format tidak valid.';
  end if;

  begin
    v_waktu := (p ->> 'waktu_insiden')::timestamp;
  exception when others then
    raise exception 'Waktu insiden tidak valid.';
  end;
  if v_waktu is null or v_waktu > (now() at time zone 'Asia/Jakarta') + interval '1 hour' then
    raise exception 'Waktu insiden tidak boleh di masa depan.';
  end if;

  -- Unit & nama pelapor
  if v_uid is not null then
    select nama_lengkap, unit_kerja into v_p_nama, v_p_unit
      from public.profiles where id = v_uid and status = 'Aktif';
  end if;

  if v_p_unit is not null and v_p_unit <> 'Non-Unit' then
    v_unit := v_p_unit;                         -- login: pakai unit dari profil
  else
    v_unit := trim(coalesce(p ->> 'unit_pelapor', ''));    -- tanpa login / Non-Unit: dari formulir
    if not exists (select 1 from public.master_unit where nama_unit = v_unit) then
      raise exception 'Unit pelapor wajib dipilih dari daftar.';
    end if;
  end if;

  if v_anonim then
    v_nama := 'Anonim';
  elsif v_p_nama is not null then
    v_nama := v_p_nama;
  else
    v_nama := coalesce(nullif(trim(p ->> 'nama_pelapor'), ''), 'Anonim');
  end if;

  -- Tandai laporan yang dikirim tanpa login (untuk verifikasi Komite)
  v_detail := v_detail || jsonb_build_object('dilaporkan_tanpa_login', v_uid is null);

  insert into public.data_insiden
    (jenis_insiden, waktu_insiden, unit_pelapor, lokasi_kejadian, nama_pasien, no_rm,
     kronologi, tindakan_segera, pelaksana_tindakan, skor_dampak, skor_probabilitas,
     grading_risiko, nama_pelapor, detail_spesifik)
  values
    (v_jenis, v_waktu, v_unit, nullif(trim(p ->> 'lokasi_kejadian'), ''),
     coalesce(nullif(trim(p ->> 'nama_pasien'), ''), '-'),
     coalesce(nullif(trim(p ->> 'no_rm'), ''), '-'),
     trim(p ->> 'kronologi'), trim(coalesce(p ->> 'tindakan_segera', '')),
     trim(coalesce(p ->> 'pelaksana_tindakan', '')),
     least(greatest(coalesce((p ->> 'skor_dampak')::int, 0), 0), 5),
     least(greatest(coalesce((p ->> 'skor_probabilitas')::int, 0), 0), 5),
     v_grading, v_nama, v_detail)
  returning id_insiden into v_id;

  return v_id;
end $$;


--
-- Name: laporan_sudah_disetujui(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.laporan_sudah_disetujui(p_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select exists (select 1 from public.laporan_periodik where id = p_id and status = 'disetujui')
$$;


--
-- Name: laporan_umpan_balik_saya(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.laporan_umpan_balik_saya() RETURNS TABLE(id_laporan uuid, judul text, jenis text, tahun integer, nomor integer, disetujui_pada timestamp with time zone, unit_kerja text, ringkasan text, apresiasi jsonb, perhatian jsonb, saran jsonb)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select l.id, l.judul, l.jenis, l.tahun, l.nomor, l.disetujui_pada, u.unit_kerja, u.ringkasan, u.apresiasi, u.perhatian, u.saran
    from public.laporan_umpan_balik_unit u
    join public.laporan_periodik l on l.id = u.id_laporan
   where l.status = 'disetujui' and u.unit_kerja = public.mutu_unit()
   order by l.tahun desc, l.disetujui_pada desc
$$;


--
-- Name: mutu_aktif(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_aktif() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select exists (
    select 1 from public.profiles
     where id = auth.uid() and status = 'Aktif' and not wajib_ganti_password
  )
$$;


--
-- Name: mutu_angka(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_angka(v text) RETURNS numeric
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select nullif(substring(btrim(coalesce(v, '')) from '^[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?'), '')::numeric
$$;


--
-- Name: mutu_baca_periode(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_baca_periode(p text, OUT tahun integer, OUT bulan integer) RETURNS record
    LANGUAGE plpgsql IMMUTABLE
    AS $_$
declare
  t text := lower(btrim(coalesce(p, '')));
  nama text[] := array['jan','feb','mar','apr','mei','jun','jul','agu','sep','okt','nov','des'];
  nama_en text[] := array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'];
  m text[];
  i int;
begin
  m := regexp_match(t, '(\d{4})\D+(\d{1,2})(\D|$)');
  if m is not null and m[2]::int between 1 and 12 then tahun := m[1]::int; bulan := m[2]::int; return; end if;
  m := regexp_match(t, '(^|\D)(\d{1,2})\D+(\d{4})');
  if m is not null and m[2]::int between 1 and 12 then tahun := m[3]::int; bulan := m[2]::int; return; end if;
  m := regexp_match(t, '(\d{4})');
  if m is not null then tahun := m[1]::int; end if;
  for i in 1..12 loop
    if t ~ ('(^|[^a-z])(' || nama[i] || '|' || nama_en[i] || ')') then bulan := i; exit; end if;
  end loop;
end $_$;


--
-- Name: mutu_bagian(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_bagian(t jsonb) RETURNS TABLE(id_form text, tanda numeric, rumus jsonb)
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select nullif(btrim(b ->> 'id_form'), ''),
         case when b ->> 'tanda' = '-' then -1 else 1 end::numeric,
         b -> 'rumus'
    from jsonb_array_elements(case when t ->> 'tipe' = 'GABUNGAN' and jsonb_typeof(t -> 'bagian') = 'array'
                                   then t -> 'bagian' else '[]'::jsonb end) b
   where jsonb_typeof(b -> 'rumus') = 'object'
  union all
  select null, 1, t where t is not null and t ->> 'tipe' is distinct from 'GABUNGAN'
$$;


--
-- Name: mutu_boleh_unit(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_boleh_unit(unit text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select public.mutu_is_admin()
      or (public.mutu_aktif() and unit is not null and unit = public.mutu_unit())
$$;


--
-- Name: mutu_capaian(numeric, numeric, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_capaian(n numeric, d numeric, p_satuan text) RETURNS numeric
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select case when coalesce(d, 0) > 0 then round(n / d * public.mutu_pengali(p_satuan), 2) end
$$;


--
-- Name: mutu_cocok(text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_cocok(p_nilai text, p_operator text, p_kriteria text) RETURNS boolean
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select case coalesce(p_operator, '==')
    when '=='           then lower(btrim(coalesce(p_nilai, ''))) =  lower(btrim(coalesce(p_kriteria, '')))
    when '!='           then lower(btrim(coalesce(p_nilai, ''))) <> lower(btrim(coalesce(p_kriteria, '')))
    when 'includes'     then strpos(lower(btrim(coalesce(p_nilai, ''))), lower(btrim(coalesce(p_kriteria, '')))) > 0
    when 'excludes'     then strpos(lower(btrim(coalesce(p_nilai, ''))), lower(btrim(coalesce(p_kriteria, '')))) = 0
    when 'kosong'       then btrim(coalesce(p_nilai, '')) = ''
    when 'tidak_kosong' then btrim(coalesce(p_nilai, '')) <> ''
    when '>'  then coalesce(public.mutu_angka(p_nilai) >  public.mutu_angka(p_kriteria), false)
    when '>=' then coalesce(public.mutu_angka(p_nilai) >= public.mutu_angka(p_kriteria), false)
    when '<'  then coalesce(public.mutu_angka(p_nilai) <  public.mutu_angka(p_kriteria), false)
    when '<=' then coalesce(public.mutu_angka(p_nilai) <= public.mutu_angka(p_kriteria), false)
    else false end
$$;


--
-- Name: mutu_grading_insiden(text, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_grading_insiden(p_jenis text, p_dampak integer, p_prob integer) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
  select case
    when p_jenis = 'Sentinel' then 'Merah'
    when p_dampak not between 1 and 5 or p_prob not between 1 and 5 then null
    else (array[
      -- prob:  1        2        3        4        5
      array['Biru',  'Biru',  'Biru',   'Hijau',  'Hijau'],    -- dampak 1
      array['Biru',  'Biru',  'Hijau',  'Hijau',  'Hijau'],    -- dampak 2
      array['Hijau', 'Hijau', 'Kuning', 'Kuning', 'Kuning'],   -- dampak 3
      array['Kuning','Kuning','Merah',  'Merah',  'Merah'],    -- dampak 4
      array['Merah', 'Merah', 'Merah',  'Merah',  'Merah']     -- dampak 5
    ])[p_dampak][p_prob]
  end
$$;


--
-- Name: mutu_indeks(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_indeks(v text) RETURNS integer
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select nullif(substring(btrim(coalesce(v, '')) from '^\d+'), '')::int
$$;


--
-- Name: mutu_interval_review(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_interval_review(p_tingkat text) RETURNS interval
    LANGUAGE sql IMMUTABLE
    AS $$
  select case p_tingkat when 'Ekstrem' then interval '1 month' when 'Tinggi' then interval '3 months'
                        when 'Moderat' then interval '6 months' else interval '12 months' end
$$;


--
-- Name: mutu_is_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_is_admin() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce((
    select rp.is_admin
      from public.profiles p
      join public.role_permissions rp on rp.role = p.role
     where p.id = auth.uid() and p.status = 'Aktif' and not p.wajib_ganti_password
     limit 1
  ), false)
$$;


--
-- Name: mutu_isi_normal(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_isi_normal(d jsonb) RETURNS text
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select coalesce(string_agg(lower(btrim(coalesce(e #>> '{}', ''))), chr(31) order by n), '')
    from jsonb_array_elements(case when jsonb_typeof(d) = 'array' then d else '[]'::jsonb end) with ordinality x(e, n)
$$;


--
-- Name: mutu_nilai_rumus(jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_nilai_rumus(t jsonb, d jsonb) RETURNS numeric
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select case
    when t is null then 0
    -- daftar syarat tambahan (AND); hanya diperiksa bila ada
    when (case when t ? 'syarat' then not public.mutu_syarat_ok(d, t -> 'syarat') else false end) then 0
    when t ->> 'tipe' = 'COUNTALL' then 1
    when t ->> 'tipe' = 'COUNTIF' then
      case when public.mutu_indeks(t ->> 'target_kolom') is null then
             (case when t ? 'syarat' then 1 else 0 end)
           when public.mutu_cocok(d ->> public.mutu_indeks(t ->> 'target_kolom'), t ->> 'operator', t ->> 'nilai_kriteria')
           then 1 else 0 end
    when t ->> 'tipe' = 'SUM' then
      case when public.mutu_indeks(t ->> 'target_kolom') is null then 0
           when nullif(t ->> 'syarat_kolom', '') is not null
                and not coalesce(public.mutu_cocok(d ->> public.mutu_indeks(t ->> 'syarat_kolom'),
                                                   t ->> 'syarat_operator', t ->> 'syarat_nilai')
                                 and public.mutu_indeks(t ->> 'syarat_kolom') is not null, false)
           then 0
           else coalesce(public.mutu_angka(d ->> public.mutu_indeks(t ->> 'target_kolom')), 0) end
    else 0 end
$$;


--
-- Name: mutu_pengali(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_pengali(p_satuan text) RETURNS numeric
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$
  select case
    when lower(coalesce(p_satuan, '')) like '%permil%' or coalesce(p_satuan, '') like '%‰%' then 1000
    when coalesce(p_satuan, '') like '%\%%' or lower(coalesce(p_satuan, '')) like '%persen%' then 100
    else 1 end
$$;


--
-- Name: mutu_periode_terkunci(text, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_periode_terkunci(p_unit text, p_tahun integer, p_bulan integer) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select exists (select 1 from public.kunci_periode_mutu k
                  where k.tahun = p_tahun and k.bulan = p_bulan
                    and (k.unit_kerja is null or k.unit_kerja = p_unit))
$$;


--
-- Name: mutu_role(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_role() RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select role from public.profiles
   where id = auth.uid() and status = 'Aktif' and not wajib_ganti_password
$$;


--
-- Name: mutu_syarat_ok(jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_syarat_ok(d jsonb, s jsonb) RETURNS boolean
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $_$
  select case
    when jsonb_typeof(s) is distinct from 'array' then true
    -- Hanya DAN (semua rumus lama): satu kelompok
    when not (s @? '$[1 to last] ? (@.hubung == "atau")') then
      coalesce((select bool_and(public.mutu_indeks(x ->> 'kolom') is not null
                                and public.mutu_cocok(d ->> public.mutu_indeks(x ->> 'kolom'), x ->> 'operator', x ->> 'nilai'))
                  from jsonb_array_elements(s) x), true)
    -- Ada ATAU: pecah menjadi kelompok DAN; cukup satu kelompok yang terpenuhi
    else
      coalesce((select bool_or(ok) from (
                  select bool_and(public.mutu_indeks(x ->> 'kolom') is not null
                                  and public.mutu_cocok(d ->> public.mutu_indeks(x ->> 'kolom'), x ->> 'operator', x ->> 'nilai')) as ok
                    from (select x, sum(case when n > 1 and x ->> 'hubung' = 'atau' then 1 else 0 end) over (order by n) as kelompok
                            from jsonb_array_elements(s) with ordinality e(x, n)) t
                   group by kelompok) k), true)
  end
$_$;


--
-- Name: mutu_template(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_template(p text) RETURNS jsonb
    LANGUAGE plpgsql IMMUTABLE
    AS $$
declare t text := btrim(coalesce(p, ''));
begin
  if left(t, 1) <> '{' or right(t, 1) <> '}' then return null; end if;
  if jsonb_typeof(t::jsonb) <> 'object' then return null; end if;
  return t::jsonb;
exception when others then return null;
end $$;


--
-- Name: mutu_tingkat_risiko(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_tingkat_risiko(p_dampak integer, p_prob integer) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
  select case public.mutu_grading_insiden('KTD', p_dampak, p_prob)
           when 'Biru' then 'Rendah' when 'Hijau' then 'Moderat'
           when 'Kuning' then 'Tinggi' when 'Merah' then 'Ekstrem' end
$$;


--
-- Name: mutu_unit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_unit() RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select unit_kerja from public.profiles
   where id = auth.uid() and status = 'Aktif' and not wajib_ganti_password
$$;


--
-- Name: mutu_wajib_rca(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mutu_wajib_rca(p_jenis text, p_grading text) RETURNS boolean
    LANGUAGE sql IMMUTABLE
    AS $$
  select coalesce(p_jenis, '') = 'Sentinel' or (coalesce(p_jenis, '') <> 'KPC' and p_grading in ('Kuning', 'Merah'))
$$;


--
-- Name: nilai_kolom_mutu(text, integer, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.nilai_kolom_mutu(p_id_form text, p_kolom integer, p_tahun integer DEFAULT NULL::integer, p_batas integer DEFAULT 20) RETURNS TABLE(nilai text, jumlah bigint)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select coalesce(d.data_input ->> p_kolom, '') as nilai, count(*)
    from public.data_mutu_harian d
   where d.id_indikator = p_id_form
     and (p_tahun is null or d.tahun = p_tahun)
   group by 1
   order by 2 desc, 1
   limit least(greatest(coalesce(p_batas, 20), 1), 50)
$$;


--
-- Name: notif_insiden_baru(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notif_insiden_baru() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform public._notifikasi_panggil(jsonb_build_object('kejadian', 'insiden_baru', 'id', new.id_insiden));
  return null;
end $$;


--
-- Name: notif_risiko_diajukan(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notif_risiko_diajukan() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if new.status = 'diajukan' and (tg_op = 'INSERT' or old.status is distinct from 'diajukan') then
    perform public._notifikasi_panggil(jsonb_build_object('kejadian', 'risiko_diajukan', 'id', new.id_risiko));
  end if;
  return null;
end $$;


--
-- Name: pemakaian_unit(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pemakaian_unit(p_nama text) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  r record;
  v_n bigint;
  v_jumlah jsonb := '{}'::jsonb;
  v_total bigint := 0;
begin
  if not public.mutu_is_admin() then
    raise exception 'Hanya administrator yang boleh melihat pemakaian unit.';
  end if;
  for r in select * from public._mutu_kolom_unit() loop
    execute format('select count(*) from public.%I where %I = $1', r.tabel, r.kolom) into v_n using p_nama;
    if v_n > 0 then
      v_jumlah := v_jumlah || jsonb_build_object(r.tabel || '.' || r.kolom, v_n);
      v_total := v_total + v_n;
    end if;
  end loop;
  if exists (select 1 from pg_attribute
              where attrelid = to_regclass('public.data_insiden') and attname = 'detail_spesifik'
                and atttypid = 'jsonb'::regtype and not attisdropped) then
    execute $q$select count(*) from public.data_insiden where detail_spesifik ->> 'unit_penyebab' = $1$q$ into v_n using p_nama;
    if v_n > 0 then
      v_jumlah := v_jumlah || jsonb_build_object('data_insiden.detail_spesifik.unit_penyebab', v_n);
      v_total := v_total + v_n;
    end if;
  end if;
  return jsonb_build_object('jumlah', v_jumlah, 'total', v_total);
end $_$;


--
-- Name: ringkasan_formulir_mutu(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ringkasan_formulir_mutu(p_tahun integer) RETURNS TABLE(id_form text, jumlah_baris bigint, bulan integer[], jumlah_unit bigint)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select d.id_indikator, count(*), array_agg(distinct d.bulan order by d.bulan), count(distinct d.unit_kerja)
    from public.data_mutu_harian d
   where d.tahun = p_tahun
   group by d.id_indikator
$$;


--
-- Name: rls_auto_enable(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rls_auto_enable() RETURNS event_trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


--
-- Name: selesaikan_sesi_validasi(uuid, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.selesaikan_sesi_validasi(p_sesi uuid, p_analisis text DEFAULT NULL::text, p_rencana text DEFAULT NULL::text) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  v       record;
  v_total int;
  v_sesuai int;
  v_belum int;
  v_akurasi numeric;
  v_status text;
  v_cp numeric;
  v_cv numeric;
  v_id_val uuid;
  v_bulan text[] := array['Januari','Februari','Maret','April','Mei','Juni','Juli','Agustus','September','Oktober','November','Desember'];
begin
  if not public.mutu_is_admin() then raise exception 'Validasi hanya dapat dilakukan oleh Komite Mutu (administrator).'; end if;
  select * into v from public.validasi_sesi where id = p_sesi for update;
  if v.id is null then raise exception 'Sesi validasi tidak ditemukan.'; end if;
  if v.status <> 'draft' then raise exception 'Sesi validasi sudah selesai.'; end if;

  select count(*), count(*) filter (where hasil = 'sesuai'), count(*) filter (where hasil is null)
    into v_total, v_sesuai, v_belum
    from public.validasi_sampel where sesi_id = p_sesi;
  if v_total = 0 then raise exception 'Sesi tidak memiliki sampel.'; end if;
  if v_belum > 0 then raise exception 'Masih ada % sampel yang belum diperiksa.', v_belum; end if;
  if exists (select 1 from public.validasi_sampel where sesi_id = p_sesi and hasil = 'tidak_sesuai' and coalesce(penyebab, '') = '') then
    raise exception 'Setiap sampel yang tidak sesuai wajib diberi penyebab.';
  end if;

  v_akurasi := round(v_sesuai::numeric / v_total * 100, 2);
  v_status := case when v_akurasi >= 90 then 'VALID' else 'TIDAK VALID' end;
  if v_status = 'TIDAK VALID' and (coalesce(btrim(p_analisis), '') = '' or coalesce(btrim(p_rencana), '') = '') then
    raise exception 'Hasil TIDAK VALID: analisis penyebab dan rencana perbaikan wajib diisi.';
  end if;

  v_cp := public.validasi_capaian_sampel(p_sesi, 'petugas');
  v_cv := public.validasi_capaian_sampel(p_sesi, 'validator');

  -- Ringkasan untuk riwayat & Kepatuhan Pelaporan
  insert into public.data_validasi (unit_kerja, id_indikator, judul_indikator, bulan, tahun, tanggal_validasi,
                                    populasi_n_besar, sampel_n_kecil, capaian_a, capaian_b, akurasi,
                                    status_validasi, nama_validator, id_sesi)
  values (v.unit_kerja, v.id_form, v.judul_indikator, v_bulan[v.bulan], v.tahun, now(),
          v.populasi, v_total, v.capaian_populasi, v_cv, v_akurasi,
          v_status, coalesce(v.validator_nama, 'Komite Mutu'), v.id)
  returning id_validasi into v_id_val;

  update public.validasi_sesi
     set status = 'selesai', selesai_pada = now(), jumlah_sesuai = v_sesuai, akurasi = v_akurasi,
         status_validasi = v_status, capaian_sampel_petugas = v_cp, capaian_sampel_validator = v_cv,
         analisis_penyebab = nullif(btrim(p_analisis), ''), rencana_perbaikan = nullif(btrim(p_rencana), ''),
         id_validasi = v_id_val
   where id = p_sesi;

  return jsonb_build_object('akurasi', v_akurasi, 'status_validasi', v_status, 'jumlah_sampel', v_total,
                            'jumlah_sesuai', v_sesuai, 'capaian_sampel_petugas', v_cp, 'capaian_sampel_validator', v_cv);
end $$;


--
-- Name: simpan_data_mutu(jsonb, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.simpan_data_mutu(p_rows jsonb, p_kunci uuid, p_mode text DEFAULT 'tanya'::text) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  v_nama text;
  v_komb record;
  v_dup_db int[];
  v_dup_batch int[];
  v_masuk int := 0;
  v_sudah int := 0;
begin
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'Tidak ada data untuk disimpan.';
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    raise exception 'Satu kali simpan maksimal 2.000 baris.';
  end if;
  if p_kunci is null then raise exception 'Kunci kiriman wajib diisi.'; end if;
  if coalesce(p_mode, '') not in ('tanya', 'lewati', 'semua') then raise exception 'Mode tidak dikenal.'; end if;

  select nama_lengkap into v_nama from public.profiles where id = auth.uid();

  drop table if exists _kirim;
  create temp table _kirim on commit drop as
  select (x.n - 1)::int as urutan, x.r ->> 'unit_kerja' as unit_kerja, x.r ->> 'id_indikator' as id_indikator,
         (x.r ->> 'bulan')::int as bulan, (x.r ->> 'tahun')::int as tahun, x.r -> 'data_input' as data_input,
         public.mutu_isi_normal(x.r -> 'data_input') as isi
    from jsonb_array_elements(p_rows) with ordinality x(r, n);

  if exists (select 1 from _kirim where unit_kerja is null or id_indikator is null or bulan not between 1 and 12
                                     or tahun not between 2000 and 2100 or jsonb_typeof(data_input) is distinct from 'array') then
    raise exception 'Format data tidak valid (unit, formulir, bulan, tahun, atau isi).';
  end if;

  -- Kiriman ulang dengan kunci yang sama (klik ganda / koneksi terputus): sudah tersimpan
  select count(*) into v_sudah from public.data_mutu_harian where kunci_kirim = p_kunci;
  if v_sudah > 0 then
    return jsonb_build_object('status', 'ok', 'dimasukkan', 0, 'sudah_tersimpan', v_sudah, 'dilewati', 0);
  end if;

  -- Cegah dua penyimpanan bersamaan untuk unit + formulir + bulan yang sama
  for v_komb in select distinct unit_kerja, id_indikator, tahun, bulan from _kirim order by 1, 2, 3, 4 loop
    perform pg_advisory_xact_lock(hashtextextended(concat_ws('|', 'mutu', v_komb.unit_kerja, v_komb.id_indikator, v_komb.tahun, v_komb.bulan), 0));
  end loop;

  -- Sama dengan data yang sudah tersimpan
  select coalesce(array_agg(k.urutan order by k.urutan), '{}') into v_dup_db
    from _kirim k
   where exists (select 1 from public.data_mutu_harian d
                  where d.unit_kerja = k.unit_kerja and d.id_indikator = k.id_indikator
                    and d.tahun = k.tahun and d.bulan = k.bulan
                    and public.mutu_isi_normal(d.data_input) = k.isi);

  -- Sama dengan baris sebelumnya dalam kiriman ini
  select coalesce(array_agg(k.urutan order by k.urutan), '{}') into v_dup_batch
    from _kirim k
   where not (k.urutan = any (v_dup_db))
     and exists (select 1 from _kirim k2
                  where k2.urutan < k.urutan and k2.unit_kerja = k.unit_kerja and k2.id_indikator = k.id_indikator
                    and k2.tahun = k.tahun and k2.bulan = k.bulan and k2.isi = k.isi);

  if p_mode = 'tanya' and (cardinality(v_dup_db) > 0 or cardinality(v_dup_batch) > 0) then
    return jsonb_build_object('status', 'konfirmasi', 'total', jsonb_array_length(p_rows),
                              'sama_dengan_tersimpan', to_jsonb(v_dup_db),
                              'sama_dalam_kiriman', to_jsonb(v_dup_batch));
  end if;

  insert into public.data_mutu_harian (unit_kerja, id_indikator, bulan, tahun, petugas_input, data_input, kunci_kirim, urutan_kirim)
  select k.unit_kerja, k.id_indikator, k.bulan, k.tahun, coalesce(v_nama, 'Petugas'), k.data_input, p_kunci, k.urutan
    from _kirim k
   where p_mode = 'semua' or not (k.urutan = any (v_dup_db || v_dup_batch))
  on conflict (kunci_kirim, urutan_kirim) where kunci_kirim is not null do nothing;
  get diagnostics v_masuk = row_count;

  return jsonb_build_object('status', 'ok', 'dimasukkan', v_masuk, 'sudah_tersimpan', 0,
                            'dilewati', jsonb_array_length(p_rows) - v_masuk);
end $$;


--
-- Name: simpan_sampel_validasi(uuid, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.simpan_sampel_validasi(p_sesi uuid, p_rows jsonb) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare v_n int;
begin
  if not public.mutu_is_admin() then raise exception 'Validasi hanya dapat dilakukan oleh Komite Mutu (administrator).'; end if;
  if not exists (select 1 from public.validasi_sesi where id = p_sesi and status = 'draft') then
    raise exception 'Sesi validasi sudah selesai atau tidak ditemukan.';
  end if;
  update public.validasi_sampel s
     set hasil = nullif(r.hasil, ''),
         nilai_validator = case when r.hasil = 'tidak_sesuai' then coalesce(r.nilai_validator, '{}'::jsonb) else '{}'::jsonb end,
         penyebab = case when r.hasil = 'tidak_sesuai' then nullif(btrim(r.penyebab), '') end,
         catatan = nullif(btrim(r.catatan), ''),
         dicek_pada = case when nullif(r.hasil, '') is null then null else now() end
    from jsonb_to_recordset(p_rows) as r(id uuid, hasil text, nilai_validator jsonb, penyebab text, catatan text)
   where s.id = r.id and s.sesi_id = p_sesi
     and coalesce(nullif(r.hasil, ''), 'sesuai') in ('sesuai', 'tidak_sesuai');
  get diagnostics v_n = row_count;
  return v_n;
end $$;


--
-- Name: sinkron_tanda_profil(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sinkron_tanda_profil() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_id text := case when tg_op = 'DELETE' then old.id_risiko else new.id_risiko end;
begin
  perform set_config('mutu.review_risiko', 'on', true);
  update public.data_risiko
     set is_profil_rs = exists (select 1 from public.profil_risiko_item where id_risiko = v_id)
   where id_risiko = v_id;
  perform set_config('mutu.review_risiko', 'off', true);
  return null;
end $$;


--
-- Name: survei_budaya_periode_publik(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.survei_budaya_periode_publik() RETURNS TABLE(id uuid, nama text, tanggal_mulai date, tanggal_selesai date)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select id, nama, tanggal_mulai, tanggal_selesai from public.survei_budaya_periode
   where status = 'dibuka' and current_date between tanggal_mulai and tanggal_selesai
   limit 1
$$;


--
-- Name: terapkan_sk_profil(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.terapkan_sk_profil() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  update public.profil_risiko_item
     set status = case when tg_op = 'DELETE' then 'usulan' else 'ditetapkan' end
   where tahun = case when tg_op = 'DELETE' then old.tahun else new.tahun end;
  return null;
end $$;


--
-- Name: teruskan_review_risiko(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.teruskan_review_risiko() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_lama text;
begin
  -- Hanya review terbaru yang menentukan skor risiko saat ini
  if exists (select 1 from public.risiko_review r where r.id_risiko = new.id_risiko
              and (r.tanggal, r.dibuat_pada) > (new.tanggal, new.dibuat_pada)) then
    return null;
  end if;
  select tingkat_risiko into v_lama from public.data_risiko where id_risiko = new.id_risiko;
  perform set_config('mutu.review_risiko', 'on', true);
  update public.data_risiko
     set dampak = new.dampak, frekuensi = new.probabilitas, review_terakhir = new.tanggal,
         review_berikutnya = (new.tanggal + public.mutu_interval_review(new.tingkat))::date,
         -- Naik dari Rendah (dulu tanpa verifikasi) ke Moderat atau lebih: perlu rencana & verifikasi Komite
         status = case when v_lama = 'Rendah' and new.tingkat <> 'Rendah' then 'revisi' else status end,
         catatan_verifikasi = case when v_lama = 'Rendah' and new.tingkat <> 'Rendah'
           then format('Tingkat naik dari Rendah menjadi %s pada review %s. Lengkapi rencana penanganan (PIC dan tenggat), lalu ajukan ke Komite.',
                       new.tingkat, to_char(new.tanggal, 'DD-MM-YYYY'))
           else catatan_verifikasi end
   where id_risiko = new.id_risiko;
  perform set_config('mutu.review_risiko', 'off', true);
  return null;
end $$;


--
-- Name: tutup_insiden_otomatis(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tutup_insiden_otomatis() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  update public.data_insiden i
     set status_investigasi = 'Selesai'
   where i.id_insiden = new.id_insiden
     and i.status_investigasi = 'Tindak Lanjut'
     and not exists (select 1 from public.insiden_tindak_lanjut t
                      where t.id_insiden = i.id_insiden and t.status in ('rencana', 'berjalan'))
     and exists (select 1 from public.insiden_tindak_lanjut t where t.id_insiden = i.id_insiden and t.status = 'selesai');
  return null;
end $$;


--
-- Name: tutup_tahun_mutu(integer, integer, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tutup_tahun_mutu(p_tahun integer, p_jumlah_baris integer, p_ringkasan jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_jumlah_db   int;
  v_arsip_masuk int;
  v_dipindah    int;
  v_hasil       jsonb;
begin
  if not public.mutu_is_admin() then
    raise exception 'Hanya role administrator yang dapat menjalankan Tutup Tahun.';
  end if;

  if p_tahun is null or p_tahun >= extract(year from now() at time zone 'Asia/Jakarta')::int then
    raise exception 'Tutup Tahun hanya untuk tahun yang sudah berakhir.';
  end if;

  if jsonb_typeof(p_ringkasan) is distinct from 'array' then
    raise exception 'Format ringkasan tidak valid.';
  end if;

  lock table public.data_mutu_harian in share row exclusive mode;

  select count(*) into v_jumlah_db from public.data_mutu_harian where tahun = p_tahun;

  if v_jumlah_db = 0 then
    raise exception 'Tidak ada data mentah untuk tahun %.', p_tahun;
  end if;

  if v_jumlah_db <> p_jumlah_baris then
    raise exception 'Jumlah data tidak cocok: aplikasi menghitung % baris, database berisi % baris. Proses dibatalkan, tidak ada data yang berubah. Muat ulang halaman lalu coba lagi.',
      p_jumlah_baris, v_jumlah_db;
  end if;

  if exists (select 1 from public.arsip_capaian_mutu where tahun = p_tahun) then
    raise exception 'Tahun % sudah pernah ditutup (arsip capaian sudah ada).', p_tahun;
  end if;

  -- Audit per baris dimatikan hanya di dalam transaksi ini
  perform set_config('mutu.lewati_audit', 'on', true);

  insert into public.arsip_capaian_mutu
    (tahun, bulan, id_indikator, judul_indikator, kategori_indikator, unit_pelaksana,
     numerator, denominator, capaian, target, satuan, is_tercapai)
  select tahun, bulan, id_indikator, judul_indikator, kategori_indikator, unit_pelaksana,
         numerator, denominator, capaian, target, satuan, is_tercapai
    from jsonb_populate_recordset(null::public.arsip_capaian_mutu, p_ringkasan);
  get diagnostics v_arsip_masuk = row_count;

  insert into public.data_mutu_harian_arsip
  select d.*, now(), auth.uid()
    from public.data_mutu_harian d
   where d.tahun = p_tahun;
  get diagnostics v_dipindah = row_count;

  delete from public.data_mutu_harian where tahun = p_tahun;

  perform set_config('mutu.lewati_audit', 'off', true);

  v_hasil := jsonb_build_object(
    'tahun', p_tahun,
    'ringkasan_disimpan', v_arsip_masuk,
    'data_mentah_dipindah', v_dipindah
  );

  insert into public.audit_log (user_id, user_email, user_nama, user_role, tabel, aksi, id_baris, data_baru)
  select auth.uid(), u.email, p.nama_lengkap, p.role, 'data_mutu_harian', 'TUTUP_TAHUN', p_tahun::text, v_hasil
    from (select 1) x
    left join public.profiles p on p.id = auth.uid()
    left join auth.users u on u.id = auth.uid();

  return v_hasil;
end $$;


--
-- Name: ubah_data_mutu(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ubah_data_mutu(p_rows jsonb) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  v_n int := 0;
  v_gagal jsonb;
begin
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'Format data tidak valid.'; end if;
  if jsonb_array_length(p_rows) = 0 then return jsonb_build_object('diubah', 0, 'gagal', '[]'::jsonb); end if;
  if jsonb_array_length(p_rows) > 2000 then raise exception 'Satu kali ubah maksimal 2.000 baris.'; end if;

  drop table if exists _ubah;
  create temp table _ubah on commit drop as
  select x.id, x.data_input, x.bulan, x.tahun
    from jsonb_to_recordset(p_rows) as x(id uuid, data_input jsonb, bulan int, tahun int);

  if exists (select 1 from _ubah where id is null or bulan not between 1 and 12 or tahun not between 2000 and 2100
                                   or jsonb_typeof(data_input) is distinct from 'array') then
    raise exception 'Format data tidak valid (id, bulan, tahun, atau isi).';
  end if;

  update public.data_mutu_harian d
     set data_input = u.data_input, bulan = u.bulan, tahun = u.tahun
    from _ubah u
   where d.id = u.id;
  get diagnostics v_n = row_count;

  -- Baris yang tidak berubah: sudah dihapus orang lain, atau bukan hak pengguna (RLS)
  select coalesce(jsonb_agg(u.id), '[]'::jsonb) into v_gagal
    from _ubah u
   where not exists (select 1 from public.data_mutu_harian d where d.id = u.id and d.data_input = u.data_input);

  return jsonb_build_object('diubah', v_n, 'gagal', v_gagal);
end $$;


--
-- Name: uji_rumus_mutu(text, text, text, text, integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.uji_rumus_mutu(p_id_form text, p_template_n text, p_template_d text, p_satuan text, p_tahun integer, p_unit_pelaksana text DEFAULT NULL::text) RETURNS TABLE(unit_kerja text, bulan integer, jumlah_baris bigint, numerator numeric, denominator numeric, capaian numeric)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select h.unit_kerja, h.bulan, h.jumlah_baris, h.numerator, h.denominator, h.capaian
    from public._mutu_hitung(
           jsonb_build_array(jsonb_build_object('kunci', 'uji', 'id_form', p_id_form, 'satuan', p_satuan,
                                                'unit_pelaksana', p_unit_pelaksana,
                                                'tn', p_template_n, 'td', p_template_d)),
           p_tahun) h
   order by h.unit_kerja, h.bulan
$$;


--
-- Name: validasi_capaian_sampel(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.validasi_capaian_sampel(p_sesi uuid, p_versi text) RETURNS numeric
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  with s as (
    select v.id_form, v.satuan, public.mutu_template(m.template_numerator) as tn,
           public.mutu_template(m.template_denominator) as td
      from public.validasi_sesi v join public.master_indikator m on m.id_indikator = v.id_indikator
     where v.id = p_sesi
  ),
  bagian as (
    select sisi, b.id_form as bf, b.tanda, b.rumus, s.id_form
      from s cross join lateral (values ('N', s.tn), ('D', s.td)) x(sisi, t)
      cross join lateral public.mutu_bagian(x.t) b
     where x.t is not null
  ),
  isi as (
    select case when p_versi = 'validator' then public.validasi_isi_benar(p.data_petugas, p.nilai_validator)
                else p.data_petugas end as d
      from public.validasi_sampel p where p.sesi_id = p_sesi
  ),
  total as (
    select b.sisi,
           case when b.rumus ->> 'tipe' = 'KONSTAN' then b.tanda * coalesce(public.mutu_angka(b.rumus ->> 'nilai'), 0)
                else (select coalesce(sum(b.tanda * public.mutu_nilai_rumus(b.rumus, i.d)), 0) from isi i) end as v
      from bagian b
  )
  select case when exists (select 1 from bagian where bf is not null and bf <> id_form) then null
              else public.mutu_capaian((select coalesce(sum(v), 0) from total where sisi = 'N'),
                                       (select coalesce(sum(v), 0) from total where sisi = 'D'),
                                       (select satuan from s)) end
$$;


--
-- Name: validasi_isi_benar(jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.validasi_isi_benar(p_data jsonb, p_koreksi jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    AS $$
  select coalesce(jsonb_agg(case when p_koreksi ? (x.n - 1)::text then p_koreksi -> ((x.n - 1)::text) else x.e end order by x.n), '[]'::jsonb)
    from jsonb_array_elements(case when jsonb_typeof(p_data) = 'array' then p_data else '[]'::jsonb end) with ordinality x(e, n)
$$;


--
-- Name: waktu_server(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.waktu_server() RETURNS timestamp with time zone
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$ select now() $$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: arsip_capaian_mutu; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.arsip_capaian_mutu (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tahun integer NOT NULL,
    bulan integer NOT NULL,
    id_indikator text NOT NULL,
    judul_indikator text,
    kategori_indikator text,
    unit_pelaksana text,
    numerator numeric,
    denominator numeric,
    capaian numeric,
    target numeric,
    satuan text,
    is_tercapai boolean,
    tanggal_arsip timestamp with time zone DEFAULT timezone('utc'::text, now())
);


--
-- Name: COLUMN arsip_capaian_mutu.unit_pelaksana; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.arsip_capaian_mutu.unit_pelaksana IS 'Unit yang melaporkan data (unit_kerja). Sejak 2026-09-28 arsip dibuat per unit.';


--
-- Name: audit_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.audit_log (
    id bigint NOT NULL,
    waktu timestamp with time zone DEFAULT now() NOT NULL,
    user_id uuid,
    user_email text,
    user_nama text,
    user_role text,
    tabel text NOT NULL,
    aksi text NOT NULL,
    id_baris text,
    kolom_berubah text[],
    data_lama jsonb,
    data_baru jsonb,
    CONSTRAINT audit_log_aksi_check CHECK ((aksi = ANY (ARRAY['INSERT'::text, 'UPDATE'::text, 'DELETE'::text, 'TUTUP_TAHUN'::text, 'IMPOR'::text, 'GANTI_NAMA_UNIT'::text])))
);


--
-- Name: audit_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.audit_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: audit_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.audit_log_id_seq OWNED BY public.audit_log.id;


--
-- Name: batas_kiriman; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.batas_kiriman (
    kunci text NOT NULL,
    waktu timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: data_fmea; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_fmea (
    id_proyek uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    tanggal_dibuat timestamp with time zone DEFAULT now(),
    nama_proses text NOT NULL,
    ketua_tim text,
    sumber_risiko text,
    status_proyek text DEFAULT 'Aktif'::text,
    tabel_data jsonb NOT NULL,
    id_risiko text
);


--
-- Name: data_insiden; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_insiden (
    id_insiden uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    waktu_lapor timestamp with time zone DEFAULT now(),
    waktu_insiden timestamp without time zone NOT NULL,
    unit_pelapor text NOT NULL,
    lokasi_kejadian text NOT NULL,
    nama_pasien text,
    no_rm text,
    jenis_insiden text NOT NULL,
    kronologi text NOT NULL,
    tindakan_segera text NOT NULL,
    pelaksana_tindakan text,
    skor_dampak integer NOT NULL,
    skor_probabilitas integer NOT NULL,
    grading_risiko text NOT NULL,
    nama_pelapor text,
    detail_spesifik jsonb,
    status_investigasi text DEFAULT 'Baru'::text,
    investigasi_komite jsonb,
    jenis_investigasi text,
    batas_investigasi date,
    diverifikasi_oleh text,
    diverifikasi_pada timestamp with time zone,
    alasan_ditolak text,
    lapor_eksternal_pada date,
    lapor_eksternal_nomor text,
    selesai_pada timestamp with time zone,
    jenis_insiden_pelapor text,
    skor_dampak_pelapor integer,
    skor_probabilitas_pelapor integer,
    grading_pelapor text,
    catatan_verifikasi text,
    CONSTRAINT data_insiden_jenis_investigasi_check CHECK (((jenis_investigasi IS NULL) OR (jenis_investigasi = ANY (ARRAY['sederhana'::text, 'rca'::text])))),
    CONSTRAINT data_insiden_status_alur_check CHECK ((status_investigasi = ANY (ARRAY['Baru'::text, 'Investigasi'::text, 'Tindak Lanjut'::text, 'Selesai'::text, 'Ditolak'::text])))
);


--
-- Name: data_mutu_harian; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_mutu_harian (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    unit_kerja text NOT NULL,
    id_indikator text,
    bulan integer NOT NULL,
    tahun integer NOT NULL,
    petugas_input text,
    data_input jsonb NOT NULL,
    kunci_kirim uuid,
    urutan_kirim integer
);


--
-- Name: data_mutu_harian_arsip; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_mutu_harian_arsip (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    unit_kerja text NOT NULL,
    id_indikator text,
    bulan integer NOT NULL,
    tahun integer NOT NULL,
    petugas_input text,
    data_input jsonb NOT NULL,
    diarsipkan_pada timestamp with time zone DEFAULT now() NOT NULL,
    diarsipkan_oleh uuid
);


--
-- Name: data_pdsa; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_pdsa (
    id_pdsa uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    tanggal_dibuat timestamp with time zone DEFAULT now(),
    unit_kerja text NOT NULL,
    judul_indikator text NOT NULL,
    id_indikator text NOT NULL,
    periode_analisis text NOT NULL,
    fase_saat_ini text DEFAULT 'PLAN'::text,
    plan_data jsonb,
    do_data jsonb,
    study_data jsonb,
    act_data jsonb,
    id_profil uuid,
    periode_tahun integer,
    periode_bulan integer,
    diperbarui_pada timestamp with time zone DEFAULT now(),
    CONSTRAINT data_pdsa_periode_bulan_check CHECK (((periode_bulan >= 1) AND (periode_bulan <= 12))),
    CONSTRAINT data_pdsa_periode_tahun_check CHECK (((periode_tahun >= 2000) AND (periode_tahun <= 2100)))
);


--
-- Name: data_risiko; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_risiko (
    id_risiko text NOT NULL,
    tahun integer NOT NULL,
    unit_kerja text NOT NULL,
    risiko_teridentifikasi text NOT NULL,
    penyebab text,
    dampak integer,
    frekuensi integer,
    dampak_timbul text,
    penanganan_saat_ini text,
    kontrol integer,
    skor_risiko integer,
    skor_akhir integer,
    status text DEFAULT 'draft'::text,
    kategori_risiko text,
    rencana_penanganan text,
    periode_program text,
    pic_penanganan text,
    realisasi text,
    rencana_lanjutan text,
    hasil_pemantauan text,
    status_penanganan text DEFAULT 'Belum Ditangani'::text,
    is_profil_rs boolean DEFAULT false,
    sumber_temuan text,
    pemilik_risiko text,
    tanggal_identifikasi date DEFAULT CURRENT_DATE,
    tingkat_risiko text,
    catatan_verifikasi text,
    diajukan_pada timestamp with time zone,
    diverifikasi_oleh text,
    diverifikasi_pada timestamp with time zone,
    review_terakhir date,
    review_berikutnya date,
    alasan_tutup text,
    ditutup_pada timestamp with time zone,
    diperbarui_pada timestamp with time zone DEFAULT now(),
    CONSTRAINT data_risiko_skor_wajib_check CHECK (((status = ANY (ARRAY['draft'::text, 'revisi'::text])) OR ((dampak IS NOT NULL) AND (frekuensi IS NOT NULL)))),
    CONSTRAINT data_risiko_status_alur_check CHECK ((status = ANY (ARRAY['draft'::text, 'terkirim'::text, 'diajukan'::text, 'revisi'::text, 'aktif'::text, 'ditutup'::text])))
);


--
-- Name: data_survey_budaya; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_survey_budaya (
    id_survey uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    "timestamp" timestamp with time zone DEFAULT now(),
    unit_kerja text NOT NULL,
    profesi text NOT NULL,
    jawaban_survey jsonb NOT NULL,
    id_periode uuid
);


--
-- Name: data_validasi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.data_validasi (
    id_validasi uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    tanggal_validasi timestamp with time zone DEFAULT now(),
    unit_kerja text NOT NULL,
    id_indikator text NOT NULL,
    judul_indikator text NOT NULL,
    bulan text NOT NULL,
    tahun integer NOT NULL,
    populasi_n_besar integer NOT NULL,
    sampel_n_kecil integer NOT NULL,
    capaian_a numeric(10,2) NOT NULL,
    capaian_b numeric(10,2) NOT NULL,
    akurasi numeric(5,2) NOT NULL,
    status_validasi text NOT NULL,
    nama_validator text NOT NULL,
    id_sesi uuid
);


--
-- Name: inm_pembanding; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.inm_pembanding (
    id_rs uuid NOT NULL,
    tahun integer NOT NULL,
    bulan integer NOT NULL,
    kode text NOT NULL,
    nilai numeric(6,2),
    cara_ambil text DEFAULT 'otomatis'::text NOT NULL,
    diambil_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT inm_pembanding_bulan_check CHECK (((bulan >= 1) AND (bulan <= 12))),
    CONSTRAINT inm_pembanding_cara_ambil_check CHECK ((cara_ambil = ANY (ARRAY['otomatis'::text, 'tempel'::text]))),
    CONSTRAINT inm_pembanding_kode_check CHECK ((kode = ANY (ARRAY['kebersihan_tangan'::text, 'apd'::text, 'identifikasi'::text, 'sc'::text, 'rawat_jalan'::text, 'operasi_elektif'::text, 'visite'::text, 'hasil_kritis'::text, 'fornas'::text, 'clinical_pathway'::text, 'pasien_jatuh'::text, 'komplain'::text, 'kepuasan'::text]))),
    CONSTRAINT inm_pembanding_nilai_check CHECK (((nilai >= (0)::numeric) AND (nilai <= (100)::numeric))),
    CONSTRAINT inm_pembanding_tahun_check CHECK (((tahun >= 2020) AND (tahun <= 2100)))
);


--
-- Name: insiden_tindak_lanjut; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.insiden_tindak_lanjut (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_insiden uuid NOT NULL,
    rekomendasi text,
    tindakan text NOT NULL,
    pic text,
    tenggat date,
    status text DEFAULT 'rencana'::text NOT NULL,
    bukti text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    selesai_pada timestamp with time zone,
    CONSTRAINT insiden_tindak_lanjut_status_check CHECK ((status = ANY (ARRAY['rencana'::text, 'berjalan'::text, 'selesai'::text, 'batal'::text])))
);


--
-- Name: kunci_periode_mutu; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kunci_periode_mutu (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tahun integer NOT NULL,
    bulan integer NOT NULL,
    unit_kerja text,
    catatan text,
    dikunci_oleh uuid DEFAULT auth.uid(),
    dikunci_nama text,
    dikunci_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT kunci_periode_mutu_bulan_check CHECK (((bulan >= 1) AND (bulan <= 12))),
    CONSTRAINT kunci_periode_mutu_tahun_check CHECK (((tahun >= 2000) AND (tahun <= 2100)))
);


--
-- Name: laporan_periodik; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.laporan_periodik (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    jenis text NOT NULL,
    tahun integer NOT NULL,
    nomor integer NOT NULL,
    judul text,
    status text DEFAULT 'draf'::text NOT NULL,
    versi integer DEFAULT 0 NOT NULL,
    data jsonb,
    narasi jsonb DEFAULT '{}'::jsonb NOT NULL,
    ai_model text,
    dikompilasi_pada timestamp with time zone,
    dikompilasi_oleh text,
    nomor_surat text,
    diajukan_oleh text,
    diajukan_pada timestamp with time zone,
    disposisi_direktur text,
    tanggal_disposisi date,
    disetujui_oleh text,
    disetujui_pada timestamp with time zone,
    dibuat_oleh text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    diperbarui_oleh text,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    tanggapan_direktur jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT laporan_periodik_check CHECK ((((jenis = 'triwulan'::text) AND ((nomor >= 1) AND (nomor <= 4))) OR ((jenis = 'semester'::text) AND ((nomor >= 1) AND (nomor <= 2))) OR ((jenis = 'tahunan'::text) AND (nomor = 1)))),
    CONSTRAINT laporan_periodik_jenis_check CHECK ((jenis = ANY (ARRAY['triwulan'::text, 'semester'::text, 'tahunan'::text]))),
    CONSTRAINT laporan_periodik_status_check CHECK ((status = ANY (ARRAY['draf'::text, 'diajukan'::text, 'disetujui'::text]))),
    CONSTRAINT laporan_periodik_tahun_check CHECK (((tahun >= 2000) AND (tahun <= 2100)))
);


--
-- Name: laporan_periodik_riwayat; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.laporan_periodik_riwayat (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_laporan uuid NOT NULL,
    versi integer,
    status text,
    keterangan text,
    data jsonb,
    narasi jsonb,
    disposisi_direktur text,
    dicatat_oleh text,
    dicatat_pada timestamp with time zone DEFAULT now() NOT NULL,
    tanggapan_direktur jsonb
);


--
-- Name: laporan_tindak_lanjut; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.laporan_tindak_lanjut (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_laporan uuid NOT NULL,
    sumber text DEFAULT 'disposisi'::text NOT NULL,
    uraian text NOT NULL,
    unit_kerja text,
    pic text,
    tenggat date,
    status text DEFAULT 'rencana'::text NOT NULL,
    progres text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    selesai_pada timestamp with time zone,
    CONSTRAINT laporan_tindak_lanjut_status_check CHECK ((status = ANY (ARRAY['rencana'::text, 'berjalan'::text, 'selesai'::text, 'batal'::text]))),
    CONSTRAINT laporan_tindak_lanjut_sumber_check CHECK ((sumber = ANY (ARRAY['rekomendasi'::text, 'disposisi'::text])))
);


--
-- Name: laporan_umpan_balik_unit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.laporan_umpan_balik_unit (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_laporan uuid NOT NULL,
    unit_kerja text NOT NULL,
    ringkasan text,
    apresiasi jsonb DEFAULT '[]'::jsonb NOT NULL,
    perhatian jsonb DEFAULT '[]'::jsonb NOT NULL,
    saran jsonb DEFAULT '[]'::jsonb NOT NULL,
    sumber text,
    diperbarui_oleh text,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: master_indikator; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.master_indikator (
    id_indikator uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    id_form text NOT NULL,
    judul_indikator text NOT NULL,
    kategori_indikator text,
    satuan text,
    target double precision,
    arah_target text,
    dasar_pemikiran text,
    dimensi_mutu text,
    tujuan text,
    definisi_operasional text,
    jenis_indikator text,
    num_teks text,
    den_teks text,
    kriteria_inklusi text,
    kriteria_eksklusi text,
    rumus_kalkulasi text,
    cara_penilaian text,
    metode_pengumpulan text,
    sumber_data text,
    instrumen_pengambilan text,
    besar_sampel text,
    cara_pengambilan_sampel text,
    periode_pengumpulan text,
    periode_pelaporan text,
    periode_analisis text,
    penyajian_data text,
    unit_pelaksana text,
    kolom_kriteria text,
    template_numerator text,
    template_denominator text,
    status_aktif boolean DEFAULT true,
    berlaku_mulai date,
    catatan_perubahan text
);


--
-- Name: master_indikator_versi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.master_indikator_versi (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_indikator uuid NOT NULL,
    berlaku_mulai date NOT NULL,
    id_form text,
    template_numerator text,
    template_denominator text,
    satuan text,
    target text,
    arah_target text,
    unit_pelaksana text,
    catatan text,
    dibuat_oleh text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT master_indikator_versi_berlaku_mulai_check CHECK ((EXTRACT(day FROM berlaku_mulai) = (1)::numeric))
);


--
-- Name: master_unit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.master_unit (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    nama_unit text NOT NULL,
    kepala_unit text,
    daftar_form text
);


--
-- Name: notifikasi_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notifikasi_log (
    id bigint NOT NULL,
    waktu timestamp with time zone DEFAULT now() NOT NULL,
    kejadian text NOT NULL,
    ref text,
    saluran text NOT NULL,
    tujuan text,
    status text NOT NULL,
    keterangan text,
    uji boolean DEFAULT false NOT NULL,
    CONSTRAINT notifikasi_log_saluran_check CHECK ((saluran = ANY (ARRAY['wa'::text, 'email'::text, '-'::text]))),
    CONSTRAINT notifikasi_log_status_check CHECK ((status = ANY (ARRAY['terkirim'::text, 'gagal'::text, 'dilewati'::text])))
);


--
-- Name: notifikasi_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.notifikasi_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: notifikasi_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.notifikasi_log_id_seq OWNED BY public.notifikasi_log.id;


--
-- Name: pengaturan_institusi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pengaturan_institusi (
    id integer DEFAULT 1 NOT NULL,
    nama_rs text DEFAULT 'RSUD Saras Adyatma'::text NOT NULL,
    nama_singkat text DEFAULT 'RSUD Saras Adyatma'::text,
    pemilik text DEFAULT 'Pemerintah Kabupaten Bantul'::text,
    alamat text,
    kota text DEFAULT 'Bantul'::text,
    telepon text,
    email text,
    situs_web text,
    logo_data text,
    direktur_nama text,
    direktur_nip text,
    ketua_komite_nama text,
    ketua_komite_nip text,
    sekretaris_komite_nama text,
    sekretaris_komite_nip text,
    diperbarui_oleh text,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    dinas_induk text DEFAULT 'Dinas Kesehatan'::text,
    CONSTRAINT pengaturan_institusi_id_check CHECK ((id = 1)),
    CONSTRAINT pengaturan_institusi_logo_data_check CHECK (((logo_data IS NULL) OR ((logo_data ~~ 'data:image/%'::text) AND (length(logo_data) <= 600000))))
);


--
-- Name: pengaturan_notifikasi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pengaturan_notifikasi (
    id integer DEFAULT 1 NOT NULL,
    wa_aktif boolean DEFAULT false NOT NULL,
    email_aktif boolean DEFAULT false NOT NULL,
    wa_grup jsonb DEFAULT '{"pic": {"id": "", "nama": ""}, "komite": {"id": "", "nama": ""}}'::jsonb NOT NULL,
    email_penerima jsonb DEFAULT '{"pic": [], "komite": []}'::jsonb NOT NULL,
    aturan jsonb DEFAULT '{"belum_lapor": {"wa": "pic", "email": "pic"}, "insiden_baru": {"wa": "komite", "email": "komite"}, "risiko_diajukan": {"wa": "komite", "email": "komite"}, "tindak_lanjut_terlambat": {"wa": "komite", "email": "komite"}}'::jsonb NOT NULL,
    url_aplikasi text DEFAULT 'https://muturssa.github.io/'::text NOT NULL,
    url_fungsi text DEFAULT 'https://ewosnpbpwkwxktakpibn.supabase.co/functions/v1/kirim-notifikasi'::text NOT NULL,
    diperbarui_oleh text,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT pengaturan_notifikasi_check CHECK (((jsonb_typeof(wa_grup) = 'object'::text) AND (jsonb_typeof(email_penerima) = 'object'::text) AND (jsonb_typeof(aturan) = 'object'::text))),
    CONSTRAINT pengaturan_notifikasi_check1 CHECK (((url_aplikasi ~ '^https?://'::text) AND (url_fungsi ~ '^https://'::text))),
    CONSTRAINT pengaturan_notifikasi_email_penerima_check CHECK ((length((email_penerima)::text) <= 5000)),
    CONSTRAINT pengaturan_notifikasi_id_check CHECK ((id = 1))
);


--
-- Name: profil_risiko_item; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profil_risiko_item (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tahun integer NOT NULL,
    id_risiko text NOT NULL,
    kategori text,
    urutan integer,
    status text DEFAULT 'usulan'::text NOT NULL,
    catatan text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT profil_risiko_item_status_check CHECK ((status = ANY (ARRAY['usulan'::text, 'ditetapkan'::text]))),
    CONSTRAINT profil_risiko_item_tahun_check CHECK (((tahun >= 2000) AND (tahun <= 2100)))
);


--
-- Name: profil_risiko_sk; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profil_risiko_sk (
    tahun integer NOT NULL,
    nomor_sk text NOT NULL,
    tanggal_sk date NOT NULL,
    catatan text,
    diinput_oleh text,
    diinput_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT profil_risiko_sk_tahun_check CHECK (((tahun >= 2000) AND (tahun <= 2100)))
);


--
-- Name: profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profiles (
    id uuid NOT NULL,
    nama_lengkap text,
    role text DEFAULT 'Staff'::text NOT NULL,
    unit_kerja text,
    allowed_pages text[] DEFAULT ARRAY['index.html'::text, 'login.html'::text] NOT NULL,
    status text DEFAULT 'Aktif'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    email text,
    wajib_ganti_password boolean DEFAULT false NOT NULL
);


--
-- Name: risiko_review; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.risiko_review (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_risiko text NOT NULL,
    tanggal date DEFAULT CURRENT_DATE NOT NULL,
    dampak integer NOT NULL,
    probabilitas integer NOT NULL,
    tingkat text,
    progres text,
    efektivitas text,
    peninjau_nama text,
    dibuat_oleh uuid DEFAULT auth.uid(),
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT risiko_review_dampak_check CHECK (((dampak >= 1) AND (dampak <= 5))),
    CONSTRAINT risiko_review_efektivitas_check CHECK ((efektivitas = ANY (ARRAY['efektif'::text, 'sebagian'::text, 'belum efektif'::text]))),
    CONSTRAINT risiko_review_probabilitas_check CHECK (((probabilitas >= 1) AND (probabilitas <= 5)))
);


--
-- Name: risiko_tindakan; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.risiko_tindakan (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_risiko text NOT NULL,
    opsi text DEFAULT 'kurangi'::text NOT NULL,
    tindakan text NOT NULL,
    pic text,
    tenggat date,
    status text DEFAULT 'rencana'::text NOT NULL,
    bukti text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    selesai_pada timestamp with time zone,
    CONSTRAINT risiko_tindakan_opsi_check CHECK ((opsi = ANY (ARRAY['hindari'::text, 'kurangi'::text, 'alihkan'::text, 'terima'::text]))),
    CONSTRAINT risiko_tindakan_status_check CHECK ((status = ANY (ARRAY['rencana'::text, 'berjalan'::text, 'selesai'::text, 'batal'::text])))
);


--
-- Name: role_permissions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.role_permissions (
    id bigint NOT NULL,
    role text DEFAULT ''::text,
    allowed_pages text DEFAULT ''::text,
    is_admin boolean DEFAULT false NOT NULL
);


--
-- Name: role_permissions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.role_permissions ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.role_permissions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: rs_pembanding; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.rs_pembanding (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    nama_sumber text NOT NULL,
    nama_tampil text NOT NULL,
    kata_kunci text NOT NULL,
    urut integer DEFAULT 0 NOT NULL,
    aktif boolean DEFAULT true NOT NULL,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT rs_pembanding_kata_kunci_check CHECK (((length(btrim(kata_kunci)) >= 3) AND (length(btrim(kata_kunci)) <= 80))),
    CONSTRAINT rs_pembanding_nama_sumber_check CHECK (((length(btrim(nama_sumber)) >= 3) AND (length(btrim(nama_sumber)) <= 200))),
    CONSTRAINT rs_pembanding_nama_tampil_check CHECK (((length(btrim(nama_tampil)) >= 3) AND (length(btrim(nama_tampil)) <= 60)))
);


--
-- Name: setup_formulir; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.setup_formulir (
    id_form text NOT NULL,
    kolom jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: supervisi_hasil; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.supervisi_hasil (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_sesi uuid NOT NULL,
    urut integer NOT NULL,
    id_risiko text NOT NULL,
    kategori_risiko text,
    jenis_risiko text NOT NULL,
    tingkat_risiko text,
    id_tindakan uuid NOT NULL,
    opsi text,
    langkah text NOT NULL,
    pic text,
    tenggat date,
    status_rencana text,
    status text,
    temuan text,
    tindakan_diambil text,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT supervisi_hasil_status_check CHECK ((status = ANY (ARRAY['sesuai'::text, 'tidak_sesuai'::text]))),
    CONSTRAINT supervisi_hasil_temuan_check CHECK ((length(temuan) <= 4000)),
    CONSTRAINT supervisi_hasil_tindakan_diambil_check CHECK ((length(tindakan_diambil) <= 4000))
);


--
-- Name: supervisi_pmkp_butir; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.supervisi_pmkp_butir (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    urut integer DEFAULT 0 NOT NULL,
    nomor text,
    unsur text NOT NULL,
    label_keterangan text,
    kode_data text,
    aktif boolean DEFAULT true NOT NULL,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT supervisi_pmkp_butir_kode_data_check CHECK ((kode_data = ANY (ARRAY['profil'::text, 'pic'::text, 'definisi'::text, 'formulir'::text, 'kesesuaian'::text, 'ketepatan'::text, 'validasi'::text]))),
    CONSTRAINT supervisi_pmkp_butir_label_keterangan_check CHECK ((length(label_keterangan) <= 200)),
    CONSTRAINT supervisi_pmkp_butir_nomor_check CHECK ((length(nomor) <= 10)),
    CONSTRAINT supervisi_pmkp_butir_unsur_check CHECK (((length(btrim(unsur)) >= 1) AND (length(btrim(unsur)) <= 500)))
);


--
-- Name: supervisi_pmkp_hasil; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.supervisi_pmkp_hasil (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    id_sesi uuid NOT NULL,
    id_butir uuid,
    urut integer NOT NULL,
    nomor text,
    unsur text NOT NULL,
    label_keterangan text,
    kode_data text,
    hasil text,
    keterangan text,
    permasalahan text,
    tindak_lanjut text,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT supervisi_pmkp_hasil_hasil_check CHECK ((hasil = ANY (ARRAY['ya'::text, 'tidak'::text]))),
    CONSTRAINT supervisi_pmkp_hasil_keterangan_check CHECK ((length(keterangan) <= 2000)),
    CONSTRAINT supervisi_pmkp_hasil_permasalahan_check CHECK ((length(permasalahan) <= 4000)),
    CONSTRAINT supervisi_pmkp_hasil_tindak_lanjut_check CHECK ((length(tindak_lanjut) <= 4000))
);


--
-- Name: supervisi_pmkp_sesi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.supervisi_pmkp_sesi (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    unit_kerja text NOT NULL,
    tanggal date DEFAULT CURRENT_DATE NOT NULL,
    jam time without time zone,
    petugas text NOT NULL,
    pj_unit text,
    catatan text,
    status text DEFAULT 'draft'::text NOT NULL,
    jml_butir integer DEFAULT 0 NOT NULL,
    jml_ya integer DEFAULT 0 NOT NULL,
    jml_tidak integer DEFAULT 0 NOT NULL,
    kepatuhan numeric(5,2),
    data_pendukung jsonb,
    dibuat_oleh text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    selesai_pada timestamp with time zone,
    CONSTRAINT supervisi_pmkp_sesi_catatan_check CHECK ((length(catatan) <= 8000)),
    CONSTRAINT supervisi_pmkp_sesi_petugas_check CHECK (((length(btrim(petugas)) >= 1) AND (length(btrim(petugas)) <= 300))),
    CONSTRAINT supervisi_pmkp_sesi_pj_unit_check CHECK ((length(pj_unit) <= 300)),
    CONSTRAINT supervisi_pmkp_sesi_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'selesai'::text])))
);


--
-- Name: supervisi_sesi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.supervisi_sesi (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    unit_kerja text NOT NULL,
    tanggal date DEFAULT CURRENT_DATE NOT NULL,
    jam time without time zone,
    pelaksana text NOT NULL,
    pendamping text,
    catatan text,
    status text DEFAULT 'draft'::text NOT NULL,
    jml_risiko integer DEFAULT 0 NOT NULL,
    jml_butir integer DEFAULT 0 NOT NULL,
    jml_sesuai integer DEFAULT 0 NOT NULL,
    jml_tidak_sesuai integer DEFAULT 0 NOT NULL,
    kepatuhan numeric(5,2),
    dibuat_oleh text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    selesai_pada timestamp with time zone,
    CONSTRAINT supervisi_sesi_catatan_check CHECK ((length(catatan) <= 8000)),
    CONSTRAINT supervisi_sesi_pelaksana_check CHECK (((length(btrim(pelaksana)) >= 1) AND (length(btrim(pelaksana)) <= 300))),
    CONSTRAINT supervisi_sesi_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'selesai'::text])))
);


--
-- Name: survei_budaya_laporan; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.survei_budaya_laporan (
    id_periode uuid NOT NULL,
    cakupan text DEFAULT 'SEMUA'::text NOT NULL,
    narasi jsonb DEFAULT '{}'::jsonb NOT NULL,
    ai_model text,
    diperbarui_oleh text,
    diperbarui_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT survei_budaya_laporan_cakupan_check CHECK (((length(cakupan) >= 1) AND (length(cakupan) <= 200))),
    CONSTRAINT survei_budaya_laporan_narasi_check CHECK (((jsonb_typeof(narasi) = 'object'::text) AND (length((narasi)::text) <= 200000)))
);


--
-- Name: survei_budaya_periode; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.survei_budaya_periode (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    nama text NOT NULL,
    tanggal_mulai date NOT NULL,
    tanggal_selesai date NOT NULL,
    status text DEFAULT 'dibuka'::text NOT NULL,
    target_respons numeric(5,2) DEFAULT 60,
    catatan text,
    dibuat_oleh text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT survei_budaya_periode_check CHECK ((tanggal_selesai >= tanggal_mulai)),
    CONSTRAINT survei_budaya_periode_status_check CHECK ((status = ANY (ARRAY['dibuka'::text, 'ditutup'::text]))),
    CONSTRAINT survei_budaya_periode_target_respons_check CHECK (((target_respons IS NULL) OR ((target_respons >= (0)::numeric) AND (target_respons <= (100)::numeric))))
);


--
-- Name: survei_budaya_staf; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.survei_budaya_staf (
    id_periode uuid NOT NULL,
    unit_kerja text NOT NULL,
    jumlah_staf integer NOT NULL,
    CONSTRAINT survei_budaya_staf_jumlah_staf_check CHECK ((jumlah_staf > 0))
);


--
-- Name: validasi_sampel; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.validasi_sampel (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    sesi_id uuid NOT NULL,
    urutan integer NOT NULL,
    id_data uuid,
    unit_kerja text,
    petugas_input text,
    data_petugas jsonb NOT NULL,
    hasil text,
    nilai_validator jsonb DEFAULT '{}'::jsonb NOT NULL,
    penyebab text,
    catatan text,
    dicek_pada timestamp with time zone,
    CONSTRAINT validasi_sampel_hasil_check CHECK ((hasil = ANY (ARRAY['sesuai'::text, 'tidak_sesuai'::text])))
);


--
-- Name: validasi_sesi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.validasi_sesi (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tahun integer NOT NULL,
    bulan integer NOT NULL,
    unit_kerja text NOT NULL,
    id_indikator uuid NOT NULL,
    id_form text NOT NULL,
    judul_indikator text,
    satuan text,
    margin_error numeric DEFAULT 0.05 NOT NULL,
    kolom_cek integer[] DEFAULT '{}'::integer[] NOT NULL,
    populasi integer DEFAULT 0 NOT NULL,
    jumlah_sampel integer DEFAULT 0 NOT NULL,
    capaian_populasi numeric,
    status text DEFAULT 'draft'::text NOT NULL,
    jumlah_sesuai integer,
    akurasi numeric,
    status_validasi text,
    capaian_sampel_petugas numeric,
    capaian_sampel_validator numeric,
    analisis_penyebab text,
    rencana_perbaikan text,
    ulang_dari uuid,
    validator_id uuid DEFAULT auth.uid(),
    validator_nama text,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    selesai_pada timestamp with time zone,
    id_validasi uuid,
    CONSTRAINT validasi_sesi_bulan_check CHECK (((bulan >= 1) AND (bulan <= 12))),
    CONSTRAINT validasi_sesi_margin_error_check CHECK ((margin_error = ANY (ARRAY[0.05, 0.10]))),
    CONSTRAINT validasi_sesi_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'selesai'::text]))),
    CONSTRAINT validasi_sesi_status_validasi_check CHECK ((status_validasi = ANY (ARRAY['VALID'::text, 'TIDAK VALID'::text]))),
    CONSTRAINT validasi_sesi_tahun_check CHECK (((tahun >= 2000) AND (tahun <= 2100)))
);


--
-- Name: audit_log id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log ALTER COLUMN id SET DEFAULT nextval('public.audit_log_id_seq'::regclass);


--
-- Name: notifikasi_log id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifikasi_log ALTER COLUMN id SET DEFAULT nextval('public.notifikasi_log_id_seq'::regclass);


--
-- Name: arsip_capaian_mutu arsip_capaian_mutu_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.arsip_capaian_mutu
    ADD CONSTRAINT arsip_capaian_mutu_pkey PRIMARY KEY (id);


--
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (id);


--
-- Name: data_fmea data_fmea_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_fmea
    ADD CONSTRAINT data_fmea_pkey PRIMARY KEY (id_proyek);


--
-- Name: data_insiden data_insiden_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_insiden
    ADD CONSTRAINT data_insiden_pkey PRIMARY KEY (id_insiden);


--
-- Name: data_mutu_harian data_mutu_harian_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_mutu_harian
    ADD CONSTRAINT data_mutu_harian_pkey PRIMARY KEY (id);


--
-- Name: data_pdsa data_pdsa_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_pdsa
    ADD CONSTRAINT data_pdsa_pkey PRIMARY KEY (id_pdsa);


--
-- Name: data_risiko data_risiko_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_risiko
    ADD CONSTRAINT data_risiko_pkey PRIMARY KEY (id_risiko);


--
-- Name: data_survey_budaya data_survey_budaya_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_survey_budaya
    ADD CONSTRAINT data_survey_budaya_pkey PRIMARY KEY (id_survey);


--
-- Name: data_validasi data_validasi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_validasi
    ADD CONSTRAINT data_validasi_pkey PRIMARY KEY (id_validasi);


--
-- Name: inm_pembanding inm_pembanding_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.inm_pembanding
    ADD CONSTRAINT inm_pembanding_pkey PRIMARY KEY (id_rs, tahun, bulan, kode);


--
-- Name: insiden_tindak_lanjut insiden_tindak_lanjut_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insiden_tindak_lanjut
    ADD CONSTRAINT insiden_tindak_lanjut_pkey PRIMARY KEY (id);


--
-- Name: kunci_periode_mutu kunci_periode_mutu_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kunci_periode_mutu
    ADD CONSTRAINT kunci_periode_mutu_pkey PRIMARY KEY (id);


--
-- Name: laporan_periodik laporan_periodik_jenis_tahun_nomor_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_periodik
    ADD CONSTRAINT laporan_periodik_jenis_tahun_nomor_key UNIQUE (jenis, tahun, nomor);


--
-- Name: laporan_periodik laporan_periodik_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_periodik
    ADD CONSTRAINT laporan_periodik_pkey PRIMARY KEY (id);


--
-- Name: laporan_periodik_riwayat laporan_periodik_riwayat_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_periodik_riwayat
    ADD CONSTRAINT laporan_periodik_riwayat_pkey PRIMARY KEY (id);


--
-- Name: laporan_tindak_lanjut laporan_tindak_lanjut_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_tindak_lanjut
    ADD CONSTRAINT laporan_tindak_lanjut_pkey PRIMARY KEY (id);


--
-- Name: laporan_umpan_balik_unit laporan_umpan_balik_unit_id_laporan_unit_kerja_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_umpan_balik_unit
    ADD CONSTRAINT laporan_umpan_balik_unit_id_laporan_unit_kerja_key UNIQUE (id_laporan, unit_kerja);


--
-- Name: laporan_umpan_balik_unit laporan_umpan_balik_unit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_umpan_balik_unit
    ADD CONSTRAINT laporan_umpan_balik_unit_pkey PRIMARY KEY (id);


--
-- Name: master_indikator master_indikator_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.master_indikator
    ADD CONSTRAINT master_indikator_pkey PRIMARY KEY (id_indikator);


--
-- Name: master_indikator_versi master_indikator_versi_id_indikator_berlaku_mulai_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.master_indikator_versi
    ADD CONSTRAINT master_indikator_versi_id_indikator_berlaku_mulai_key UNIQUE (id_indikator, berlaku_mulai);


--
-- Name: master_indikator_versi master_indikator_versi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.master_indikator_versi
    ADD CONSTRAINT master_indikator_versi_pkey PRIMARY KEY (id);


--
-- Name: master_unit master_unit_nama_unit_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.master_unit
    ADD CONSTRAINT master_unit_nama_unit_key UNIQUE (nama_unit);


--
-- Name: master_unit master_unit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.master_unit
    ADD CONSTRAINT master_unit_pkey PRIMARY KEY (id);


--
-- Name: notifikasi_log notifikasi_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifikasi_log
    ADD CONSTRAINT notifikasi_log_pkey PRIMARY KEY (id);


--
-- Name: pengaturan_institusi pengaturan_institusi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pengaturan_institusi
    ADD CONSTRAINT pengaturan_institusi_pkey PRIMARY KEY (id);


--
-- Name: pengaturan_notifikasi pengaturan_notifikasi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pengaturan_notifikasi
    ADD CONSTRAINT pengaturan_notifikasi_pkey PRIMARY KEY (id);


--
-- Name: profil_risiko_item profil_risiko_item_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profil_risiko_item
    ADD CONSTRAINT profil_risiko_item_pkey PRIMARY KEY (id);


--
-- Name: profil_risiko_item profil_risiko_item_tahun_id_risiko_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profil_risiko_item
    ADD CONSTRAINT profil_risiko_item_tahun_id_risiko_key UNIQUE (tahun, id_risiko);


--
-- Name: profil_risiko_sk profil_risiko_sk_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profil_risiko_sk
    ADD CONSTRAINT profil_risiko_sk_pkey PRIMARY KEY (tahun);


--
-- Name: profiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);


--
-- Name: risiko_review risiko_review_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.risiko_review
    ADD CONSTRAINT risiko_review_pkey PRIMARY KEY (id);


--
-- Name: risiko_tindakan risiko_tindakan_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.risiko_tindakan
    ADD CONSTRAINT risiko_tindakan_pkey PRIMARY KEY (id);


--
-- Name: role_permissions role_permissions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.role_permissions
    ADD CONSTRAINT role_permissions_pkey PRIMARY KEY (id);


--
-- Name: rs_pembanding rs_pembanding_nama_sumber_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rs_pembanding
    ADD CONSTRAINT rs_pembanding_nama_sumber_key UNIQUE (nama_sumber);


--
-- Name: rs_pembanding rs_pembanding_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rs_pembanding
    ADD CONSTRAINT rs_pembanding_pkey PRIMARY KEY (id);


--
-- Name: setup_formulir setup_formulir_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.setup_formulir
    ADD CONSTRAINT setup_formulir_pkey PRIMARY KEY (id_form);


--
-- Name: supervisi_hasil supervisi_hasil_id_sesi_id_tindakan_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_hasil
    ADD CONSTRAINT supervisi_hasil_id_sesi_id_tindakan_key UNIQUE (id_sesi, id_tindakan);


--
-- Name: supervisi_hasil supervisi_hasil_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_hasil
    ADD CONSTRAINT supervisi_hasil_pkey PRIMARY KEY (id);


--
-- Name: supervisi_pmkp_butir supervisi_pmkp_butir_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_pmkp_butir
    ADD CONSTRAINT supervisi_pmkp_butir_pkey PRIMARY KEY (id);


--
-- Name: supervisi_pmkp_hasil supervisi_pmkp_hasil_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_pmkp_hasil
    ADD CONSTRAINT supervisi_pmkp_hasil_pkey PRIMARY KEY (id);


--
-- Name: supervisi_pmkp_sesi supervisi_pmkp_sesi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_pmkp_sesi
    ADD CONSTRAINT supervisi_pmkp_sesi_pkey PRIMARY KEY (id);


--
-- Name: supervisi_sesi supervisi_sesi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_sesi
    ADD CONSTRAINT supervisi_sesi_pkey PRIMARY KEY (id);


--
-- Name: survei_budaya_laporan survei_budaya_laporan_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.survei_budaya_laporan
    ADD CONSTRAINT survei_budaya_laporan_pkey PRIMARY KEY (id_periode, cakupan);


--
-- Name: survei_budaya_periode survei_budaya_periode_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.survei_budaya_periode
    ADD CONSTRAINT survei_budaya_periode_pkey PRIMARY KEY (id);


--
-- Name: survei_budaya_staf survei_budaya_staf_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.survei_budaya_staf
    ADD CONSTRAINT survei_budaya_staf_pkey PRIMARY KEY (id_periode, unit_kerja);


--
-- Name: validasi_sampel validasi_sampel_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.validasi_sampel
    ADD CONSTRAINT validasi_sampel_pkey PRIMARY KEY (id);


--
-- Name: validasi_sampel validasi_sampel_sesi_id_urutan_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.validasi_sampel
    ADD CONSTRAINT validasi_sampel_sesi_id_urutan_key UNIQUE (sesi_id, urutan);


--
-- Name: validasi_sesi validasi_sesi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.validasi_sesi
    ADD CONSTRAINT validasi_sesi_pkey PRIMARY KEY (id);


--
-- Name: arsip_capaian_mutu_tahun_bulan_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX arsip_capaian_mutu_tahun_bulan_idx ON public.arsip_capaian_mutu USING btree (tahun, bulan);


--
-- Name: arsip_capaian_mutu_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX arsip_capaian_mutu_unit_idx ON public.arsip_capaian_mutu USING btree (unit_pelaksana, tahun, bulan);


--
-- Name: audit_log_baris_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_log_baris_idx ON public.audit_log USING btree (tabel, id_baris);


--
-- Name: audit_log_tabel_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_log_tabel_idx ON public.audit_log USING btree (tabel, waktu DESC);


--
-- Name: audit_log_user_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_log_user_idx ON public.audit_log USING btree (user_id, waktu DESC);


--
-- Name: audit_log_waktu_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_log_waktu_idx ON public.audit_log USING btree (waktu DESC);


--
-- Name: batas_kiriman_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX batas_kiriman_idx ON public.batas_kiriman USING btree (kunci, waktu);


--
-- Name: data_insiden_lapor_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_insiden_lapor_idx ON public.data_insiden USING btree (waktu_lapor);


--
-- Name: data_insiden_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_insiden_unit_idx ON public.data_insiden USING btree (unit_pelapor);


--
-- Name: data_insiden_waktu_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_insiden_waktu_idx ON public.data_insiden USING btree (waktu_insiden);


--
-- Name: data_mutu_harian_arsip_tahun_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_mutu_harian_arsip_tahun_idx ON public.data_mutu_harian_arsip USING btree (tahun);


--
-- Name: data_mutu_harian_indikator_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_mutu_harian_indikator_idx ON public.data_mutu_harian USING btree (id_indikator, tahun, bulan);


--
-- Name: data_mutu_harian_kunci_kirim_uidx; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX data_mutu_harian_kunci_kirim_uidx ON public.data_mutu_harian USING btree (kunci_kirim, urutan_kirim) WHERE (kunci_kirim IS NOT NULL);


--
-- Name: data_mutu_harian_tahun_bulan_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_mutu_harian_tahun_bulan_idx ON public.data_mutu_harian USING btree (tahun, bulan, id);


--
-- Name: data_mutu_harian_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_mutu_harian_unit_idx ON public.data_mutu_harian USING btree (unit_kerja, id_indikator, tahun, bulan);


--
-- Name: data_pdsa_profil_periode_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_pdsa_profil_periode_idx ON public.data_pdsa USING btree (id_profil, periode_tahun, periode_bulan);


--
-- Name: data_pdsa_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_pdsa_unit_idx ON public.data_pdsa USING btree (unit_kerja);


--
-- Name: data_risiko_status_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_risiko_status_idx ON public.data_risiko USING btree (status, unit_kerja);


--
-- Name: data_risiko_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_risiko_unit_idx ON public.data_risiko USING btree (unit_kerja, tahun);


--
-- Name: data_survey_budaya_periode_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_survey_budaya_periode_idx ON public.data_survey_budaya USING btree (id_periode);


--
-- Name: data_validasi_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX data_validasi_unit_idx ON public.data_validasi USING btree (unit_kerja, tahun);


--
-- Name: inm_pembanding_periode_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX inm_pembanding_periode_idx ON public.inm_pembanding USING btree (tahun, bulan);


--
-- Name: insiden_tindak_lanjut_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX insiden_tindak_lanjut_idx ON public.insiden_tindak_lanjut USING btree (id_insiden);


--
-- Name: kunci_periode_mutu_uidx; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX kunci_periode_mutu_uidx ON public.kunci_periode_mutu USING btree (tahun, bulan, COALESCE(unit_kerja, '*'::text));


--
-- Name: laporan_periodik_riwayat_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX laporan_periodik_riwayat_idx ON public.laporan_periodik_riwayat USING btree (id_laporan, dicatat_pada);


--
-- Name: laporan_tindak_lanjut_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX laporan_tindak_lanjut_idx ON public.laporan_tindak_lanjut USING btree (id_laporan);


--
-- Name: master_indikator_versi_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX master_indikator_versi_idx ON public.master_indikator_versi USING btree (id_indikator, berlaku_mulai);


--
-- Name: notifikasi_log_ref_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX notifikasi_log_ref_idx ON public.notifikasi_log USING btree (kejadian, ref, saluran) WHERE (status = 'terkirim'::text);


--
-- Name: notifikasi_log_waktu_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX notifikasi_log_waktu_idx ON public.notifikasi_log USING btree (waktu DESC);


--
-- Name: profiles_role_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX profiles_role_idx ON public.profiles USING btree (role);


--
-- Name: risiko_review_risiko_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX risiko_review_risiko_idx ON public.risiko_review USING btree (id_risiko, tanggal);


--
-- Name: risiko_tindakan_risiko_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX risiko_tindakan_risiko_idx ON public.risiko_tindakan USING btree (id_risiko);


--
-- Name: supervisi_hasil_sesi_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_hasil_sesi_idx ON public.supervisi_hasil USING btree (id_sesi, urut);


--
-- Name: supervisi_hasil_tindakan_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_hasil_tindakan_idx ON public.supervisi_hasil USING btree (id_tindakan);


--
-- Name: supervisi_pmkp_butir_urut_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_pmkp_butir_urut_idx ON public.supervisi_pmkp_butir USING btree (urut);


--
-- Name: supervisi_pmkp_hasil_butir_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_pmkp_hasil_butir_idx ON public.supervisi_pmkp_hasil USING btree (id_butir);


--
-- Name: supervisi_pmkp_hasil_sesi_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_pmkp_hasil_sesi_idx ON public.supervisi_pmkp_hasil USING btree (id_sesi, urut);


--
-- Name: supervisi_pmkp_sesi_tanggal_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_pmkp_sesi_tanggal_idx ON public.supervisi_pmkp_sesi USING btree (tanggal DESC);


--
-- Name: supervisi_pmkp_sesi_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_pmkp_sesi_unit_idx ON public.supervisi_pmkp_sesi USING btree (unit_kerja, status);


--
-- Name: supervisi_sesi_tanggal_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_sesi_tanggal_idx ON public.supervisi_sesi USING btree (tanggal DESC);


--
-- Name: supervisi_sesi_unit_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX supervisi_sesi_unit_idx ON public.supervisi_sesi USING btree (unit_kerja, status);


--
-- Name: survei_budaya_periode_satu_dibuka; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX survei_budaya_periode_satu_dibuka ON public.survei_budaya_periode USING btree ((true)) WHERE (status = 'dibuka'::text);


--
-- Name: validasi_sampel_sesi_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX validasi_sampel_sesi_idx ON public.validasi_sampel USING btree (sesi_id);


--
-- Name: validasi_sesi_draft_uidx; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX validasi_sesi_draft_uidx ON public.validasi_sesi USING btree (id_indikator, unit_kerja, tahun, bulan) WHERE (status = 'draft'::text);


--
-- Name: validasi_sesi_periode_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX validasi_sesi_periode_idx ON public.validasi_sesi USING btree (tahun, bulan, unit_kerja);


--
-- Name: audit_log akses_kolom_ikut_ganti_nama_unit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER akses_kolom_ikut_ganti_nama_unit AFTER INSERT ON public.audit_log FOR EACH ROW WHEN ((new.aksi = 'GANTI_NAMA_UNIT'::text)) EXECUTE FUNCTION public.akses_kolom_ikut_ganti_nama_unit();


--
-- Name: arsip_capaian_mutu audit_arsip_capaian_mutu; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_arsip_capaian_mutu AFTER INSERT OR DELETE OR UPDATE ON public.arsip_capaian_mutu FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: data_fmea audit_data_fmea; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_data_fmea AFTER INSERT OR DELETE OR UPDATE ON public.data_fmea FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_proyek');


--
-- Name: data_insiden audit_data_insiden; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_data_insiden AFTER INSERT OR DELETE OR UPDATE ON public.data_insiden FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_insiden');


--
-- Name: data_mutu_harian audit_data_mutu_harian; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_data_mutu_harian AFTER INSERT OR DELETE OR UPDATE ON public.data_mutu_harian FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: data_pdsa audit_data_pdsa; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_data_pdsa AFTER INSERT OR DELETE OR UPDATE ON public.data_pdsa FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_pdsa');


--
-- Name: data_risiko audit_data_risiko; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_data_risiko AFTER INSERT OR DELETE OR UPDATE ON public.data_risiko FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_risiko');


--
-- Name: data_validasi audit_data_validasi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_data_validasi AFTER INSERT OR DELETE OR UPDATE ON public.data_validasi FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_validasi');


--
-- Name: insiden_tindak_lanjut audit_insiden_tindak_lanjut; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_insiden_tindak_lanjut AFTER INSERT OR DELETE OR UPDATE ON public.insiden_tindak_lanjut FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: kunci_periode_mutu audit_kunci_periode_mutu; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_kunci_periode_mutu AFTER INSERT OR DELETE OR UPDATE ON public.kunci_periode_mutu FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: laporan_periodik audit_laporan_periodik; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_laporan_periodik AFTER INSERT OR DELETE ON public.laporan_periodik FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: laporan_tindak_lanjut audit_laporan_tindak_lanjut; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_laporan_tindak_lanjut AFTER INSERT OR DELETE OR UPDATE ON public.laporan_tindak_lanjut FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: laporan_umpan_balik_unit audit_laporan_umpan_balik_unit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_laporan_umpan_balik_unit AFTER INSERT OR DELETE OR UPDATE ON public.laporan_umpan_balik_unit FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: master_indikator audit_master_indikator; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_master_indikator AFTER INSERT OR DELETE OR UPDATE ON public.master_indikator FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_indikator');


--
-- Name: master_indikator_versi audit_master_indikator_versi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_master_indikator_versi AFTER INSERT OR DELETE OR UPDATE ON public.master_indikator_versi FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: master_unit audit_master_unit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_master_unit AFTER INSERT OR DELETE OR UPDATE ON public.master_unit FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: pengaturan_institusi audit_pengaturan_institusi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_pengaturan_institusi AFTER UPDATE ON public.pengaturan_institusi FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: pengaturan_notifikasi audit_pengaturan_notifikasi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_pengaturan_notifikasi AFTER UPDATE ON public.pengaturan_notifikasi FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: profil_risiko_item audit_profil_risiko_item; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_profil_risiko_item AFTER INSERT OR DELETE OR UPDATE ON public.profil_risiko_item FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: profil_risiko_sk audit_profil_risiko_sk; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_profil_risiko_sk AFTER INSERT OR DELETE OR UPDATE ON public.profil_risiko_sk FOR EACH ROW EXECUTE FUNCTION public.audit_catat('tahun');


--
-- Name: profiles audit_profiles; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_profiles AFTER INSERT OR DELETE OR UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: risiko_review audit_risiko_review; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_risiko_review AFTER INSERT OR DELETE OR UPDATE ON public.risiko_review FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: risiko_tindakan audit_risiko_tindakan; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_risiko_tindakan AFTER INSERT OR DELETE OR UPDATE ON public.risiko_tindakan FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: role_permissions audit_role_permissions; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_role_permissions AFTER INSERT OR DELETE OR UPDATE ON public.role_permissions FOR EACH ROW EXECUTE FUNCTION public.audit_catat('role');


--
-- Name: rs_pembanding audit_rs_pembanding; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_rs_pembanding AFTER INSERT OR DELETE OR UPDATE ON public.rs_pembanding FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: setup_formulir audit_setup_formulir; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_setup_formulir AFTER INSERT OR DELETE OR UPDATE ON public.setup_formulir FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_form');


--
-- Name: laporan_periodik audit_status_laporan_periodik; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_status_laporan_periodik AFTER UPDATE ON public.laporan_periodik FOR EACH ROW WHEN ((old.status IS DISTINCT FROM new.status)) EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: supervisi_pmkp_butir audit_supervisi_pmkp_butir; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_supervisi_pmkp_butir AFTER INSERT OR DELETE OR UPDATE ON public.supervisi_pmkp_butir FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: supervisi_pmkp_sesi audit_supervisi_pmkp_sesi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_supervisi_pmkp_sesi AFTER INSERT OR DELETE OR UPDATE ON public.supervisi_pmkp_sesi FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: supervisi_sesi audit_supervisi_sesi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_supervisi_sesi AFTER INSERT OR DELETE OR UPDATE ON public.supervisi_sesi FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: survei_budaya_laporan audit_survei_budaya_laporan; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_survei_budaya_laporan AFTER INSERT OR DELETE OR UPDATE ON public.survei_budaya_laporan FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id_periode');


--
-- Name: survei_budaya_periode audit_survei_budaya_periode; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_survei_budaya_periode AFTER INSERT OR DELETE OR UPDATE ON public.survei_budaya_periode FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: validasi_sesi audit_validasi_sesi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_validasi_sesi AFTER INSERT OR DELETE OR UPDATE ON public.validasi_sesi FOR EACH ROW EXECUTE FUNCTION public.audit_catat('id');


--
-- Name: data_insiden buat_tindak_lanjut_insiden; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER buat_tindak_lanjut_insiden AFTER UPDATE ON public.data_insiden FOR EACH ROW EXECUTE FUNCTION public.buat_tindak_lanjut_insiden();


--
-- Name: master_indikator catat_versi_indikator; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER catat_versi_indikator BEFORE UPDATE ON public.master_indikator FOR EACH ROW EXECUTE FUNCTION public.catat_versi_indikator();


--
-- Name: master_indikator catat_versi_indikator_baru; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER catat_versi_indikator_baru AFTER INSERT ON public.master_indikator FOR EACH ROW EXECUTE FUNCTION public.catat_versi_indikator_baru();


--
-- Name: data_pdsa isi_pdsa_terstruktur; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_pdsa_terstruktur BEFORE INSERT OR UPDATE ON public.data_pdsa FOR EACH ROW EXECUTE FUNCTION public.isi_pdsa_terstruktur();


--
-- Name: pengaturan_institusi isi_pembaru_institusi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_pembaru_institusi BEFORE UPDATE ON public.pengaturan_institusi FOR EACH ROW EXECUTE FUNCTION public.isi_pembaru_institusi();


--
-- Name: survei_budaya_periode isi_pembuat_periode_survei; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_pembuat_periode_survei BEFORE INSERT ON public.survei_budaya_periode FOR EACH ROW EXECUTE FUNCTION public.isi_pembuat_periode_survei();


--
-- Name: survei_budaya_laporan isi_pengubah_laporan_survei; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_pengubah_laporan_survei BEFORE INSERT OR UPDATE ON public.survei_budaya_laporan FOR EACH ROW EXECUTE FUNCTION public.isi_pengubah_laporan_survei();


--
-- Name: pengaturan_notifikasi isi_pengubah_notifikasi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_pengubah_notifikasi BEFORE UPDATE ON public.pengaturan_notifikasi FOR EACH ROW EXECUTE FUNCTION public.isi_pengubah_notifikasi();


--
-- Name: kunci_periode_mutu isi_pengunci_periode; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_pengunci_periode BEFORE INSERT ON public.kunci_periode_mutu FOR EACH ROW EXECUTE FUNCTION public.isi_pengunci_periode();


--
-- Name: risiko_review isi_review_risiko; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_review_risiko BEFORE INSERT ON public.risiko_review FOR EACH ROW EXECUTE FUNCTION public.isi_review_risiko();


--
-- Name: laporan_tindak_lanjut isi_tindak_lanjut_laporan; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER isi_tindak_lanjut_laporan BEFORE INSERT OR UPDATE ON public.laporan_tindak_lanjut FOR EACH ROW EXECUTE FUNCTION public.isi_tindak_lanjut_laporan();


--
-- Name: profiles jaga_admin_profiles; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_admin_profiles AFTER DELETE OR UPDATE ON public.profiles FOR EACH STATEMENT EXECUTE FUNCTION public.jaga_minimal_satu_admin();


--
-- Name: role_permissions jaga_admin_role_permissions; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_admin_role_permissions AFTER DELETE OR UPDATE ON public.role_permissions FOR EACH STATEMENT EXECUTE FUNCTION public.jaga_minimal_satu_admin();


--
-- Name: data_insiden jaga_alur_insiden; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_alur_insiden BEFORE INSERT OR UPDATE ON public.data_insiden FOR EACH ROW EXECUTE FUNCTION public.jaga_alur_insiden();


--
-- Name: data_risiko jaga_alur_risiko; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_alur_risiko BEFORE INSERT OR DELETE OR UPDATE ON public.data_risiko FOR EACH ROW EXECUTE FUNCTION public.jaga_alur_risiko();


--
-- Name: data_insiden jaga_grading_insiden; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_grading_insiden BEFORE INSERT OR UPDATE OF jenis_insiden, skor_dampak, skor_probabilitas, grading_risiko ON public.data_insiden FOR EACH ROW EXECUTE FUNCTION public.jaga_grading_insiden();


--
-- Name: laporan_periodik jaga_hapus_laporan; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_hapus_laporan BEFORE DELETE ON public.laporan_periodik FOR EACH ROW EXECUTE FUNCTION public.jaga_hapus_laporan();


--
-- Name: data_mutu_harian jaga_kunci_periode; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_kunci_periode BEFORE INSERT OR DELETE OR UPDATE ON public.data_mutu_harian FOR EACH ROW EXECUTE FUNCTION public.jaga_kunci_periode();


--
-- Name: laporan_periodik jaga_laporan_periodik; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_laporan_periodik BEFORE INSERT OR UPDATE ON public.laporan_periodik FOR EACH ROW EXECUTE FUNCTION public.jaga_laporan_periodik();


--
-- Name: profil_risiko_item jaga_profil_risiko; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_profil_risiko BEFORE INSERT ON public.profil_risiko_item FOR EACH ROW EXECUTE FUNCTION public.jaga_profil_risiko();


--
-- Name: supervisi_hasil jaga_supervisi_hasil; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_supervisi_hasil BEFORE INSERT OR DELETE OR UPDATE ON public.supervisi_hasil FOR EACH ROW EXECUTE FUNCTION public.jaga_supervisi_hasil();


--
-- Name: supervisi_pmkp_butir jaga_supervisi_pmkp_butir; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_supervisi_pmkp_butir BEFORE INSERT OR UPDATE ON public.supervisi_pmkp_butir FOR EACH ROW EXECUTE FUNCTION public.jaga_supervisi_pmkp_butir();


--
-- Name: supervisi_pmkp_hasil jaga_supervisi_pmkp_hasil; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_supervisi_pmkp_hasil BEFORE INSERT OR DELETE OR UPDATE ON public.supervisi_pmkp_hasil FOR EACH ROW EXECUTE FUNCTION public.jaga_supervisi_pmkp_hasil();


--
-- Name: supervisi_pmkp_sesi jaga_supervisi_pmkp_sesi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_supervisi_pmkp_sesi BEFORE INSERT OR DELETE OR UPDATE ON public.supervisi_pmkp_sesi FOR EACH ROW EXECUTE FUNCTION public.jaga_supervisi_pmkp_sesi();


--
-- Name: supervisi_sesi jaga_supervisi_sesi; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_supervisi_sesi BEFORE INSERT OR DELETE OR UPDATE ON public.supervisi_sesi FOR EACH ROW EXECUTE FUNCTION public.jaga_supervisi_sesi();


--
-- Name: insiden_tindak_lanjut jaga_tindak_lanjut_insiden; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_tindak_lanjut_insiden BEFORE INSERT OR UPDATE ON public.insiden_tindak_lanjut FOR EACH ROW EXECUTE FUNCTION public.jaga_tindak_lanjut_insiden();


--
-- Name: risiko_tindakan jaga_tindakan_risiko; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_tindakan_risiko BEFORE INSERT OR UPDATE ON public.risiko_tindakan FOR EACH ROW EXECUTE FUNCTION public.jaga_tindakan_risiko();


--
-- Name: laporan_umpan_balik_unit jaga_umpan_balik_unit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_umpan_balik_unit BEFORE INSERT OR DELETE OR UPDATE ON public.laporan_umpan_balik_unit FOR EACH ROW EXECUTE FUNCTION public.jaga_umpan_balik_unit();


--
-- Name: validasi_sampel jaga_validasi_selesai; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_validasi_selesai BEFORE INSERT OR DELETE OR UPDATE ON public.validasi_sampel FOR EACH ROW EXECUTE FUNCTION public.jaga_validasi_selesai();


--
-- Name: validasi_sesi jaga_validasi_selesai; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER jaga_validasi_selesai BEFORE DELETE OR UPDATE ON public.validasi_sesi FOR EACH ROW EXECUTE FUNCTION public.jaga_validasi_selesai();


--
-- Name: data_insiden notif_insiden_baru; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER notif_insiden_baru AFTER INSERT ON public.data_insiden FOR EACH ROW EXECUTE FUNCTION public.notif_insiden_baru();


--
-- Name: data_risiko notif_risiko_diajukan; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER notif_risiko_diajukan AFTER INSERT OR UPDATE OF status ON public.data_risiko FOR EACH ROW EXECUTE FUNCTION public.notif_risiko_diajukan();


--
-- Name: profil_risiko_item sinkron_tanda_profil; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER sinkron_tanda_profil AFTER INSERT OR DELETE ON public.profil_risiko_item FOR EACH ROW EXECUTE FUNCTION public.sinkron_tanda_profil();


--
-- Name: profil_risiko_sk terapkan_sk_profil; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER terapkan_sk_profil AFTER INSERT OR DELETE OR UPDATE ON public.profil_risiko_sk FOR EACH ROW EXECUTE FUNCTION public.terapkan_sk_profil();


--
-- Name: risiko_review teruskan_review_risiko; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER teruskan_review_risiko AFTER INSERT ON public.risiko_review FOR EACH ROW EXECUTE FUNCTION public.teruskan_review_risiko();


--
-- Name: insiden_tindak_lanjut tutup_insiden_otomatis; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER tutup_insiden_otomatis AFTER INSERT OR UPDATE ON public.insiden_tindak_lanjut FOR EACH ROW EXECUTE FUNCTION public.tutup_insiden_otomatis();


--
-- Name: data_pdsa data_pdsa_id_profil_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_pdsa
    ADD CONSTRAINT data_pdsa_id_profil_fkey FOREIGN KEY (id_profil) REFERENCES public.master_indikator(id_indikator) ON DELETE SET NULL;


--
-- Name: data_survey_budaya data_survey_budaya_id_periode_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.data_survey_budaya
    ADD CONSTRAINT data_survey_budaya_id_periode_fkey FOREIGN KEY (id_periode) REFERENCES public.survei_budaya_periode(id) ON DELETE RESTRICT;


--
-- Name: inm_pembanding inm_pembanding_id_rs_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.inm_pembanding
    ADD CONSTRAINT inm_pembanding_id_rs_fkey FOREIGN KEY (id_rs) REFERENCES public.rs_pembanding(id) ON DELETE CASCADE;


--
-- Name: insiden_tindak_lanjut insiden_tindak_lanjut_id_insiden_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insiden_tindak_lanjut
    ADD CONSTRAINT insiden_tindak_lanjut_id_insiden_fkey FOREIGN KEY (id_insiden) REFERENCES public.data_insiden(id_insiden) ON DELETE CASCADE;


--
-- Name: laporan_periodik_riwayat laporan_periodik_riwayat_id_laporan_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_periodik_riwayat
    ADD CONSTRAINT laporan_periodik_riwayat_id_laporan_fkey FOREIGN KEY (id_laporan) REFERENCES public.laporan_periodik(id) ON DELETE CASCADE;


--
-- Name: laporan_tindak_lanjut laporan_tindak_lanjut_id_laporan_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_tindak_lanjut
    ADD CONSTRAINT laporan_tindak_lanjut_id_laporan_fkey FOREIGN KEY (id_laporan) REFERENCES public.laporan_periodik(id) ON DELETE CASCADE;


--
-- Name: laporan_umpan_balik_unit laporan_umpan_balik_unit_id_laporan_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.laporan_umpan_balik_unit
    ADD CONSTRAINT laporan_umpan_balik_unit_id_laporan_fkey FOREIGN KEY (id_laporan) REFERENCES public.laporan_periodik(id) ON DELETE CASCADE;


--
-- Name: master_indikator_versi master_indikator_versi_id_indikator_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.master_indikator_versi
    ADD CONSTRAINT master_indikator_versi_id_indikator_fkey FOREIGN KEY (id_indikator) REFERENCES public.master_indikator(id_indikator) ON DELETE CASCADE;


--
-- Name: profil_risiko_item profil_risiko_item_id_risiko_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profil_risiko_item
    ADD CONSTRAINT profil_risiko_item_id_risiko_fkey FOREIGN KEY (id_risiko) REFERENCES public.data_risiko(id_risiko) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: profiles profiles_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: risiko_review risiko_review_id_risiko_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.risiko_review
    ADD CONSTRAINT risiko_review_id_risiko_fkey FOREIGN KEY (id_risiko) REFERENCES public.data_risiko(id_risiko) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: risiko_tindakan risiko_tindakan_id_risiko_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.risiko_tindakan
    ADD CONSTRAINT risiko_tindakan_id_risiko_fkey FOREIGN KEY (id_risiko) REFERENCES public.data_risiko(id_risiko) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: supervisi_hasil supervisi_hasil_id_sesi_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_hasil
    ADD CONSTRAINT supervisi_hasil_id_sesi_fkey FOREIGN KEY (id_sesi) REFERENCES public.supervisi_sesi(id) ON DELETE CASCADE;


--
-- Name: supervisi_pmkp_hasil supervisi_pmkp_hasil_id_butir_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_pmkp_hasil
    ADD CONSTRAINT supervisi_pmkp_hasil_id_butir_fkey FOREIGN KEY (id_butir) REFERENCES public.supervisi_pmkp_butir(id) ON DELETE SET NULL;


--
-- Name: supervisi_pmkp_hasil supervisi_pmkp_hasil_id_sesi_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supervisi_pmkp_hasil
    ADD CONSTRAINT supervisi_pmkp_hasil_id_sesi_fkey FOREIGN KEY (id_sesi) REFERENCES public.supervisi_pmkp_sesi(id) ON DELETE CASCADE;


--
-- Name: survei_budaya_laporan survei_budaya_laporan_id_periode_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.survei_budaya_laporan
    ADD CONSTRAINT survei_budaya_laporan_id_periode_fkey FOREIGN KEY (id_periode) REFERENCES public.survei_budaya_periode(id) ON DELETE CASCADE;


--
-- Name: survei_budaya_staf survei_budaya_staf_id_periode_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.survei_budaya_staf
    ADD CONSTRAINT survei_budaya_staf_id_periode_fkey FOREIGN KEY (id_periode) REFERENCES public.survei_budaya_periode(id) ON DELETE CASCADE;


--
-- Name: validasi_sampel validasi_sampel_sesi_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.validasi_sampel
    ADD CONSTRAINT validasi_sampel_sesi_id_fkey FOREIGN KEY (sesi_id) REFERENCES public.validasi_sesi(id) ON DELETE CASCADE;


--
-- Name: validasi_sesi validasi_sesi_ulang_dari_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.validasi_sesi
    ADD CONSTRAINT validasi_sesi_ulang_dari_fkey FOREIGN KEY (ulang_dari) REFERENCES public.validasi_sesi(id) ON DELETE SET NULL;


--
-- Name: arsip_capaian_mutu; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.arsip_capaian_mutu ENABLE ROW LEVEL SECURITY;

--
-- Name: arsip_capaian_mutu arsip_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY arsip_select ON public.arsip_capaian_mutu FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (( SELECT public.mutu_role() AS mutu_role) = 'Admin PPI'::text) OR (unit_pelaksana = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: arsip_capaian_mutu arsip_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY arsip_tulis_admin ON public.arsip_capaian_mutu TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: audit_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;

--
-- Name: audit_log audit_log_select_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY audit_log_select_admin ON public.audit_log FOR SELECT TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: batas_kiriman; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.batas_kiriman ENABLE ROW LEVEL SECURITY;

--
-- Name: data_fmea; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_fmea ENABLE ROW LEVEL SECURITY;

--
-- Name: data_insiden; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_insiden ENABLE ROW LEVEL SECURITY;

--
-- Name: data_mutu_harian; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_mutu_harian ENABLE ROW LEVEL SECURITY;

--
-- Name: data_mutu_harian_arsip; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_mutu_harian_arsip ENABLE ROW LEVEL SECURITY;

--
-- Name: data_pdsa; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_pdsa ENABLE ROW LEVEL SECURITY;

--
-- Name: data_risiko; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_risiko ENABLE ROW LEVEL SECURITY;

--
-- Name: data_survey_budaya; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_survey_budaya ENABLE ROW LEVEL SECURITY;

--
-- Name: data_validasi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.data_validasi ENABLE ROW LEVEL SECURITY;

--
-- Name: data_fmea fmea_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY fmea_select ON public.data_fmea FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: data_fmea fmea_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY fmea_tulis_admin ON public.data_fmea TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: inm_pembanding; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.inm_pembanding ENABLE ROW LEVEL SECURITY;

--
-- Name: inm_pembanding inm_pembanding_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY inm_pembanding_admin ON public.inm_pembanding TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_insiden insiden_delete_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY insiden_delete_admin ON public.data_insiden FOR DELETE TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_insiden insiden_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY insiden_select ON public.data_insiden FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_pelapor = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: insiden_tindak_lanjut; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.insiden_tindak_lanjut ENABLE ROW LEVEL SECURITY;

--
-- Name: data_insiden insiden_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY insiden_update ON public.data_insiden FOR UPDATE TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: pengaturan_institusi institusi_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY institusi_baca ON public.pengaturan_institusi FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: pengaturan_institusi institusi_ubah; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY institusi_ubah ON public.pengaturan_institusi FOR UPDATE TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: kunci_periode_mutu; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kunci_periode_mutu ENABLE ROW LEVEL SECURITY;

--
-- Name: kunci_periode_mutu kunci_periode_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kunci_periode_select ON public.kunci_periode_mutu FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: kunci_periode_mutu kunci_periode_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kunci_periode_tulis_admin ON public.kunci_periode_mutu TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: laporan_periodik laporan_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY laporan_admin ON public.laporan_periodik TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: laporan_periodik; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.laporan_periodik ENABLE ROW LEVEL SECURITY;

--
-- Name: laporan_periodik_riwayat; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.laporan_periodik_riwayat ENABLE ROW LEVEL SECURITY;

--
-- Name: laporan_periodik_riwayat laporan_riwayat_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY laporan_riwayat_admin ON public.laporan_periodik_riwayat FOR SELECT TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: survei_budaya_laporan laporan_survei_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY laporan_survei_admin ON public.survei_budaya_laporan TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: laporan_tindak_lanjut; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.laporan_tindak_lanjut ENABLE ROW LEVEL SECURITY;

--
-- Name: laporan_tindak_lanjut laporan_tl_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY laporan_tl_admin ON public.laporan_tindak_lanjut TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: laporan_umpan_balik_unit; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.laporan_umpan_balik_unit ENABLE ROW LEVEL SECURITY;

--
-- Name: master_indikator; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.master_indikator ENABLE ROW LEVEL SECURITY;

--
-- Name: master_indikator master_indikator_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY master_indikator_select ON public.master_indikator FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: master_indikator master_indikator_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY master_indikator_tulis_admin ON public.master_indikator TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: master_indikator_versi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.master_indikator_versi ENABLE ROW LEVEL SECURITY;

--
-- Name: master_unit; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.master_unit ENABLE ROW LEVEL SECURITY;

--
-- Name: master_unit master_unit_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY master_unit_select ON public.master_unit FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: master_unit master_unit_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY master_unit_tulis_admin ON public.master_unit TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_mutu_harian_arsip mutu_harian_arsip_select_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY mutu_harian_arsip_select_admin ON public.data_mutu_harian_arsip FOR SELECT TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_mutu_harian mutu_harian_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY mutu_harian_delete ON public.data_mutu_harian FOR DELETE TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: data_mutu_harian mutu_harian_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY mutu_harian_insert ON public.data_mutu_harian FOR INSERT TO authenticated WITH CHECK ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: data_mutu_harian mutu_harian_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY mutu_harian_select ON public.data_mutu_harian FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (( SELECT public.mutu_role() AS mutu_role) = 'Admin PPI'::text) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: data_mutu_harian mutu_harian_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY mutu_harian_update ON public.data_mutu_harian FOR UPDATE TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))) WITH CHECK ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: notifikasi_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.notifikasi_log ENABLE ROW LEVEL SECURITY;

--
-- Name: notifikasi_log notifikasi_log_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY notifikasi_log_baca ON public.notifikasi_log FOR SELECT TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: pengaturan_notifikasi notifikasi_pengaturan_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY notifikasi_pengaturan_baca ON public.pengaturan_notifikasi FOR SELECT TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: pengaturan_notifikasi notifikasi_pengaturan_ubah; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY notifikasi_pengaturan_ubah ON public.pengaturan_notifikasi FOR UPDATE TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_pdsa pdsa_per_unit; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY pdsa_per_unit ON public.data_pdsa TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))) WITH CHECK ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: pengaturan_institusi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pengaturan_institusi ENABLE ROW LEVEL SECURITY;

--
-- Name: pengaturan_notifikasi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pengaturan_notifikasi ENABLE ROW LEVEL SECURITY;

--
-- Name: survei_budaya_periode periode_survei_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY periode_survei_baca ON public.survei_budaya_periode FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: survei_budaya_periode periode_survei_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY periode_survei_tulis ON public.survei_budaya_periode TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: profil_risiko_item profil_item_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profil_item_baca ON public.profil_risiko_item FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: profil_risiko_item profil_item_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profil_item_tulis ON public.profil_risiko_item TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: profil_risiko_item; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profil_risiko_item ENABLE ROW LEVEL SECURITY;

--
-- Name: profil_risiko_sk; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profil_risiko_sk ENABLE ROW LEVEL SECURITY;

--
-- Name: profil_risiko_sk profil_sk_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profil_sk_baca ON public.profil_risiko_sk FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: profil_risiko_sk profil_sk_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profil_sk_tulis ON public.profil_risiko_sk TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: profiles profiles_select_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profiles_select_admin ON public.profiles FOR SELECT TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: profiles profiles_select_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profiles_select_own ON public.profiles FOR SELECT USING ((auth.uid() = id));


--
-- Name: data_risiko risiko_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_baca ON public.data_risiko FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: data_risiko risiko_hapus; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_hapus ON public.data_risiko FOR DELETE TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: risiko_review; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.risiko_review ENABLE ROW LEVEL SECURITY;

--
-- Name: risiko_review risiko_review_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_review_baca ON public.risiko_review FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (EXISTS ( SELECT 1
   FROM public.data_risiko r
  WHERE ((r.id_risiko = risiko_review.id_risiko) AND (r.unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))))));


--
-- Name: risiko_review risiko_review_hapus_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_review_hapus_admin ON public.risiko_review FOR DELETE TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: risiko_review risiko_review_tambah; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_review_tambah ON public.risiko_review FOR INSERT TO authenticated WITH CHECK ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (EXISTS ( SELECT 1
   FROM public.data_risiko r
  WHERE ((r.id_risiko = risiko_review.id_risiko) AND (r.unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))))));


--
-- Name: data_risiko risiko_tambah; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_tambah ON public.data_risiko FOR INSERT TO authenticated WITH CHECK ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: risiko_tindakan; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.risiko_tindakan ENABLE ROW LEVEL SECURITY;

--
-- Name: risiko_tindakan risiko_tindakan_akses; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_tindakan_akses ON public.risiko_tindakan TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (EXISTS ( SELECT 1
   FROM public.data_risiko r
  WHERE ((r.id_risiko = risiko_tindakan.id_risiko) AND (r.unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))))))) WITH CHECK ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (EXISTS ( SELECT 1
   FROM public.data_risiko r
  WHERE ((r.id_risiko = risiko_tindakan.id_risiko) AND (r.unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))))));


--
-- Name: data_risiko risiko_ubah; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY risiko_ubah ON public.data_risiko FOR UPDATE TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))) WITH CHECK ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: role_permissions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.role_permissions ENABLE ROW LEVEL SECURITY;

--
-- Name: role_permissions role_permissions_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY role_permissions_select ON public.role_permissions FOR SELECT TO authenticated USING (true);


--
-- Name: role_permissions role_permissions_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY role_permissions_tulis_admin ON public.role_permissions TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: rs_pembanding; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.rs_pembanding ENABLE ROW LEVEL SECURITY;

--
-- Name: rs_pembanding rs_pembanding_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY rs_pembanding_admin ON public.rs_pembanding TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: setup_formulir; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.setup_formulir ENABLE ROW LEVEL SECURITY;

--
-- Name: setup_formulir setup_formulir_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY setup_formulir_select ON public.setup_formulir FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: setup_formulir setup_formulir_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY setup_formulir_tulis_admin ON public.setup_formulir TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: survei_budaya_staf staf_survei_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staf_survei_baca ON public.survei_budaya_staf FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: survei_budaya_staf staf_survei_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staf_survei_tulis ON public.survei_budaya_staf TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: supervisi_hasil; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.supervisi_hasil ENABLE ROW LEVEL SECURITY;

--
-- Name: supervisi_hasil supervisi_hasil_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_hasil_baca ON public.supervisi_hasil FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (EXISTS ( SELECT 1
   FROM public.supervisi_sesi s
  WHERE ((s.id = supervisi_hasil.id_sesi) AND (s.status = 'selesai'::text) AND (s.unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))))));


--
-- Name: supervisi_hasil supervisi_hasil_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_hasil_tulis ON public.supervisi_hasil TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: supervisi_pmkp_butir; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.supervisi_pmkp_butir ENABLE ROW LEVEL SECURITY;

--
-- Name: supervisi_pmkp_butir supervisi_pmkp_butir_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_pmkp_butir_baca ON public.supervisi_pmkp_butir FOR SELECT TO authenticated USING (true);


--
-- Name: supervisi_pmkp_butir supervisi_pmkp_butir_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_pmkp_butir_tulis ON public.supervisi_pmkp_butir TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: supervisi_pmkp_hasil; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.supervisi_pmkp_hasil ENABLE ROW LEVEL SECURITY;

--
-- Name: supervisi_pmkp_hasil supervisi_pmkp_hasil_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_pmkp_hasil_baca ON public.supervisi_pmkp_hasil FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (EXISTS ( SELECT 1
   FROM public.supervisi_pmkp_sesi s
  WHERE ((s.id = supervisi_pmkp_hasil.id_sesi) AND (s.status = 'selesai'::text) AND (s.unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))))));


--
-- Name: supervisi_pmkp_hasil supervisi_pmkp_hasil_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_pmkp_hasil_tulis ON public.supervisi_pmkp_hasil TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: supervisi_pmkp_sesi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.supervisi_pmkp_sesi ENABLE ROW LEVEL SECURITY;

--
-- Name: supervisi_pmkp_sesi supervisi_pmkp_sesi_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_pmkp_sesi_baca ON public.supervisi_pmkp_sesi FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR ((status = 'selesai'::text) AND (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))));


--
-- Name: supervisi_pmkp_sesi supervisi_pmkp_sesi_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_pmkp_sesi_tulis ON public.supervisi_pmkp_sesi TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: supervisi_sesi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.supervisi_sesi ENABLE ROW LEVEL SECURITY;

--
-- Name: supervisi_sesi supervisi_sesi_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_sesi_baca ON public.supervisi_sesi FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR ((status = 'selesai'::text) AND (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)))));


--
-- Name: supervisi_sesi supervisi_sesi_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supervisi_sesi_tulis ON public.supervisi_sesi TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: survei_budaya_laporan; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.survei_budaya_laporan ENABLE ROW LEVEL SECURITY;

--
-- Name: survei_budaya_periode; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.survei_budaya_periode ENABLE ROW LEVEL SECURITY;

--
-- Name: survei_budaya_staf; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.survei_budaya_staf ENABLE ROW LEVEL SECURITY;

--
-- Name: data_survey_budaya survey_hapus_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY survey_hapus_admin ON public.data_survey_budaya FOR DELETE TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_survey_budaya survey_select_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY survey_select_admin ON public.data_survey_budaya FOR SELECT TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: insiden_tindak_lanjut tl_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY tl_baca ON public.insiden_tindak_lanjut FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (EXISTS ( SELECT 1
   FROM public.data_insiden i
  WHERE ((i.id_insiden = insiden_tindak_lanjut.id_insiden) AND (i.unit_pelapor = ( SELECT public.mutu_unit() AS mutu_unit)))))));


--
-- Name: insiden_tindak_lanjut tl_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY tl_tulis ON public.insiden_tindak_lanjut TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: laporan_umpan_balik_unit umpan_balik_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY umpan_balik_admin ON public.laporan_umpan_balik_unit TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: laporan_umpan_balik_unit umpan_balik_unit_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY umpan_balik_unit_baca ON public.laporan_umpan_balik_unit FOR SELECT TO authenticated USING (((unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit)) AND public.laporan_sudah_disetujui(id_laporan)));


--
-- Name: validasi_sampel; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.validasi_sampel ENABLE ROW LEVEL SECURITY;

--
-- Name: validasi_sampel validasi_sampel_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY validasi_sampel_baca ON public.validasi_sampel FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: validasi_sampel validasi_sampel_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY validasi_sampel_tulis ON public.validasi_sampel TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_validasi validasi_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY validasi_select ON public.data_validasi FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: validasi_sesi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.validasi_sesi ENABLE ROW LEVEL SECURITY;

--
-- Name: validasi_sesi validasi_sesi_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY validasi_sesi_baca ON public.validasi_sesi FOR SELECT TO authenticated USING ((( SELECT public.mutu_is_admin() AS mutu_is_admin) OR (unit_kerja = ( SELECT public.mutu_unit() AS mutu_unit))));


--
-- Name: validasi_sesi validasi_sesi_tulis; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY validasi_sesi_tulis ON public.validasi_sesi TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: data_validasi validasi_tulis_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY validasi_tulis_admin ON public.data_validasi TO authenticated USING (( SELECT public.mutu_is_admin() AS mutu_is_admin)) WITH CHECK (( SELECT public.mutu_is_admin() AS mutu_is_admin));


--
-- Name: master_indikator_versi versi_baca; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY versi_baca ON public.master_indikator_versi FOR SELECT TO authenticated USING (( SELECT public.mutu_aktif() AS mutu_aktif));


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: -
--

GRANT USAGE ON SCHEMA public TO postgres;
GRANT USAGE ON SCHEMA public TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO service_role;


--
-- Name: FUNCTION _cek_batas_kiriman(p_jenis text, p_maks integer, p_menit integer); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public._cek_batas_kiriman(p_jenis text, p_maks integer, p_menit integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public._cek_batas_kiriman(p_jenis text, p_maks integer, p_menit integer) TO service_role;


--
-- Name: FUNCTION _ganti_unit_di_akses_kolom(p_lama text, p_baru text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public._ganti_unit_di_akses_kolom(p_lama text, p_baru text) FROM PUBLIC;
GRANT ALL ON FUNCTION public._ganti_unit_di_akses_kolom(p_lama text, p_baru text) TO service_role;


--
-- Name: FUNCTION _mutu_hitung(p_ind jsonb, p_tahun integer, p_bulan integer[], p_unit text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public._mutu_hitung(p_ind jsonb, p_tahun integer, p_bulan integer[], p_unit text) FROM PUBLIC;
GRANT ALL ON FUNCTION public._mutu_hitung(p_ind jsonb, p_tahun integer, p_bulan integer[], p_unit text) TO authenticated;
GRANT ALL ON FUNCTION public._mutu_hitung(p_ind jsonb, p_tahun integer, p_bulan integer[], p_unit text) TO service_role;


--
-- Name: FUNCTION _mutu_kolom_unit(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public._mutu_kolom_unit() FROM PUBLIC;
GRANT ALL ON FUNCTION public._mutu_kolom_unit() TO service_role;


--
-- Name: FUNCTION _notifikasi_panggil(p jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public._notifikasi_panggil(p jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public._notifikasi_panggil(p jsonb) TO service_role;


--
-- Name: FUNCTION akses_kolom_ikut_ganti_nama_unit(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.akses_kolom_ikut_ganti_nama_unit() FROM PUBLIC;
GRANT ALL ON FUNCTION public.akses_kolom_ikut_ganti_nama_unit() TO service_role;


--
-- Name: FUNCTION audit_catat(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.audit_catat() FROM PUBLIC;
GRANT ALL ON FUNCTION public.audit_catat() TO service_role;


--
-- Name: FUNCTION buat_sesi_supervisi(p_unit text, p_tanggal date, p_jam time without time zone, p_pelaksana text, p_pendamping text, p_id_risiko text[]); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.buat_sesi_supervisi(p_unit text, p_tanggal date, p_jam time without time zone, p_pelaksana text, p_pendamping text, p_id_risiko text[]) FROM PUBLIC;
GRANT ALL ON FUNCTION public.buat_sesi_supervisi(p_unit text, p_tanggal date, p_jam time without time zone, p_pelaksana text, p_pendamping text, p_id_risiko text[]) TO authenticated;
GRANT ALL ON FUNCTION public.buat_sesi_supervisi(p_unit text, p_tanggal date, p_jam time without time zone, p_pelaksana text, p_pendamping text, p_id_risiko text[]) TO service_role;


--
-- Name: FUNCTION buat_sesi_supervisi_pmkp(p_unit text, p_tanggal date, p_jam time without time zone, p_petugas text, p_pj_unit text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.buat_sesi_supervisi_pmkp(p_unit text, p_tanggal date, p_jam time without time zone, p_petugas text, p_pj_unit text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.buat_sesi_supervisi_pmkp(p_unit text, p_tanggal date, p_jam time without time zone, p_petugas text, p_pj_unit text) TO authenticated;
GRANT ALL ON FUNCTION public.buat_sesi_supervisi_pmkp(p_unit text, p_tanggal date, p_jam time without time zone, p_petugas text, p_pj_unit text) TO service_role;


--
-- Name: FUNCTION buat_sesi_validasi(p_id_indikator uuid, p_unit text, p_tahun integer, p_bulan integer, p_margin numeric, p_kolom integer[], p_ulang_dari uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.buat_sesi_validasi(p_id_indikator uuid, p_unit text, p_tahun integer, p_bulan integer, p_margin numeric, p_kolom integer[], p_ulang_dari uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.buat_sesi_validasi(p_id_indikator uuid, p_unit text, p_tahun integer, p_bulan integer, p_margin numeric, p_kolom integer[], p_ulang_dari uuid) TO authenticated;
GRANT ALL ON FUNCTION public.buat_sesi_validasi(p_id_indikator uuid, p_unit text, p_tahun integer, p_bulan integer, p_margin numeric, p_kolom integer[], p_ulang_dari uuid) TO service_role;


--
-- Name: FUNCTION buat_tindak_lanjut_insiden(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.buat_tindak_lanjut_insiden() TO anon;
GRANT ALL ON FUNCTION public.buat_tindak_lanjut_insiden() TO authenticated;
GRANT ALL ON FUNCTION public.buat_tindak_lanjut_insiden() TO service_role;


--
-- Name: FUNCTION catat_versi_indikator(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.catat_versi_indikator() TO anon;
GRANT ALL ON FUNCTION public.catat_versi_indikator() TO authenticated;
GRANT ALL ON FUNCTION public.catat_versi_indikator() TO service_role;


--
-- Name: FUNCTION catat_versi_indikator_baru(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.catat_versi_indikator_baru() TO anon;
GRANT ALL ON FUNCTION public.catat_versi_indikator_baru() TO authenticated;
GRANT ALL ON FUNCTION public.catat_versi_indikator_baru() TO service_role;


--
-- Name: FUNCTION current_role_mutu(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.current_role_mutu() TO anon;
GRANT ALL ON FUNCTION public.current_role_mutu() TO authenticated;
GRANT ALL ON FUNCTION public.current_role_mutu() TO service_role;


--
-- Name: FUNCTION daftar_duplikat_mutu(p_tahun integer, p_id_form text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.daftar_duplikat_mutu(p_tahun integer, p_id_form text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.daftar_duplikat_mutu(p_tahun integer, p_id_form text) TO authenticated;
GRANT ALL ON FUNCTION public.daftar_duplikat_mutu(p_tahun integer, p_id_form text) TO service_role;


--
-- Name: FUNCTION daftar_unit_publik(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.daftar_unit_publik() FROM PUBLIC;
GRANT ALL ON FUNCTION public.daftar_unit_publik() TO anon;
GRANT ALL ON FUNCTION public.daftar_unit_publik() TO authenticated;
GRANT ALL ON FUNCTION public.daftar_unit_publik() TO service_role;


--
-- Name: FUNCTION daftar_unit_tak_terdaftar(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.daftar_unit_tak_terdaftar() FROM PUBLIC;
GRANT ALL ON FUNCTION public.daftar_unit_tak_terdaftar() TO authenticated;
GRANT ALL ON FUNCTION public.daftar_unit_tak_terdaftar() TO service_role;


--
-- Name: FUNCTION ganti_nama_unit(p_lama text, p_baru text, p_gabung boolean, p_uji boolean); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.ganti_nama_unit(p_lama text, p_baru text, p_gabung boolean, p_uji boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.ganti_nama_unit(p_lama text, p_baru text, p_gabung boolean, p_uji boolean) TO authenticated;
GRANT ALL ON FUNCTION public.ganti_nama_unit(p_lama text, p_baru text, p_gabung boolean, p_uji boolean) TO service_role;


--
-- Name: FUNCTION handle_new_user(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.handle_new_user() TO anon;
GRANT ALL ON FUNCTION public.handle_new_user() TO authenticated;
GRANT ALL ON FUNCTION public.handle_new_user() TO service_role;


--
-- Name: FUNCTION hitung_capaian_mutu(p_tahun integer, p_bulan integer[], p_unit text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.hitung_capaian_mutu(p_tahun integer, p_bulan integer[], p_unit text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.hitung_capaian_mutu(p_tahun integer, p_bulan integer[], p_unit text) TO authenticated;
GRANT ALL ON FUNCTION public.hitung_capaian_mutu(p_tahun integer, p_bulan integer[], p_unit text) TO service_role;


--
-- Name: FUNCTION impor_data_mutu(p_rows jsonb, p_sumber text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.impor_data_mutu(p_rows jsonb, p_sumber text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.impor_data_mutu(p_rows jsonb, p_sumber text) TO authenticated;
GRANT ALL ON FUNCTION public.impor_data_mutu(p_rows jsonb, p_sumber text) TO service_role;


--
-- Name: FUNCTION institusi_publik(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.institusi_publik() TO anon;
GRANT ALL ON FUNCTION public.institusi_publik() TO authenticated;
GRANT ALL ON FUNCTION public.institusi_publik() TO service_role;


--
-- Name: FUNCTION isi_pdsa_terstruktur(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_pdsa_terstruktur() TO anon;
GRANT ALL ON FUNCTION public.isi_pdsa_terstruktur() TO authenticated;
GRANT ALL ON FUNCTION public.isi_pdsa_terstruktur() TO service_role;


--
-- Name: FUNCTION isi_pembaru_institusi(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_pembaru_institusi() TO anon;
GRANT ALL ON FUNCTION public.isi_pembaru_institusi() TO authenticated;
GRANT ALL ON FUNCTION public.isi_pembaru_institusi() TO service_role;


--
-- Name: FUNCTION isi_pembuat_periode_survei(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_pembuat_periode_survei() TO anon;
GRANT ALL ON FUNCTION public.isi_pembuat_periode_survei() TO authenticated;
GRANT ALL ON FUNCTION public.isi_pembuat_periode_survei() TO service_role;


--
-- Name: FUNCTION isi_pengubah_laporan_survei(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_pengubah_laporan_survei() TO anon;
GRANT ALL ON FUNCTION public.isi_pengubah_laporan_survei() TO authenticated;
GRANT ALL ON FUNCTION public.isi_pengubah_laporan_survei() TO service_role;


--
-- Name: FUNCTION isi_pengubah_notifikasi(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_pengubah_notifikasi() TO anon;
GRANT ALL ON FUNCTION public.isi_pengubah_notifikasi() TO authenticated;
GRANT ALL ON FUNCTION public.isi_pengubah_notifikasi() TO service_role;


--
-- Name: FUNCTION isi_pengunci_periode(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_pengunci_periode() TO anon;
GRANT ALL ON FUNCTION public.isi_pengunci_periode() TO authenticated;
GRANT ALL ON FUNCTION public.isi_pengunci_periode() TO service_role;


--
-- Name: FUNCTION isi_review_risiko(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_review_risiko() TO anon;
GRANT ALL ON FUNCTION public.isi_review_risiko() TO authenticated;
GRANT ALL ON FUNCTION public.isi_review_risiko() TO service_role;


--
-- Name: FUNCTION isi_tindak_lanjut_laporan(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.isi_tindak_lanjut_laporan() TO anon;
GRANT ALL ON FUNCTION public.isi_tindak_lanjut_laporan() TO authenticated;
GRANT ALL ON FUNCTION public.isi_tindak_lanjut_laporan() TO service_role;


--
-- Name: FUNCTION jaga_alur_insiden(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_alur_insiden() TO anon;
GRANT ALL ON FUNCTION public.jaga_alur_insiden() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_alur_insiden() TO service_role;


--
-- Name: FUNCTION jaga_alur_risiko(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_alur_risiko() TO anon;
GRANT ALL ON FUNCTION public.jaga_alur_risiko() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_alur_risiko() TO service_role;


--
-- Name: FUNCTION jaga_grading_insiden(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_grading_insiden() TO anon;
GRANT ALL ON FUNCTION public.jaga_grading_insiden() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_grading_insiden() TO service_role;


--
-- Name: FUNCTION jaga_hapus_laporan(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_hapus_laporan() TO anon;
GRANT ALL ON FUNCTION public.jaga_hapus_laporan() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_hapus_laporan() TO service_role;


--
-- Name: FUNCTION jaga_kunci_periode(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_kunci_periode() TO anon;
GRANT ALL ON FUNCTION public.jaga_kunci_periode() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_kunci_periode() TO service_role;


--
-- Name: FUNCTION jaga_laporan_periodik(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_laporan_periodik() TO anon;
GRANT ALL ON FUNCTION public.jaga_laporan_periodik() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_laporan_periodik() TO service_role;


--
-- Name: FUNCTION jaga_minimal_satu_admin(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_minimal_satu_admin() TO anon;
GRANT ALL ON FUNCTION public.jaga_minimal_satu_admin() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_minimal_satu_admin() TO service_role;


--
-- Name: FUNCTION jaga_profil_risiko(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_profil_risiko() TO anon;
GRANT ALL ON FUNCTION public.jaga_profil_risiko() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_profil_risiko() TO service_role;


--
-- Name: FUNCTION jaga_supervisi_hasil(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_supervisi_hasil() TO anon;
GRANT ALL ON FUNCTION public.jaga_supervisi_hasil() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_supervisi_hasil() TO service_role;


--
-- Name: FUNCTION jaga_supervisi_pmkp_butir(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_butir() TO anon;
GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_butir() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_butir() TO service_role;


--
-- Name: FUNCTION jaga_supervisi_pmkp_hasil(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_hasil() TO anon;
GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_hasil() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_hasil() TO service_role;


--
-- Name: FUNCTION jaga_supervisi_pmkp_sesi(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_sesi() TO anon;
GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_sesi() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_supervisi_pmkp_sesi() TO service_role;


--
-- Name: FUNCTION jaga_supervisi_sesi(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_supervisi_sesi() TO anon;
GRANT ALL ON FUNCTION public.jaga_supervisi_sesi() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_supervisi_sesi() TO service_role;


--
-- Name: FUNCTION jaga_tindak_lanjut_insiden(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_tindak_lanjut_insiden() TO anon;
GRANT ALL ON FUNCTION public.jaga_tindak_lanjut_insiden() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_tindak_lanjut_insiden() TO service_role;


--
-- Name: FUNCTION jaga_tindakan_risiko(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_tindakan_risiko() TO anon;
GRANT ALL ON FUNCTION public.jaga_tindakan_risiko() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_tindakan_risiko() TO service_role;


--
-- Name: FUNCTION jaga_umpan_balik_unit(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_umpan_balik_unit() TO anon;
GRANT ALL ON FUNCTION public.jaga_umpan_balik_unit() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_umpan_balik_unit() TO service_role;


--
-- Name: FUNCTION jaga_validasi_selesai(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.jaga_validasi_selesai() TO anon;
GRANT ALL ON FUNCTION public.jaga_validasi_selesai() TO authenticated;
GRANT ALL ON FUNCTION public.jaga_validasi_selesai() TO service_role;


--
-- Name: FUNCTION kepatuhan_pelaporan_mutu(p_tahun integer); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.kepatuhan_pelaporan_mutu(p_tahun integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.kepatuhan_pelaporan_mutu(p_tahun integer) TO authenticated;
GRANT ALL ON FUNCTION public.kepatuhan_pelaporan_mutu(p_tahun integer) TO service_role;


--
-- Name: FUNCTION kirim_survei_budaya(p jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.kirim_survei_budaya(p jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.kirim_survei_budaya(p jsonb) TO anon;
GRANT ALL ON FUNCTION public.kirim_survei_budaya(p jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.kirim_survei_budaya(p jsonb) TO service_role;


--
-- Name: FUNCTION kolom_rumus_indikator(p_id_indikator uuid); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.kolom_rumus_indikator(p_id_indikator uuid) TO anon;
GRANT ALL ON FUNCTION public.kolom_rumus_indikator(p_id_indikator uuid) TO authenticated;
GRANT ALL ON FUNCTION public.kolom_rumus_indikator(p_id_indikator uuid) TO service_role;


--
-- Name: FUNCTION lapor_insiden(p jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.lapor_insiden(p jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.lapor_insiden(p jsonb) TO anon;
GRANT ALL ON FUNCTION public.lapor_insiden(p jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.lapor_insiden(p jsonb) TO service_role;


--
-- Name: FUNCTION laporan_sudah_disetujui(p_id uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.laporan_sudah_disetujui(p_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.laporan_sudah_disetujui(p_id uuid) TO authenticated;
GRANT ALL ON FUNCTION public.laporan_sudah_disetujui(p_id uuid) TO service_role;


--
-- Name: FUNCTION laporan_umpan_balik_saya(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.laporan_umpan_balik_saya() FROM PUBLIC;
GRANT ALL ON FUNCTION public.laporan_umpan_balik_saya() TO authenticated;
GRANT ALL ON FUNCTION public.laporan_umpan_balik_saya() TO service_role;


--
-- Name: FUNCTION mutu_aktif(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.mutu_aktif() FROM PUBLIC;
GRANT ALL ON FUNCTION public.mutu_aktif() TO authenticated;
GRANT ALL ON FUNCTION public.mutu_aktif() TO service_role;


--
-- Name: FUNCTION mutu_angka(v text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_angka(v text) TO anon;
GRANT ALL ON FUNCTION public.mutu_angka(v text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_angka(v text) TO service_role;


--
-- Name: FUNCTION mutu_baca_periode(p text, OUT tahun integer, OUT bulan integer); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_baca_periode(p text, OUT tahun integer, OUT bulan integer) TO anon;
GRANT ALL ON FUNCTION public.mutu_baca_periode(p text, OUT tahun integer, OUT bulan integer) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_baca_periode(p text, OUT tahun integer, OUT bulan integer) TO service_role;


--
-- Name: FUNCTION mutu_bagian(t jsonb); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_bagian(t jsonb) TO anon;
GRANT ALL ON FUNCTION public.mutu_bagian(t jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_bagian(t jsonb) TO service_role;


--
-- Name: FUNCTION mutu_boleh_unit(unit text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.mutu_boleh_unit(unit text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.mutu_boleh_unit(unit text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_boleh_unit(unit text) TO service_role;


--
-- Name: FUNCTION mutu_capaian(n numeric, d numeric, p_satuan text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_capaian(n numeric, d numeric, p_satuan text) TO anon;
GRANT ALL ON FUNCTION public.mutu_capaian(n numeric, d numeric, p_satuan text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_capaian(n numeric, d numeric, p_satuan text) TO service_role;


--
-- Name: FUNCTION mutu_cocok(p_nilai text, p_operator text, p_kriteria text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_cocok(p_nilai text, p_operator text, p_kriteria text) TO anon;
GRANT ALL ON FUNCTION public.mutu_cocok(p_nilai text, p_operator text, p_kriteria text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_cocok(p_nilai text, p_operator text, p_kriteria text) TO service_role;


--
-- Name: FUNCTION mutu_grading_insiden(p_jenis text, p_dampak integer, p_prob integer); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_grading_insiden(p_jenis text, p_dampak integer, p_prob integer) TO anon;
GRANT ALL ON FUNCTION public.mutu_grading_insiden(p_jenis text, p_dampak integer, p_prob integer) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_grading_insiden(p_jenis text, p_dampak integer, p_prob integer) TO service_role;


--
-- Name: FUNCTION mutu_indeks(v text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_indeks(v text) TO anon;
GRANT ALL ON FUNCTION public.mutu_indeks(v text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_indeks(v text) TO service_role;


--
-- Name: FUNCTION mutu_interval_review(p_tingkat text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_interval_review(p_tingkat text) TO anon;
GRANT ALL ON FUNCTION public.mutu_interval_review(p_tingkat text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_interval_review(p_tingkat text) TO service_role;


--
-- Name: FUNCTION mutu_is_admin(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.mutu_is_admin() FROM PUBLIC;
GRANT ALL ON FUNCTION public.mutu_is_admin() TO authenticated;
GRANT ALL ON FUNCTION public.mutu_is_admin() TO service_role;


--
-- Name: FUNCTION mutu_isi_normal(d jsonb); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_isi_normal(d jsonb) TO anon;
GRANT ALL ON FUNCTION public.mutu_isi_normal(d jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_isi_normal(d jsonb) TO service_role;


--
-- Name: FUNCTION mutu_nilai_rumus(t jsonb, d jsonb); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_nilai_rumus(t jsonb, d jsonb) TO anon;
GRANT ALL ON FUNCTION public.mutu_nilai_rumus(t jsonb, d jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_nilai_rumus(t jsonb, d jsonb) TO service_role;


--
-- Name: FUNCTION mutu_pengali(p_satuan text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_pengali(p_satuan text) TO anon;
GRANT ALL ON FUNCTION public.mutu_pengali(p_satuan text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_pengali(p_satuan text) TO service_role;


--
-- Name: FUNCTION mutu_periode_terkunci(p_unit text, p_tahun integer, p_bulan integer); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_periode_terkunci(p_unit text, p_tahun integer, p_bulan integer) TO anon;
GRANT ALL ON FUNCTION public.mutu_periode_terkunci(p_unit text, p_tahun integer, p_bulan integer) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_periode_terkunci(p_unit text, p_tahun integer, p_bulan integer) TO service_role;


--
-- Name: FUNCTION mutu_role(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.mutu_role() FROM PUBLIC;
GRANT ALL ON FUNCTION public.mutu_role() TO authenticated;
GRANT ALL ON FUNCTION public.mutu_role() TO service_role;


--
-- Name: FUNCTION mutu_syarat_ok(d jsonb, s jsonb); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_syarat_ok(d jsonb, s jsonb) TO anon;
GRANT ALL ON FUNCTION public.mutu_syarat_ok(d jsonb, s jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_syarat_ok(d jsonb, s jsonb) TO service_role;


--
-- Name: FUNCTION mutu_template(p text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_template(p text) TO anon;
GRANT ALL ON FUNCTION public.mutu_template(p text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_template(p text) TO service_role;


--
-- Name: FUNCTION mutu_tingkat_risiko(p_dampak integer, p_prob integer); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_tingkat_risiko(p_dampak integer, p_prob integer) TO anon;
GRANT ALL ON FUNCTION public.mutu_tingkat_risiko(p_dampak integer, p_prob integer) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_tingkat_risiko(p_dampak integer, p_prob integer) TO service_role;


--
-- Name: FUNCTION mutu_unit(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.mutu_unit() FROM PUBLIC;
GRANT ALL ON FUNCTION public.mutu_unit() TO authenticated;
GRANT ALL ON FUNCTION public.mutu_unit() TO service_role;


--
-- Name: FUNCTION mutu_wajib_rca(p_jenis text, p_grading text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.mutu_wajib_rca(p_jenis text, p_grading text) TO anon;
GRANT ALL ON FUNCTION public.mutu_wajib_rca(p_jenis text, p_grading text) TO authenticated;
GRANT ALL ON FUNCTION public.mutu_wajib_rca(p_jenis text, p_grading text) TO service_role;


--
-- Name: FUNCTION nilai_kolom_mutu(p_id_form text, p_kolom integer, p_tahun integer, p_batas integer); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.nilai_kolom_mutu(p_id_form text, p_kolom integer, p_tahun integer, p_batas integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.nilai_kolom_mutu(p_id_form text, p_kolom integer, p_tahun integer, p_batas integer) TO authenticated;
GRANT ALL ON FUNCTION public.nilai_kolom_mutu(p_id_form text, p_kolom integer, p_tahun integer, p_batas integer) TO service_role;


--
-- Name: FUNCTION notif_insiden_baru(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.notif_insiden_baru() TO anon;
GRANT ALL ON FUNCTION public.notif_insiden_baru() TO authenticated;
GRANT ALL ON FUNCTION public.notif_insiden_baru() TO service_role;


--
-- Name: FUNCTION notif_risiko_diajukan(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.notif_risiko_diajukan() TO anon;
GRANT ALL ON FUNCTION public.notif_risiko_diajukan() TO authenticated;
GRANT ALL ON FUNCTION public.notif_risiko_diajukan() TO service_role;


--
-- Name: FUNCTION pemakaian_unit(p_nama text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.pemakaian_unit(p_nama text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.pemakaian_unit(p_nama text) TO authenticated;
GRANT ALL ON FUNCTION public.pemakaian_unit(p_nama text) TO service_role;


--
-- Name: FUNCTION ringkasan_formulir_mutu(p_tahun integer); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.ringkasan_formulir_mutu(p_tahun integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.ringkasan_formulir_mutu(p_tahun integer) TO authenticated;
GRANT ALL ON FUNCTION public.ringkasan_formulir_mutu(p_tahun integer) TO service_role;


--
-- Name: FUNCTION rls_auto_enable(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.rls_auto_enable() TO anon;
GRANT ALL ON FUNCTION public.rls_auto_enable() TO authenticated;
GRANT ALL ON FUNCTION public.rls_auto_enable() TO service_role;


--
-- Name: FUNCTION selesaikan_sesi_validasi(p_sesi uuid, p_analisis text, p_rencana text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.selesaikan_sesi_validasi(p_sesi uuid, p_analisis text, p_rencana text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.selesaikan_sesi_validasi(p_sesi uuid, p_analisis text, p_rencana text) TO authenticated;
GRANT ALL ON FUNCTION public.selesaikan_sesi_validasi(p_sesi uuid, p_analisis text, p_rencana text) TO service_role;


--
-- Name: FUNCTION simpan_data_mutu(p_rows jsonb, p_kunci uuid, p_mode text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.simpan_data_mutu(p_rows jsonb, p_kunci uuid, p_mode text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.simpan_data_mutu(p_rows jsonb, p_kunci uuid, p_mode text) TO authenticated;
GRANT ALL ON FUNCTION public.simpan_data_mutu(p_rows jsonb, p_kunci uuid, p_mode text) TO service_role;


--
-- Name: FUNCTION simpan_sampel_validasi(p_sesi uuid, p_rows jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.simpan_sampel_validasi(p_sesi uuid, p_rows jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.simpan_sampel_validasi(p_sesi uuid, p_rows jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.simpan_sampel_validasi(p_sesi uuid, p_rows jsonb) TO service_role;


--
-- Name: FUNCTION sinkron_tanda_profil(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.sinkron_tanda_profil() TO anon;
GRANT ALL ON FUNCTION public.sinkron_tanda_profil() TO authenticated;
GRANT ALL ON FUNCTION public.sinkron_tanda_profil() TO service_role;


--
-- Name: FUNCTION survei_budaya_periode_publik(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.survei_budaya_periode_publik() FROM PUBLIC;
GRANT ALL ON FUNCTION public.survei_budaya_periode_publik() TO anon;
GRANT ALL ON FUNCTION public.survei_budaya_periode_publik() TO authenticated;
GRANT ALL ON FUNCTION public.survei_budaya_periode_publik() TO service_role;


--
-- Name: FUNCTION terapkan_sk_profil(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.terapkan_sk_profil() TO anon;
GRANT ALL ON FUNCTION public.terapkan_sk_profil() TO authenticated;
GRANT ALL ON FUNCTION public.terapkan_sk_profil() TO service_role;


--
-- Name: FUNCTION teruskan_review_risiko(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.teruskan_review_risiko() TO anon;
GRANT ALL ON FUNCTION public.teruskan_review_risiko() TO authenticated;
GRANT ALL ON FUNCTION public.teruskan_review_risiko() TO service_role;


--
-- Name: FUNCTION tutup_insiden_otomatis(); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.tutup_insiden_otomatis() TO anon;
GRANT ALL ON FUNCTION public.tutup_insiden_otomatis() TO authenticated;
GRANT ALL ON FUNCTION public.tutup_insiden_otomatis() TO service_role;


--
-- Name: FUNCTION tutup_tahun_mutu(p_tahun integer, p_jumlah_baris integer, p_ringkasan jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.tutup_tahun_mutu(p_tahun integer, p_jumlah_baris integer, p_ringkasan jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.tutup_tahun_mutu(p_tahun integer, p_jumlah_baris integer, p_ringkasan jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.tutup_tahun_mutu(p_tahun integer, p_jumlah_baris integer, p_ringkasan jsonb) TO service_role;


--
-- Name: FUNCTION ubah_data_mutu(p_rows jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.ubah_data_mutu(p_rows jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.ubah_data_mutu(p_rows jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.ubah_data_mutu(p_rows jsonb) TO service_role;


--
-- Name: FUNCTION uji_rumus_mutu(p_id_form text, p_template_n text, p_template_d text, p_satuan text, p_tahun integer, p_unit_pelaksana text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.uji_rumus_mutu(p_id_form text, p_template_n text, p_template_d text, p_satuan text, p_tahun integer, p_unit_pelaksana text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.uji_rumus_mutu(p_id_form text, p_template_n text, p_template_d text, p_satuan text, p_tahun integer, p_unit_pelaksana text) TO authenticated;
GRANT ALL ON FUNCTION public.uji_rumus_mutu(p_id_form text, p_template_n text, p_template_d text, p_satuan text, p_tahun integer, p_unit_pelaksana text) TO service_role;


--
-- Name: FUNCTION validasi_capaian_sampel(p_sesi uuid, p_versi text); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.validasi_capaian_sampel(p_sesi uuid, p_versi text) TO anon;
GRANT ALL ON FUNCTION public.validasi_capaian_sampel(p_sesi uuid, p_versi text) TO authenticated;
GRANT ALL ON FUNCTION public.validasi_capaian_sampel(p_sesi uuid, p_versi text) TO service_role;


--
-- Name: FUNCTION validasi_isi_benar(p_data jsonb, p_koreksi jsonb); Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON FUNCTION public.validasi_isi_benar(p_data jsonb, p_koreksi jsonb) TO anon;
GRANT ALL ON FUNCTION public.validasi_isi_benar(p_data jsonb, p_koreksi jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.validasi_isi_benar(p_data jsonb, p_koreksi jsonb) TO service_role;


--
-- Name: FUNCTION waktu_server(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.waktu_server() FROM PUBLIC;
GRANT ALL ON FUNCTION public.waktu_server() TO anon;
GRANT ALL ON FUNCTION public.waktu_server() TO authenticated;
GRANT ALL ON FUNCTION public.waktu_server() TO service_role;


--
-- Name: TABLE arsip_capaian_mutu; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.arsip_capaian_mutu TO anon;
GRANT ALL ON TABLE public.arsip_capaian_mutu TO authenticated;
GRANT ALL ON TABLE public.arsip_capaian_mutu TO service_role;


--
-- Name: TABLE audit_log; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.audit_log TO service_role;
GRANT SELECT ON TABLE public.audit_log TO authenticated;


--
-- Name: SEQUENCE audit_log_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.audit_log_id_seq TO service_role;


--
-- Name: TABLE batas_kiriman; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.batas_kiriman TO service_role;


--
-- Name: TABLE data_fmea; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_fmea TO anon;
GRANT ALL ON TABLE public.data_fmea TO authenticated;
GRANT ALL ON TABLE public.data_fmea TO service_role;


--
-- Name: TABLE data_insiden; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_insiden TO anon;
GRANT ALL ON TABLE public.data_insiden TO authenticated;
GRANT ALL ON TABLE public.data_insiden TO service_role;


--
-- Name: TABLE data_mutu_harian; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_mutu_harian TO anon;
GRANT ALL ON TABLE public.data_mutu_harian TO authenticated;
GRANT ALL ON TABLE public.data_mutu_harian TO service_role;


--
-- Name: TABLE data_mutu_harian_arsip; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_mutu_harian_arsip TO service_role;
GRANT SELECT ON TABLE public.data_mutu_harian_arsip TO authenticated;


--
-- Name: TABLE data_pdsa; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_pdsa TO anon;
GRANT ALL ON TABLE public.data_pdsa TO authenticated;
GRANT ALL ON TABLE public.data_pdsa TO service_role;


--
-- Name: TABLE data_risiko; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_risiko TO anon;
GRANT ALL ON TABLE public.data_risiko TO authenticated;
GRANT ALL ON TABLE public.data_risiko TO service_role;


--
-- Name: TABLE data_survey_budaya; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_survey_budaya TO anon;
GRANT ALL ON TABLE public.data_survey_budaya TO authenticated;
GRANT ALL ON TABLE public.data_survey_budaya TO service_role;


--
-- Name: TABLE data_validasi; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.data_validasi TO anon;
GRANT ALL ON TABLE public.data_validasi TO authenticated;
GRANT ALL ON TABLE public.data_validasi TO service_role;


--
-- Name: TABLE inm_pembanding; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.inm_pembanding TO authenticated;
GRANT ALL ON TABLE public.inm_pembanding TO service_role;


--
-- Name: TABLE insiden_tindak_lanjut; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.insiden_tindak_lanjut TO authenticated;
GRANT ALL ON TABLE public.insiden_tindak_lanjut TO service_role;


--
-- Name: TABLE kunci_periode_mutu; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.kunci_periode_mutu TO authenticated;
GRANT ALL ON TABLE public.kunci_periode_mutu TO service_role;


--
-- Name: TABLE laporan_periodik; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.laporan_periodik TO authenticated;
GRANT ALL ON TABLE public.laporan_periodik TO service_role;


--
-- Name: TABLE laporan_periodik_riwayat; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.laporan_periodik_riwayat TO authenticated;
GRANT ALL ON TABLE public.laporan_periodik_riwayat TO service_role;


--
-- Name: TABLE laporan_tindak_lanjut; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.laporan_tindak_lanjut TO authenticated;
GRANT ALL ON TABLE public.laporan_tindak_lanjut TO service_role;


--
-- Name: TABLE laporan_umpan_balik_unit; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.laporan_umpan_balik_unit TO authenticated;
GRANT ALL ON TABLE public.laporan_umpan_balik_unit TO service_role;


--
-- Name: TABLE master_indikator; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.master_indikator TO anon;
GRANT ALL ON TABLE public.master_indikator TO authenticated;
GRANT ALL ON TABLE public.master_indikator TO service_role;


--
-- Name: TABLE master_indikator_versi; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.master_indikator_versi TO authenticated;
GRANT ALL ON TABLE public.master_indikator_versi TO service_role;


--
-- Name: TABLE master_unit; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.master_unit TO anon;
GRANT ALL ON TABLE public.master_unit TO authenticated;
GRANT ALL ON TABLE public.master_unit TO service_role;


--
-- Name: TABLE notifikasi_log; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.notifikasi_log TO authenticated;
GRANT ALL ON TABLE public.notifikasi_log TO service_role;


--
-- Name: SEQUENCE notifikasi_log_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.notifikasi_log_id_seq TO anon;
GRANT ALL ON SEQUENCE public.notifikasi_log_id_seq TO authenticated;
GRANT ALL ON SEQUENCE public.notifikasi_log_id_seq TO service_role;


--
-- Name: TABLE pengaturan_institusi; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.pengaturan_institusi TO authenticated;
GRANT ALL ON TABLE public.pengaturan_institusi TO service_role;


--
-- Name: TABLE pengaturan_notifikasi; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.pengaturan_notifikasi TO authenticated;
GRANT ALL ON TABLE public.pengaturan_notifikasi TO service_role;


--
-- Name: TABLE profil_risiko_item; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.profil_risiko_item TO authenticated;
GRANT ALL ON TABLE public.profil_risiko_item TO service_role;


--
-- Name: TABLE profil_risiko_sk; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.profil_risiko_sk TO authenticated;
GRANT ALL ON TABLE public.profil_risiko_sk TO service_role;


--
-- Name: TABLE profiles; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.profiles TO anon;
GRANT ALL ON TABLE public.profiles TO authenticated;
GRANT ALL ON TABLE public.profiles TO service_role;


--
-- Name: TABLE risiko_review; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.risiko_review TO authenticated;
GRANT ALL ON TABLE public.risiko_review TO service_role;


--
-- Name: TABLE risiko_tindakan; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.risiko_tindakan TO authenticated;
GRANT ALL ON TABLE public.risiko_tindakan TO service_role;


--
-- Name: TABLE role_permissions; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.role_permissions TO anon;
GRANT ALL ON TABLE public.role_permissions TO authenticated;
GRANT ALL ON TABLE public.role_permissions TO service_role;


--
-- Name: SEQUENCE role_permissions_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.role_permissions_id_seq TO anon;
GRANT ALL ON SEQUENCE public.role_permissions_id_seq TO authenticated;
GRANT ALL ON SEQUENCE public.role_permissions_id_seq TO service_role;


--
-- Name: TABLE rs_pembanding; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.rs_pembanding TO authenticated;
GRANT ALL ON TABLE public.rs_pembanding TO service_role;


--
-- Name: TABLE setup_formulir; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.setup_formulir TO anon;
GRANT ALL ON TABLE public.setup_formulir TO authenticated;
GRANT ALL ON TABLE public.setup_formulir TO service_role;


--
-- Name: TABLE supervisi_hasil; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.supervisi_hasil TO authenticated;
GRANT ALL ON TABLE public.supervisi_hasil TO service_role;


--
-- Name: TABLE supervisi_pmkp_butir; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.supervisi_pmkp_butir TO authenticated;
GRANT ALL ON TABLE public.supervisi_pmkp_butir TO service_role;


--
-- Name: TABLE supervisi_pmkp_hasil; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.supervisi_pmkp_hasil TO authenticated;
GRANT ALL ON TABLE public.supervisi_pmkp_hasil TO service_role;


--
-- Name: TABLE supervisi_pmkp_sesi; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.supervisi_pmkp_sesi TO authenticated;
GRANT ALL ON TABLE public.supervisi_pmkp_sesi TO service_role;


--
-- Name: TABLE supervisi_sesi; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.supervisi_sesi TO authenticated;
GRANT ALL ON TABLE public.supervisi_sesi TO service_role;


--
-- Name: TABLE survei_budaya_laporan; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.survei_budaya_laporan TO authenticated;
GRANT ALL ON TABLE public.survei_budaya_laporan TO service_role;


--
-- Name: TABLE survei_budaya_periode; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.survei_budaya_periode TO authenticated;
GRANT ALL ON TABLE public.survei_budaya_periode TO service_role;


--
-- Name: TABLE survei_budaya_staf; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.survei_budaya_staf TO authenticated;
GRANT ALL ON TABLE public.survei_budaya_staf TO service_role;


--
-- Name: TABLE validasi_sampel; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.validasi_sampel TO authenticated;
GRANT ALL ON TABLE public.validasi_sampel TO service_role;


--
-- Name: TABLE validasi_sesi; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.validasi_sesi TO authenticated;
GRANT ALL ON TABLE public.validasi_sesi TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO service_role;


--
-- PostgreSQL database dump complete
--


