// =====================================================================
// pembanding_inm.js — data INM rumah sakit setara dari situs Kemenkes
// (https://keslan.kemkes.go.id/inm) untuk grafik Laporan Terintegrasi.
//
// Dua cara pengambilan, satu pengurai:
//   1. Otomatis: Edge Function ambil-inm-kemenkes -> HTML tabel.
//   2. Tempel  : pengguna menyalin halaman situs (Ctrl+A, Ctrl+C) lalu
//      menempelnya di aplikasi (dipakai bila cara 1 gagal).
// Tabel: rs_pembanding, inm_pembanding (hanya administrator).
// =====================================================================

const PI_SITUS = 'https://keslan.kemkes.go.id/inm';
// Urutan = urutan kolom di situs. judul: pengenal judul kolom situs; profil: pengenal Profil Indikator kita.
const PI_KOLOM = [
    { kode: 'kebersihan_tangan', judul: 'kebersihan tangan', profil: /kebersihan\s+tangan|cuci\s+tangan|hand\s*hygiene/i },
    { kode: 'apd', judul: 'apd', profil: /\bapd\b|alat\s+pelindung/i },
    { kode: 'identifikasi', judul: 'identifikasi', profil: /identifikasi\s+pasien/i },
    { kode: 'sc', judul: 'caesar', profil: /ca?esar|se[ck][st]io|seksio|\bsc\b/i },
    { kode: 'rawat_jalan', judul: 'rawat jalan', profil: /tunggu.*(rawat\s+jalan|rajal)/i },
    { kode: 'operasi_elektif', judul: 'penundaan', profil: /penundaan.*operasi|operasi.*penundaan/i },
    { kode: 'visite', judul: 'visit', profil: /visit/i },
    { kode: 'hasil_kritis', judul: 'kritis', profil: /kritis/i },
    { kode: 'fornas', judul: 'fornas', profil: /fornas|formularium\s+nasional/i },
    { kode: 'clinical_pathway', judul: 'clinical pathway', profil: /clinical\s*pathway|alur\s+klinis/i },
    { kode: 'pasien_jatuh', judul: 'jatuh', profil: /jatuh/i },
    { kode: 'komplain', judul: 'komplain', profil: /komplain|keluhan/i },
    { kode: 'kepuasan', judul: 'kepuasan', profil: /kepuasan/i }
];
const PI_BULAN = ['januari', 'februari', 'maret', 'april', 'mei', 'juni', 'juli', 'agustus', 'september', 'oktober', 'november', 'desember'];
const piNormal = s => String(s || '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
const piKodeIndikator = judul => (PI_KOLOM.find(k => k.profil.test(judul || '')) || {}).kode || null;

// "97.39%" -> 97.39; kosong / "%" / "-" -> null; di luar 0–100 -> null
function piNilai(t) {
    const s = String(t || '').replace(/[%\s]/g, '').replace(',', '.');
    if (!/^\d+(\.\d+)?$/.test(s)) return null;
    const n = Number(s);
    return n >= 0 && n <= 100 ? Math.round(n * 100) / 100 : null;
}
function piBulan(t) {
    const s = String(t || '').trim().toLowerCase();
    if (/^\d{1,2}$/.test(s)) { const n = Number(s); return n >= 1 && n <= 12 ? n : null; }
    const i = PI_BULAN.indexOf(s);
    return i >= 0 ? i + 1 : null;
}

/** Baris sel (array of array) -> [{ nama, bulan, tahun, nilai: {kode: angka|null} }]. Melempar galat bila susunan kolom berubah. */
function piUraiBaris(grid) {
    const hasil = [];
    let kepala = '', diperiksa = false;
    grid.forEach(sel => {
        const c = sel.map(x => String(x || '').replace(/\s+/g, ' ').trim());
        const i = c.findIndex((x, j) => j >= 1 && /^20\d\d$/.test(c[j + 1] || '') && piBulan(x) !== null && /[a-z]{2}/i.test(c[j - 1]));
        if (i < 0) { if (!hasil.length) kepala += ' ' + c.join(' ').toLowerCase(); return; }
        if (!diperiksa) {
            let pos = 0;
            PI_KOLOM.forEach(k => {
                const p = kepala.indexOf(k.judul, pos);
                if (p < 0) throw new Error(`Susunan kolom di situs Kemenkes tidak dikenali (kolom "${k.judul}"). Data tidak disimpan.`);
                pos = p + k.judul.length;
            });
            diperiksa = true;
        }
        const v = c.slice(i + 2);
        if (v.slice(PI_KOLOM.length).some(x => /\d/.test(x))) throw new Error('Jumlah kolom indikator di situs Kemenkes berubah. Data tidak disimpan.');
        const nilai = {};
        PI_KOLOM.forEach((k, j) => { nilai[k.kode] = piNilai(v[j]); });
        hasil.push({ nama: c[i - 1], bulan: piBulan(c[i]), tahun: Number(c[i + 1]), nilai });
    });
    return hasil;
}
function piUraiHtml(html) {
    const dok = new DOMParser().parseFromString(html, 'text/html');
    return piUraiBaris([...dok.querySelectorAll('tr')].map(tr => [...tr.querySelectorAll('th,td')].map(x => x.textContent)));
}
const piUraiTeks = teks => piUraiBaris(String(teks || '').split(/\r?\n/).map(b => b.split('\t')));

/** Hanya baris milik RS yang terdaftar (nama harus sama persis dengan nama_sumber) -> baris tabel inm_pembanding */
function piBarisSimpan(urai, daftarRs, cara, waktu) {
    const rsDari = new Map(daftarRs.map(r => [piNormal(r.nama_sumber), r]));
    const m = new Map();
    urai.forEach(b => {
        const rs = rsDari.get(piNormal(b.nama));
        if (!rs) return;
        Object.entries(b.nilai).forEach(([kode, nilai]) => m.set(`${rs.id}|${b.tahun}|${b.bulan}|${kode}`,
            { id_rs: rs.id, tahun: b.tahun, bulan: b.bulan, kode, nilai, cara_ambil: cara, diambil_pada: waktu }));
    });
    return [...m.values()];
}

// ---------------------------------------------------------------------
// Database
// ---------------------------------------------------------------------
async function piDaftarRs() {
    const { data, error } = await supabaseClient.from('rs_pembanding').select('*').eq('aktif', true).order('urut').order('nama_tampil');
    if (error) throw new Error(error.message);
    return data || [];
}
async function piSimpan(rows) {
    if (!rows.length) return 0;
    const { error } = await supabaseClient.from('inm_pembanding').upsert(rows, { onConflict: 'id_rs,tahun,bulan,kode' });
    if (error) throw new Error(error.message);
    return rows.length / PI_KOLOM.length;   // jumlah RS x bulan
}
/** Ambil satu RS satu tahun lewat Edge Function, urai, simpan. Mengembalikan jumlah bulan. */
async function piAmbilOtomatis(rs, tahun) {
    const { data, error } = await supabaseClient.functions.invoke('ambil-inm-kemenkes', { body: { id_rs: rs.id, tahun } });
    if (error) {
        let pesan = error.message;
        try { const j = await error.context.json(); if (j && j.error) pesan = j.error; } catch (e) { /* pakai pesan bawaan */ }
        throw new Error(pesan);
    }
    const rows = piBarisSimpan(piUraiHtml(data.html), [rs], 'otomatis', new Date().toISOString()).filter(r => r.tahun === tahun);
    return piSimpan(rows);
}

if (typeof module !== 'undefined') module.exports = { PI_KOLOM, PI_SITUS, piKodeIndikator, piNilai, piUraiBaris, piUraiHtml, piUraiTeks, piBarisSimpan };
