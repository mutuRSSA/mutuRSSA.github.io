/**
 * Upload foto bukti KPC (SIM-PMKP) ke Google Drive.
 * Versi 14/12/2026 — menggantikan skrip lama yang membuat setiap foto PUBLIK.
 *
 * Perubahan:
 *  - Foto TIDAK lagi dibagikan "siapa saja yang punya link". Akses mengikuti
 *    folder: bagikan folder ke akun Google anggota Komite Mutu (Viewer).
 *  - Hanya menerima gambar JPEG/PNG/WEBP, maksimal 3 MB (halaman KPC sudah
 *    mengecilkan foto jadi ±200–400 KB sebelum dikirim).
 *  - Nama file dibuat server: KPC_yyyyMMdd-HHmmss_xxxxxxxx.jpg (nama dari browser diabaikan).
 *  - Pembatas anti-spam: maksimal BATAS_UPLOAD upload per 10 menit (seluruh pengirim).
 *  - Mengembalikan file_id (dipakai Daftar Insiden untuk menampilkan pratinjau).
 *
 * Cara pasang:
 *  1. Buka proyek Apps Script lama, ganti seluruh isinya dengan berkas ini, Simpan.
 *  2. Deploy > Manage deployments > (deployment yang dipakai) > Edit (ikon pensil) >
 *     Version: New version > Deploy. URL /exec TETAP sama, kpc.html tidak perlu diubah.
 *  3. Di Google Drive, bagikan folder foto ke akun Google anggota Komite (Viewer).
 *  4. Sekali saja: pilih fungsi cabutAksesPublikLama di editor, klik Run, untuk
 *     menutup tautan publik foto-foto lama.
 */

var FOLDER_ID = "1ZSltgA-16b-3i5Cg5KfEJEGpKoLxcI7f";
var MIME_BOLEH = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp" };
var UKURAN_MAKS = 3 * 1024 * 1024;     // byte, setelah decode base64
var BATAS_UPLOAD = 30;                 // per 10 menit untuk semua pengirim

function balas(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}

function doPost(e) {
  try {
    var payload = JSON.parse(e.postData.contents);
    if (payload.action !== "upload_foto") return balas({ status: "error", message: "Aksi tidak dikenal." });

    var ext = MIME_BOLEH[String(payload.mimeType || "").toLowerCase()];
    if (!ext) return balas({ status: "error", message: "Jenis file harus gambar JPEG, PNG, atau WEBP." });

    // Pembatas anti-spam sederhana (penghitung bersama 10 menit)
    var kunci = LockService.getScriptLock();
    kunci.waitLock(10000);
    try {
      var cache = CacheService.getScriptCache();
      var slot = "upload_" + Math.floor(Date.now() / 600000);
      var n = Number(cache.get(slot) || 0);
      if (n >= BATAS_UPLOAD) return balas({ status: "error", message: "Terlalu banyak unggahan. Coba lagi beberapa menit lagi." });
      cache.put(slot, String(n + 1), 900);
    } finally {
      kunci.releaseLock();
    }

    var data = Utilities.base64Decode(String(payload.fileData || ""));
    if (!data.length) return balas({ status: "error", message: "File kosong." });
    if (data.length > UKURAN_MAKS) return balas({ status: "error", message: "Ukuran foto melebihi 3 MB." });

    var nama = "KPC_" + Utilities.formatDate(new Date(), "Asia/Jakarta", "yyyyMMdd-HHmmss") + "_" +
               Utilities.getUuid().slice(0, 8) + "." + ext;
    var blob = Utilities.newBlob(data, payload.mimeType, nama);
    var file = DriveApp.getFolderById(FOLDER_ID).createFile(blob);
    // Sengaja TIDAK memanggil file.setSharing(...): akses mengikuti pembagian folder.

    return balas({ status: "success", file_id: file.getId(), file_url: file.getUrl() });
  } catch (err) {
    return balas({ status: "error", message: err.toString() });
  }
}

/** Jalankan SEKALI dari editor: menutup tautan publik semua foto lama di folder. */
function cabutAksesPublikLama() {
  var files = DriveApp.getFolderById(FOLDER_ID).getFiles();
  var diubah = 0, gagal = 0;
  while (files.hasNext()) {
    var f = files.next();
    try {
      if (f.getSharingAccess() !== DriveApp.Access.PRIVATE) {
        f.setSharing(DriveApp.Access.PRIVATE, DriveApp.Permission.NONE);
        diubah++;
      }
    } catch (err) { gagal++; }
  }
  Logger.log("Tautan publik ditutup: " + diubah + " file; gagal: " + gagal);
}
