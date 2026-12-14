/**
 * PENGIRIM EMAIL NOTIFIKASI SIM-PMKP (dipanggil Edge Function kirim-notifikasi)
 * Versi 14/12/2026.
 *
 * Mengirim email lewat akun Gmail pemilik skrip (gratis; akun Gmail biasa: maks.
 * 100 penerima per hari, dihitung per alamat penerima).
 *
 * PASANG (proyek Apps Script TERSENDIRI):
 *  1. script.google.com > Proyek baru > tempel berkas ini > Simpan.
 *     Login dengan akun Gmail yang akan menjadi PENGIRIM (mis. akun Komite Mutu RS).
 *  2. Project Settings (ikon roda) > Script properties > Add:
 *       TOKEN = <teks acak panjang, mis. 40 huruf/angka>   (rahasia; sama dengan secret
 *               EMAIL_APPS_SCRIPT_TOKEN di Supabase)
 *       NAMA_PENGIRIM = Komite Mutu RS   (opsional)
 *  3. Pilih fungsi cobaKirim > Run (setujui izin "Send email as you"); cek kotak masuk.
 *  4. Deploy > New deployment > jenis: Web app.
 *       Execute as: Me      Who has access: Anyone
 *     Salin Web app URL (berakhiran /exec) -> secret EMAIL_APPS_SCRIPT_URL di Supabase.
 *     ("Anyone" diperlukan karena dipanggil server Supabase tanpa login Google;
 *      tanpa TOKEN yang benar, permintaan ditolak.)
 *  5. Bila skrip diubah: Deploy > Manage deployments > Edit > Version: New version
 *     (URL tetap sama).
 */

var MAKS_PENERIMA = 20;

function balas_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}

function doPost(e) {
  try {
    var p = JSON.parse(e.postData.contents);
    var token = PropertiesService.getScriptProperties().getProperty("TOKEN");
    if (!token || p.token !== token) return balas_({ status: "error", message: "Token tidak valid." });

    var ke = (p.to || []).map(function (x) { return String(x).trim(); })
      .filter(function (x) { return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(x); });
    if (!ke.length) return balas_({ status: "error", message: "Tidak ada penerima yang valid." });
    if (ke.length > MAKS_PENERIMA) return balas_({ status: "error", message: "Penerima lebih dari " + MAKS_PENERIMA + "." });
    var sisa = MailApp.getRemainingDailyQuota();
    if (sisa < ke.length) return balas_({ status: "error", message: "Kuota email harian habis (sisa " + sisa + "). Coba besok." });

    MailApp.sendEmail({
      to: ke.join(","),
      subject: String(p.subject || "[SIM-PMKP] Notifikasi").slice(0, 200),
      body: String(p.text || ""),
      htmlBody: String(p.html || ""),
      name: PropertiesService.getScriptProperties().getProperty("NAMA_PENGIRIM") || "SIM-PMKP",
      noReply: false
    });
    return balas_({ status: "success", sisa_kuota: MailApp.getRemainingDailyQuota() });
  } catch (err) {
    return balas_({ status: "error", message: err.toString() });
  }
}

/** Uji dari editor: kirim satu email ke akun pemilik skrip. */
function cobaKirim() {
  var saya = Session.getActiveUser().getEmail();
  MailApp.sendEmail(saya, "[SIM-PMKP] Tes pengirim email", "Pengirim email notifikasi SIM-PMKP berfungsi.");
  Logger.log("Terkirim ke " + saya + ". Sisa kuota hari ini: " + MailApp.getRemainingDailyQuota());
}
