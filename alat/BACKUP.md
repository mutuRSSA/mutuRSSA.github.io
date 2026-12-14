# Backup & Pemulihan Database SIM-PMKP

Supabase free tier **tidak** membuat backup otomatis. Prosedur ini mengisi kekosongan itu.

| Bagian | Apa | Di mana | Kapan |
|---|---|---|---|
| Data (semua baris semua tabel `public`) | folder `backup_YYYY-MM-DD` | Google Drive RS | otomatis: bulanan (bawaan) / mingguan / harian |
| Skema (struktur tabel, fungsi, trigger, RLS) | `supabase/skema_lengkap.sql` | repo | tombol GitHub Actions, tiap selesai migrasi baru |
| Foto KPC | file `KPC_*.jpg` | folder foto KPC di Google Drive | sudah di Drive |
| Akun login (email & password) | — | **tidak ikut** | lihat "Batasan" |

> Repo ini situs GitHub Pages (publik). **Jangan** taruh file backup, kunci `sb_secret_`, atau password database di repo. `.gitignore` sudah menolak folder `backup_*/`.

## 1. Backup data otomatis (sekali pasang)
Ikuti petunjuk di kepala berkas `alat/apps_script_backup_database.gs`. Ringkasnya:
1. Proyek Apps Script **baru** (terpisah dari skrip upload foto), tempel skrip.
2. Supabase > Project Settings > API Keys > buat secret key bernama `backup-drive`.
3. Folder Drive khusus backup, **jangan dibagikan luas** (berisi data pasien).
4. Script properties: `SUPABASE_URL`, `SUPABASE_SECRET`, `FOLDER_BACKUP_ID`; opsional `JADWAL` (`bulanan`/`mingguan`/`harian`, bawaan `bulanan`) dan `SIMPAN` (bawaan 12).
5. Run `cobaKoneksi` → `backupSekarang` → `pasangJadwal`.

- **Jadwal:** bulanan = tanggal 1; mingguan = hari Minggu; harian = tiap malam; semuanya pukul 01.00–02.00 WIB. Ganti `JADWAL` lalu Run `pasangJadwal` lagi.
- **Memilih jadwal:** saat bencana, data sejak backup terakhir hilang. Bulanan → sampai ±30 hari laporan IKP/KPC, risiko, validasi, dan input mutu harian. Mingguan → ±7 hari. Ukuran ±25 MB per backup: egress Supabase (free 5 GB/bulan) bukan kendala untuk jadwal mana pun.
- **Batas 6 menit Apps Script:** skrip berhenti sendiri ±5 menit, mencatat posisi (tabel & baris), lalu melanjutkan 1 menit kemudian sampai selesai. Tabel besar disimpan per 10.000 baris (`<tabel>.001.zip`, `<tabel>.002.zip`, …). Backup lengkap bila folder sudah berisi `_manifest.json`.
- **Penyimpanan:** 12 backup terbaru + backup pertama tiap bulan selama 12 bulan; lainnya ke Sampah Drive (bisa dipulihkan 30 hari).
- **Ruang Drive:** file disimpan dalam zip; data JSON aplikasi ini terkompresi menjadi ±15% (uji: 17,7 MB → 2,5 MB). Data ±25 MB ≈ 4 MB per backup. Bulanan dengan `SIMPAN`=12 → paling banyak 12 backup ≈ 50 MB (terburuk tanpa kompresi 300 MB). Mingguan → ±21 backup ≈ 85 MB. Ukuran sebenarnya tercatat di `_manifest.json` (`ukuran_mb`) dan di Execution log. Sampah Drive ikut dihitung kuota sampai dikosongkan; kecilkan `SIMPAN` (mis. 6) bila ruang sempit.
- **Bila gagal:** Google mengirim email "Summary of failures" ke pemilik skrip — **jangan diabaikan**. Backup yang terhenti di tengah dapat dilanjutkan dengan Run `lanjutkanBackup`.

