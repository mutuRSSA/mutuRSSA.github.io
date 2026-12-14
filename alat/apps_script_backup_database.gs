/**
 * BACKUP BERKALA DATABASE SIM-PMKP (Supabase) KE GOOGLE DRIVE
 * Versi 14/12/2026 (b): jadwal bisa bulanan/mingguan/harian; tabel besar dicicil.
 *
 * Yang dicadangkan: SEMUA tabel di skema public (daftar diambil otomatis dari
 * Supabase, jadi tabel baru ikut tanpa mengubah skrip), seluruh baris dan kolom.
 * Hasil: satu folder per backup, mis. "backup_2026-12-14", berisi
 *   <tabel>.001.zip, <tabel>.002.zip, ...  (tiap bagian ≤ 10.000 baris, isi JSON)
 *   _manifest.json                        (jumlah baris & bagian tiap tabel)
 * Akun login (auth.users / password) TIDAK ikut — tidak bisa dibaca lewat REST.
 *
 * Batas 6 menit Apps Script: skrip berhenti sendiri ±5 menit, mencatat posisinya
 * (tabel & baris ke berapa), lalu melanjutkan 1 menit kemudian. Total waktu boleh
 * berapa pun; tabel sebesar apa pun dicicil per 1.000 baris.
 *
 * PASANG (proyek Apps Script TERPISAH dari skrip upload foto, JANGAN di-deploy sebagai web app):
 *  1. script.google.com > Proyek baru > tempel berkas ini > Simpan. Login dengan akun Google RS.
 *  2. Supabase Dashboard > Project Settings > API Keys > Secret keys > "+ New secret key",
 *     beri nama "backup-drive". Salin nilainya (sb_secret_...).
 *  3. Buat folder Google Drive khusus backup (JANGAN dibagikan ke banyak orang:
 *     isinya data pasien & insiden). Salin ID folder dari URL-nya.
 *  4. Apps Script > Project Settings (ikon roda) > Script properties > tambahkan:
 *       SUPABASE_URL      = https://ewosnpbpwkwxktakpibn.supabase.co
 *       SUPABASE_SECRET   = sb_secret_...            (kunci dari langkah 2)
 *       FOLDER_BACKUP_ID  = <ID folder dari langkah 3>
 *       JADWAL            = bulanan                  (opsional: bulanan | mingguan | harian; bawaan bulanan)
 *       SIMPAN            = 12                       (opsional: jumlah backup terbaru yang disimpan; bawaan 12)
 *  5. Pilih fungsi cobaKoneksi > Run (setujui izin). Lihat Execution log.
 *  6. Pilih fungsi backupSekarang > Run untuk backup pertama. Bila log berkata
 *     "dilanjutkan 1 menit lagi", tunggu sampai muncul _manifest.json di folder.
 *  7. Pilih fungsi pasangJadwal > Run. Jalankan ulang setiap kali JADWAL diubah.
 *     bulanan = tanggal 1 pukul 01.00–02.00 WIB; mingguan = Minggu; harian = tiap malam.
 *
 * Bila kunci bocor: hapus kunci "backup-drive" di Supabase, buat yang baru, ganti properti.
 */

var BATAS_DETIK = 280;          // berhenti & lanjut otomatis sebelum batas 6 menit
var UKURAN_HALAMAN = 1000;      // batas baris per permintaan Supabase
var BARIS_PER_BAGIAN = 10000;   // baris per file bagian
var ZONA = "Asia/Jakarta";

function konfig_() {
  var p = PropertiesService.getScriptProperties();
  var k = { url: String(p.getProperty("SUPABASE_URL") || "").replace(/\/+$/, ""),
            key: p.getProperty("SUPABASE_SECRET"), folder: p.getProperty("FOLDER_BACKUP_ID"),
            jadwal: String(p.getProperty("JADWAL") || "bulanan").toLowerCase().trim(),
            simpan: Math.max(1, parseInt(p.getProperty("SIMPAN") || "12", 10) || 12) };
  if (!k.url || !k.key || !k.folder) throw new Error("Lengkapi Script properties: SUPABASE_URL, SUPABASE_SECRET, FOLDER_BACKUP_ID.");
  return k;
}

