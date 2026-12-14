-- =====================================================================
-- Migrasi: Notifikasi WhatsApp (Fonnte, ke grup) & email (Gmail lewat Apps Script)
-- Tanggal : 2026-12-14
-- Syarat  : migrasi sampai 20261214090000 sudah dijalankan.
--
-- Alur: kejadian di database -> pg_net memanggil Edge Function `kirim-notifikasi`
-- (setelah transaksi COMMIT; bila transaksi batal, tidak ada yang dikirim)
-- -> Fonnte (grup WA) dan/atau Apps Script (email). Notifikasi yang gagal TIDAK
-- pernah menggagalkan penyimpanan laporan.
--
--   Kejadian                    Pemicu
--   insiden_baru                INSERT data_insiden (IKP & KPC, termasuk formulir publik)
--   risiko_diajukan             data_risiko.status berubah menjadi 'diajukan'
--   tindak_lanjut_terlambat     pg_cron tiap hari 07.00 WIB (rekap; tidak dikirim bila kosong)
--   belum_lapor                 pg_cron tanggal 5 pukul 08.00 WIB (data mutu bulan lalu)
--
-- * pengaturan_notifikasi (1 baris): saklar WA/email, ID grup WA per kelompok
--   (komite, pic), daftar email per kelompok, aturan kejadian -> kelompok,
--   URL aplikasi & URL fungsi. Hanya admin (baca & ubah).
-- * notifikasi_log: riwayat kirim (juga mencegah kiriman ganda). Hanya admin baca.
-- * Token pemanggil fungsi disimpan di Supabase Vault ('notifikasi_token'), dibuat
--   otomatis. Salin ke secret Edge Function NOTIFIKASI_TOKEN:
--     select decrypted_secret from vault.decrypted_secrets where name = 'notifikasi_token';
-- * Token Fonnte & email TIDAK di database: secret Edge Function
--   (FONNTE_TOKEN, EMAIL_APPS_SCRIPT_URL, EMAIL_APPS_SCRIPT_TOKEN).
-- * Isi pesan sengaja TANPA nama pasien, No. RM, nama pelapor, dan kronologi.
-- Aman dijalankan ulang.
-- =====================================================================

begin;

create extension if not exists pg_net;
create extension if not exists pg_cron;

-- ---------------------------------------------------------------------
-- 1. Pengaturan
-- ---------------------------------------------------------------------
create table if not exists public.pengaturan_notifikasi (
  id              int primary key default 1 check (id = 1),
  wa_aktif        boolean not null default false,
  email_aktif     boolean not null default false,
  wa_grup         jsonb not null default '{"komite": {"id": "", "nama": ""}, "pic": {"id": "", "nama": ""}}'::jsonb,
  email_penerima  jsonb not null default '{"komite": [], "pic": []}'::jsonb,
  aturan          jsonb not null default '{
      "insiden_baru":            {"wa": "komite", "email": "komite"},
      "risiko_diajukan":         {"wa": "komite", "email": "komite"},
      "tindak_lanjut_terlambat": {"wa": "komite", "email": "komite"},
      "belum_lapor":             {"wa": "pic",    "email": "pic"}
    }'::jsonb,
  url_aplikasi    text not null default 'https://muturssa.github.io/',
  url_fungsi      text not null default 'https://ewosnpbpwkwxktakpibn.supabase.co/functions/v1/kirim-notifikasi',
  diperbarui_oleh text,
  diperbarui_pada timestamptz not null default now(),
  check (jsonb_typeof(wa_grup) = 'object' and jsonb_typeof(email_penerima) = 'object' and jsonb_typeof(aturan) = 'object'),
  check (url_aplikasi ~ '^https?://' and url_fungsi ~ '^https://'),
  check (length(email_penerima::text) <= 5000)
);
insert into public.pengaturan_notifikasi (id) values (1) on conflict (id) do nothing;

create or replace function public.isi_pengubah_notifikasi()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.id := 1;
  new.diperbarui_pada := now();
  new.diperbarui_oleh := coalesce((select nama_lengkap from public.profiles where id = auth.uid()), new.diperbarui_oleh);
  return new;
end $$;
drop trigger if exists isi_pengubah_notifikasi on public.pengaturan_notifikasi;
create trigger isi_pengubah_notifikasi before update on public.pengaturan_notifikasi
  for each row execute function public.isi_pengubah_notifikasi();

alter table public.pengaturan_notifikasi enable row level security;
revoke all on public.pengaturan_notifikasi from anon;
grant select, update on public.pengaturan_notifikasi to authenticated;
drop policy if exists notifikasi_pengaturan_baca on public.pengaturan_notifikasi;
create policy notifikasi_pengaturan_baca on public.pengaturan_notifikasi for select to authenticated
  using ((select public.mutu_is_admin()));