## 2. Skema lengkap (tanpa Docker, lewat GitHub Actions)
Sekali pasang:
1. Supabase > tombol **Connect** > **Session pooler** > salin URI. Ganti `[YOUR-PASSWORD]` dengan password database (karakter khusus di-URL-encode: `@`→`%40`, `#`→`%23`, `/`→`%2F`). Lupa password? Supabase > Project Settings > Database > Reset database password (aplikasi tidak terpengaruh; hanya koneksi langsung).
2. GitHub repo > **Settings > Secrets and variables > Actions > New repository secret**: nama `SUPABASE_DB_URL`, nilai URI tadi. Secret tidak terlihat siapa pun, juga di repo publik.

Setiap kali selesai menjalankan migrasi baru di SQL Editor:
1. GitHub repo > tab **Actions** > **Perbarui skema database** > **Run workflow**.
2. Workflow menjalankan `pg_dump --schema-only` (Postgres 17) dan meng-commit `supabase/skema_lengkap.sql` bila berubah. Ia menolak bila hasilnya berisi data.
3. Di komputer: `git pull` sebelum bekerja lagi (ada commit baru dari GitHub).

## 3. Latihan pemulihan (disarankan tiap 3 bulan)
Backup yang tidak pernah dicoba belum tentu bisa dipakai. Perlu Node.js 18+.
1. Unduh satu folder `backup_YYYY-MM-DD` dari Drive (klik kanan > Download; ekstrak zip unduhan Drive-nya. File `<tabel>.001.zip` dst. di dalamnya **tidak perlu** diekstrak).
2. Di folder `tests`: `npm install` (sekali).
3. PowerShell: `$env:DATABASE_URL="<URI Session pooler, user postgres>"`
4. `node pulihkan_backup.mjs "D:\Backup\backup_YYYY-MM-DD" --uji`
   `--uji` menjalankan seluruh pemulihan lalu **membatalkannya** (rollback). Tabel tujuan yang sudah berisi dilewati, jadi uji paling bermakna ke project kosong (lihat 4).
   Hasil yang diharapkan: semua tabel ✓, jumlah baris sama dengan `_manifest.json`, "Masalah: 0".

## 4. Pemulihan saat bencana
(project terhapus/rusak, atau data terhapus massal)
1. Buat project Supabase baru (atau, untuk sebagian tabel, pakai `--kosongkan --tabel=...` di project lama).
2. SQL Editor project baru: jalankan isi `supabase/skema_lengkap.sql`.
3. `node pulihkan_backup.mjs "<folder backup terakhir>" --uji` → periksa → ulangi dengan `--ya`.
   - Hanya sebagian tabel: `--tabel=data_insiden,insiden_tindak_lanjut`
   - Menimpa tabel yang sudah berisi: tambah `--kosongkan` (hati-hati).
4. Deploy ulang Edge Function (`admin-manage-users`, `generate-laporan-ai`) beserta secret-nya.
5. Project baru: ganti `SUPABASE_URL` dan `SUPABASE_KEY` di `config.js`, `SUPABASE_URL`/`SUPABASE_SECRET` di skrip backup, dan secret `SUPABASE_DB_URL` di GitHub.
6. Akun pengguna: lihat Batasan.

Selama pemulihan, trigger dan foreign key dimatikan sementara (`session_replication_role = replica`), jadi kunci periode, alur risiko/IKP, dan log audit tidak menolak data lama; semuanya aktif kembali setelah selesai.

## Batasan
- **Akun login (auth.users) tidak dicadangkan** (tidak bisa dibaca lewat REST). Tabel `profiles` ikut dipulihkan; di project baru, buat ulang akun lewat Manajemen Akun dan sesuaikan profil.
- Data yang masuk setelah backup terakhir hilang saat bencana total (lihat "Memilih jadwal").
- Backup dicicil beberapa menit; data yang diubah tepat saat backup berjalan bisa tercatat sebelum atau sesudah perubahan. Jadwal pukul 01.00 dipilih agar hampir tidak ada pengisian.
- Foto KPC tidak ada di backup database; foto aman di folder Drive-nya sendiri.