function minta_(k, path) {
  var res = UrlFetchApp.fetch(k.url + path, {
    method: "get", muteHttpExceptions: true,
    // Kunci baru (sb_secret_) dikirim HANYA di header apikey; bukan JWT, jangan di Authorization
    headers: { apikey: k.key, Accept: "application/json", "Accept-Profile": "public" }
  });
  var kode = res.getResponseCode();
  if (kode >= 300) throw new Error("HTTP " + kode + " " + path.split("?")[0] + ": " + res.getContentText().slice(0, 300));
  return res.getContentText();
}

// Daftar tabel + kolom urut (primary key; tanpa PK: semua kolom non-JSON) dari OpenAPI PostgREST
function daftarTabel_(k) {
  var spec = JSON.parse(minta_(k, "/rest/v1/"));
  var defs = spec.definitions || {};
  return Object.keys(defs).sort().map(function (nama) {
    var props = defs[nama].properties || {};
    var kolom = Object.keys(props);
    var pk = kolom.filter(function (c) { return /<pk\/>/.test(String(props[c].description || "")); });
    var urut = pk.length ? pk : kolom.filter(function (c) { return !/^json/.test(String(props[c].format || "")); });
    return { nama: nama, urut: urut };
  });
}

function halaman_(k, t, dari) {
  var order = t.urut.length ? "&order=" + t.urut.map(encodeURIComponent).join(",") : "";
  return JSON.parse(minta_(k, "/rest/v1/" + encodeURIComponent(t.nama) + "?select=*" + order +
                              "&offset=" + dari + "&limit=" + UKURAN_HALAMAN));
}

function simpanBagian_(folder, nama, baris, bagian) {
  var nm = nama + "." + ("00" + bagian).slice(-3);
  var lama = folder.getFilesByName(nm + ".zip");
  while (lama.hasNext()) lama.next().setTrashed(true);
  return folder.createFile(Utilities.zip([Utilities.newBlob(JSON.stringify(baris), "application/json", nm + ".json")], nm + ".zip")).getSize();
}

/** Cek kunci & daftar tabel tanpa menulis apa pun. */
function cobaKoneksi() {
  var k = konfig_();
  var t = daftarTabel_(k);
  Logger.log("Terhubung. " + t.length + " tabel: " + t.map(function (x) { return x.nama; }).join(", "));
  DriveApp.getFolderById(k.folder);
  Logger.log("Folder backup ditemukan. Jadwal: " + k.jadwal + "; disimpan " + k.simpan + " backup terbaru + 1 per bulan (12 bulan).");
}

/** Mulai backup baru (dipanggil jadwal atau manual). */
function backupSekarang() {
  var k = konfig_();
  var status = { tanggal: Utilities.formatDate(new Date(), ZONA, "yyyy-MM-dd"), mulai: new Date().toISOString(),
                 tabel: daftarTabel_(k), i: 0, offset: 0, bagian: 1, ukuran: 0, selesai: [] };
  PropertiesService.getScriptProperties().setProperty("BACKUP_STATUS", JSON.stringify(status));
  lanjutkanBackup();
}

