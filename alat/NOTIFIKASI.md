# Notifikasi WhatsApp & Email SIM-PMKP

| Kejadian | Kapan | WA (bawaan) | Email (bawaan) |
|---|---|---|---|
| IKP / KPC baru | saat laporan masuk (termasuk formulir tanpa login) | grup Komite | penerima Komite |
| Risiko diajukan unit | saat unit mengajukan | grup Komite | penerima Komite |
| Tindak lanjut insiden lewat tenggat | tiap hari 07.00 WIB, hanya bila ada | grup Komite | penerima Komite |
| Unit belum lapor data mutu bulan lalu | tanggal 5, 08.00 WIB | grup PIC data mutu | penerima PIC |

Tujuan tiap kejadian bisa diubah di **Setup Sistem → Pengaturan Notifikasi**. Isi pesan **tidak** memuat nama pasien, No. RM, nama pelapor, maupun kronologi.

Alur: database → (pg_net) Edge Function `kirim-notifikasi` → Fonnte (grup WA) dan Apps Script (email Gmail). Notifikasi yang gagal tidak pernah menggagalkan penyimpanan laporan; kegagalan tercatat di Riwayat kiriman.

## Pemasangan (sekali)

### 1. Jalankan migrasi
SQL Editor → jalankan `supabase/migrations/20261214150000_notifikasi.sql`.
Bila muncul galat tentang `pg_net`/`pg_cron`: Database → Extensions → aktifkan **pg_net** dan **pg_cron**, lalu jalankan ulang.
Setelah itu salin token sistem:
```sql
select decrypted_secret from vault.decrypted_secrets where name = 'notifikasi_token';
```
Lalu jalankan workflow GitHub **Perbarui skema database** dan `git pull`.

### 2. Fonnte (WhatsApp)
1. Pakai **nomor khusus** (bukan nomor pribadi): layanan tidak resmi, ada risiko nomor diblokir WhatsApp.
2. Masukkan nomor itu ke **grup Komite Mutu** dan **grup PIC data mutu**.
3. Dashboard Fonnte → perangkat → salin **Token**.
4. Paket Free: ada watermark, kuota 1.000 pesan/bulan, dan ada tanggal kedaluwarsa (cek dashboard menjelang tanggalnya; jangan hapus/buat ulang perangkat).

### 3. Apps Script pengirim email
Ikuti petunjuk di kepala `alat/apps_script_kirim_email.gs` (proyek baru, Script property `TOKEN`, Run `cobaKirim`, Deploy sebagai Web app: Execute as **Me**, Who has access **Anyone**). Simpan URL `/exec` dan TOKEN.

### 4. Edge Function `kirim-notifikasi`
**Lewat Dashboard (tanpa instal apa pun):** Edge Functions → **Deploy a new function** → **Via Editor** → nama `kirim-notifikasi` → tempel isi `supabase/functions/kirim-notifikasi/index.ts` → Deploy.
Lalu buka fungsi itu → tab detail/Settings → **matikan "Verify JWT"** (database memanggil tanpa JWT; keamanan dijaga token & pemeriksaan admin di dalam fungsi).

*(Atau CLI: `npx supabase functions deploy kirim-notifikasi --no-verify-jwt --use-api`)*

Edge Functions → **Secrets** → tambahkan:

| Nama | Nilai |
|---|---|
| `NOTIFIKASI_TOKEN` | hasil query langkah 1 |
| `FONNTE_TOKEN` | token perangkat Fonnte |
| `EMAIL_APPS_SCRIPT_URL` | URL `/exec` Apps Script |
| `EMAIL_APPS_SCRIPT_TOKEN` | TOKEN Apps Script |
| `ASAL_DIIZINKAN` *(opsional)* | asal browser yang boleh memanggil; bawaan `https://muturssa.github.io,http://127.0.0.1:5500,http://localhost:5500` |

### 5. Atur di aplikasi
Setup Sistem → **Pengaturan Notifikasi**:
1. Kartu **Status pemasangan**: semua ✓, perangkat Fonnte `connect`.
2. **Daftar grup** → pilih grup untuk Komite dan PIC. Bila grup belum muncul, **Perbarui daftar grup dari WhatsApp** (sekali saja; terlalu sering dapat membuat nomor diblokir).
3. Isi email penerima → **Simpan** → tombol **Tes** WA & email tiap kelompok.
4. Nyalakan saklar **WhatsApp** dan/atau **Email** → **Simpan**.
5. Coba **Pratinjau** untuk rekap tindak lanjut dan belum lapor.

## Pemeliharaan & masalah
- **Riwayat kiriman** di halaman yang sama: status terkirim / gagal / dilewati + alasan.
- Perangkat Fonnte `disconnect` → dashboard Fonnte, pindai ulang QR.
- Pesan WA tidak sampai padahal "terkirim": paket Free Fonnte memfilter sebagian isi pesan; cek dashboard Fonnte.
- Email gagal "Kuota email harian habis": akun Gmail biasa maks. 100 penerima/hari.
- Tidak ada notifikasi sama sekali: SQL Editor → `select * from net._http_response order by created desc limit 5;` (jawaban Edge Function terakhir) dan `select jobname, schedule from cron.job;`.
- Ganti token Fonnte/Apps Script: cukup ubah Secret; tidak perlu deploy ulang.
- Laporan hasil impor data lama (dilaporkan > 3 hari lalu) sengaja tidak dikirim.