drop policy if exists notifikasi_pengaturan_ubah on public.pengaturan_notifikasi;
create policy notifikasi_pengaturan_ubah on public.pengaturan_notifikasi for update to authenticated
  using ((select public.mutu_is_admin())) with check ((select public.mutu_is_admin()));

drop trigger if exists audit_pengaturan_notifikasi on public.pengaturan_notifikasi;
create trigger audit_pengaturan_notifikasi after update on public.pengaturan_notifikasi
  for each row execute function public.audit_catat('id');

-- ---------------------------------------------------------------------
-- 2. Log kiriman (ditulis Edge Function dengan kunci server)
-- ---------------------------------------------------------------------
create table if not exists public.notifikasi_log (
  id          bigserial primary key,
  waktu       timestamptz not null default now(),
  kejadian    text not null,
  ref         text,                      -- id insiden / id risiko / tanggal rekap / bulan
  saluran     text not null check (saluran in ('wa', 'email', '-')),
  tujuan      text,                      -- nama kelompok (komite / pic)
  status      text not null check (status in ('terkirim', 'gagal', 'dilewati')),
  keterangan  text,
  uji         boolean not null default false
);
create index if not exists notifikasi_log_waktu_idx on public.notifikasi_log (waktu desc);
create index if not exists notifikasi_log_ref_idx   on public.notifikasi_log (kejadian, ref, saluran) where status = 'terkirim';

alter table public.notifikasi_log enable row level security;
revoke all on public.notifikasi_log from anon;
grant select on public.notifikasi_log to authenticated;
drop policy if exists notifikasi_log_baca on public.notifikasi_log;
create policy notifikasi_log_baca on public.notifikasi_log for select to authenticated
  using ((select public.mutu_is_admin()));

-- ---------------------------------------------------------------------
-- 3. Token pemanggil (Vault) & fungsi pemanggil Edge Function
-- ---------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'notifikasi_token') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'notifikasi_token',
                                'Token pemanggil Edge Function kirim-notifikasi (salin ke secret NOTIFIKASI_TOKEN)');
  end if;
end $$;

create or replace function public._notifikasi_panggil(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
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
revoke all on function public._notifikasi_panggil(jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. Pemicu kejadian
-- ---------------------------------------------------------------------
create or replace function public.notif_insiden_baru()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._notifikasi_panggil(jsonb_build_object('kejadian', 'insiden_baru', 'id', new.id_insiden));
  return null;
end $$;
drop trigger if exists notif_insiden_baru on public.data_insiden;
create trigger notif_insiden_baru after insert on public.data_insiden
  for each row execute function public.notif_insiden_baru();

create or replace function public.notif_risiko_diajukan()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'diajukan' and (tg_op = 'INSERT' or old.status is distinct from 'diajukan') then
    perform public._notifikasi_panggil(jsonb_build_object('kejadian', 'risiko_diajukan', 'id', new.id_risiko));
  end if;
  return null;
end $$;
drop trigger if exists notif_risiko_diajukan on public.data_risiko;
create trigger notif_risiko_diajukan after insert or update of status on public.data_risiko
  for each row execute function public.notif_risiko_diajukan();

-- ---------------------------------------------------------------------
-- 5. Jadwal (pg_cron memakai UTC: 00.00 UTC = 07.00 WIB)
-- ---------------------------------------------------------------------
select cron.schedule('notifikasi-tindak-lanjut-terlambat', '0 0 * * *',
  $c$select public._notifikasi_panggil('{"kejadian": "tindak_lanjut_terlambat"}'::jsonb)$c$);
select cron.schedule('notifikasi-belum-lapor', '0 1 5 * *',
  $c$select public._notifikasi_panggil('{"kejadian": "belum_lapor"}'::jsonb)$c$);

-- ---------------------------------------------------------------------
-- 6. Halaman Pengaturan Notifikasi untuk role administrator
-- ---------------------------------------------------------------------
update public.role_permissions
   set allowed_pages = concat_ws(',', nullif(allowed_pages, ''), 'pengaturan_notifikasi.html')
 where is_admin
   and coalesce(allowed_pages, '') not like '%pengaturan_notifikasi.html%';

commit;

-- Periksa:
--   select decrypted_secret from vault.decrypted_secrets where name = 'notifikasi_token';  -> salin ke NOTIFIKASI_TOKEN
--   select jobname, schedule from cron.job where jobname like 'notifikasi-%';
--   select * from net._http_response order by created desc limit 5;   -- jawaban Edge Function terakhir