/** Mengerjakan sisa backup; menjadwalkan diri sendiri bila waktu hampir habis. */
function lanjutkanBackup() {
  hapusPemicu_("lanjutkanBackup");
  var kunci = LockService.getScriptLock();
  if (!kunci.tryLock(5000)) return;
  try {
    var mulai = Date.now();
    var k = konfig_();
    var p = PropertiesService.getScriptProperties();
    var teks = p.getProperty("BACKUP_STATUS");
    if (!teks) return;
    var st = JSON.parse(teks);
    var induk = DriveApp.getFolderById(k.folder);
    var nama = "backup_" + st.tanggal;
    var it = induk.getFoldersByName(nama);
    var folder = it.hasNext() ? it.next() : induk.createFolder(nama);
    var waktuHabis = function () { return (Date.now() - mulai) / 1000 > BATAS_DETIK; };

    while (st.i < st.tabel.length) {
      var t = st.tabel[st.i];
      var buffer = [], tamat = false;
      while (!tamat && buffer.length < BARIS_PER_BAGIAN && !waktuHabis()) {
        var hal = halaman_(k, t, st.offset + buffer.length);
        Array.prototype.push.apply(buffer, hal);
        if (hal.length < UKURAN_HALAMAN) tamat = true;
      }
      if (buffer.length || (tamat && st.bagian === 1)) {
        st.ukuran = (st.ukuran || 0) + simpanBagian_(folder, t.nama, buffer, st.bagian);   // tabel kosong tetap punya satu bagian
        st.offset += buffer.length;
        st.bagian++;
      }
      if (tamat) {
        st.selesai.push({ tabel: t.nama, baris: st.offset, bagian: st.bagian - 1, urut: t.urut });
        st.i++; st.offset = 0; st.bagian = 1;
      }
      p.setProperty("BACKUP_STATUS", JSON.stringify(st));
      if (st.i < st.tabel.length && waktuHabis()) {
        ScriptApp.newTrigger("lanjutkanBackup").timeBased().after(60 * 1000).create();
        Logger.log("Dilanjutkan 1 menit lagi. Selesai " + st.i + "/" + st.tabel.length + " tabel" +
                   (st.offset ? "; " + st.tabel[st.i].nama + " sampai baris " + st.offset : "") + ".");
        return;
      }
    }

    var manifest = { aplikasi: "SIM-PMKP", tanggal: st.tanggal, mulai: st.mulai, selesai: new Date().toISOString(),
                     sumber: k.url, tabel: st.selesai,
                     total_baris: st.selesai.reduce(function (a, s) { return a + s.baris; }, 0),
                     ukuran_mb: Math.round((st.ukuran || 0) / 1048576 * 10) / 10 };
    var m = folder.getFilesByName("_manifest.json");
    while (m.hasNext()) m.next().setTrashed(true);
    folder.createFile("_manifest.json", JSON.stringify(manifest, null, 2), "application/json");
    p.deleteProperty("BACKUP_STATUS");
    Logger.log("Backup " + st.tanggal + " selesai: " + st.selesai.length + " tabel, " + manifest.total_baris +
               " baris, " + manifest.ukuran_mb + " MB di Drive (terkompresi).");
    rotasi_(induk, k.simpan);
  } finally {
    kunci.releaseLock();
  }
}

// Simpan N backup terbaru + backup pertama tiap bulan selama 12 bulan; lainnya ke Sampah (pulih 30 hari)
function rotasi_(induk, simpan) {
  var semua = [];
  var it = induk.getFolders();
  while (it.hasNext()) {
    var f = it.next();
    var m = /^backup_(\d{4}-\d{2}-\d{2})$/.exec(f.getName());
    if (m) semua.push({ f: f, tgl: m[1] });
  }
  semua.sort(function (a, b) { return a.tgl < b.tgl ? 1 : -1; });   // terbaru dulu
  var pertamaBulan = {};
  semua.slice().reverse().forEach(function (x) { var b = x.tgl.slice(0, 7); if (!pertamaBulan[b]) pertamaBulan[b] = x.tgl; });
  var bulanSimpan = Object.keys(pertamaBulan).sort().reverse().slice(0, 12);
  semua.forEach(function (x, i) {
    if (i < simpan) return;
    if (bulanSimpan.indexOf(x.tgl.slice(0, 7)) >= 0 && pertamaBulan[x.tgl.slice(0, 7)] === x.tgl) return;
    x.f.setTrashed(true);
  });
}

function hapusPemicu_(fungsi) {
  ScriptApp.getProjectTriggers().forEach(function (tr) { if (tr.getHandlerFunction() === fungsi) ScriptApp.deleteTrigger(tr); });
}

/** Pasang jadwal sesuai properti JADWAL (jalankan ulang setiap kali JADWAL diubah). */
function pasangJadwal() {
  var k = konfig_();
  hapusPemicu_("backupSekarang");
  var b = ScriptApp.newTrigger("backupSekarang").timeBased();
  if (k.jadwal === "harian") b = b.everyDays(1);
  else if (k.jadwal === "mingguan") b = b.onWeekDay(ScriptApp.WeekDay.SUNDAY);
  else if (k.jadwal === "bulanan") b = b.onMonthDay(1);
  else throw new Error('JADWAL harus "bulanan", "mingguan", atau "harian".');
  b.atHour(1).inTimezone(ZONA).create();
  Logger.log("Jadwal terpasang: " + k.jadwal + " pukul 01.00–02.00 WIB.");
}
