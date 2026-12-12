// =====================================================================
// laporan_budaya.js — Laporan Hasil Survei Budaya Keselamatan Pasien
// (kuesioner AHRQ Hospital Survey on Patient Safety Culture, 42 butir)
// yang dibuat dari dasbor_budaya.html.
//
//   lbSusunData()     : semua angka laporan, dihitung ulang dari jawaban survei
//                       (skor sama dengan dasbor: % positif per butir, rerata per dimensi)
//   lbKonteksAI()     : data agregat (tanpa identitas) untuk agen AI per tugas
//   lbNarasiAturan()  : narasi cadangan tanpa AI (laporan tetap utuh bila AI tidak tersedia)
//   lbPeriksaNarasi() : pemeriksa angka (grounding) — angka di narasi harus ada di data
//   lbDokumen()       : dokumen Word utuh: sampul, kata pengantar, daftar isi,
//                       ringkasan eksekutif, Bab I–VI, pengesahan, lampiran
//
// Butuh: docx (window.docx v9), laporan_grafik.js, laporan_docx.js.
// =====================================================================

// ---------------------------------------------------------------------
// Instrumen
// ---------------------------------------------------------------------
const LB_BUTIR = {
    A1: 'Semua orang saling mendukung di unit ini',
    A2: 'Unit kami memiliki jumlah staf yang cukup untuk menangani beban kerja',
    A3: 'Bila terdapat banyak pekerjaan yang harus dikerjakan dengan cepat, kami bekerja sama sebagai tim untuk menyelesaikan pekerjaan tersebut',
    A4: 'Di dalam unit ini, semua orang memperlakukan satu sama lain dengan hormat',
    A5: 'Staf dalam unit ini bekerja dalam waktu yang lebih lama dibanding waktu ideal yang terbaik untuk perawatan pasien',
    A6: 'Kami secara aktif melakukan tindakan untuk meningkatkan keselamatan pasien',
    A7: 'Kami lebih banyak menggunakan staf temporer dibanding kondisi ideal untuk perawatan pasien',
    A8: 'Staf merasa kesalahan mereka dianggap tanggung jawab mereka',
    A9: 'Kesalahan-kesalahan yang terjadi telah menghasilkan perubahan yang positif di sini',
    A10: 'Hanya kebetulan saja belum pernah terjadi kesalahan yang lebih serius di sini',
    A11: 'Ketika di unit ini menjadi sangat sibuk, unit lain ikut membantu',
    A12: 'Ketika dilakukan pelaporan insiden, rasanya seperti staf tersebutlah yang dilaporkan, bukan masalahnya',
    A13: 'Setelah kami melakukan perubahan untuk meningkatkan keselamatan pasien, kami mengevaluasi efektivitasnya',
    A14: 'Kami bekerja dalam "mode krisis" dengan mencoba melakukan terlalu banyak hal, dan dalam waktu yang terlalu cepat',
    A15: 'Keselamatan pasien tidak pernah dikorbankan untuk menyelesaikan lebih banyak pekerjaan',
    A16: 'Staf khawatir kesalahan yang mereka lakukan disimpan dalam berkas personalia mereka',
    A17: 'Kami memiliki masalah mengenai keselamatan pasien di unit ini',
    A18: 'Prosedur dan sistem kami sudah baik dalam mencegah terjadinya kesalahan',
    B1: 'Penanggung jawab/koordinator unit memberikan pujian saat melihat pekerjaan diselesaikan menurut prosedur keselamatan pasien',
    B2: 'Penanggung jawab/koordinator unit mempertimbangkan dengan serius saran staf untuk meningkatkan keselamatan pasien',
    B3: 'Saat tekanan meningkat, penanggung jawab/koordinator unit menginginkan kami bekerja lebih cepat, meskipun dengan mengambil jalan pintas',
    B4: 'Penanggung jawab/koordinator unit mengabaikan masalah keselamatan pasien yang terjadi berulang kali',
    C1: 'Kami diberikan umpan balik mengenai perubahan yang dilakukan berdasarkan laporan insiden',
    C2: 'Staf akan dengan bebas berbicara bila melihat suatu hal yang dapat berdampak negatif terhadap pelayanan pasien',
    C3: 'Kami diberi informasi tentang kesalahan yang terjadi di unit ini',
    C4: 'Staf merasa bebas untuk mempertanyakan keputusan atau tindakan pihak dengan wewenang yang lebih tinggi',
    C5: 'Di unit ini, kami mendiskusikan cara-cara untuk mencegah kesalahan terjadi berulang',
    C6: 'Staf merasa takut untuk bertanya bila ada suatu hal yang tampak tidak benar',
    D1: 'Kesalahan yang diketahui dan dikoreksi sebelum berdampak pada pasien dilaporkan',
    D2: 'Kesalahan yang tidak berpotensi mencederai pasien dilaporkan',
    D3: 'Kesalahan yang dapat mencederai pasien tetapi tidak terjadi cedera dilaporkan',
    F1: 'Manajemen rumah sakit menciptakan suasana kerja yang meningkatkan keselamatan pasien',
    F2: 'Unit-unit di rumah sakit tidak saling berkoordinasi dengan baik satu sama lain',
    F3: 'Terdapat hal-hal yang luput dari perhatian saat memindahkan pasien dari satu unit ke unit lain',
    F4: 'Terdapat kerja sama yang baik antar unit-unit rumah sakit yang perlu bekerja sama',
    F5: 'Informasi perawatan pasien yang penting sering terlewatkan saat peralihan jam tugas',
    F6: 'Bekerja dengan staf dari unit lain sering kali tidak menyenangkan',
    F7: 'Sering timbul masalah dalam pertukaran informasi lintas unit rumah sakit',
    F8: 'Tindakan manajemen rumah sakit menunjukkan bahwa keselamatan pasien adalah prioritas utama',
    F9: 'Manajemen rumah sakit tampak hanya peduli dengan keselamatan pasien bila terjadi KTD',
    F10: 'Unit-unit rumah sakit bekerja sama dengan baik dalam memberikan perawatan terbaik untuk pasien',
    F11: 'Peralihan jam tugas bersifat problematik untuk pasien di rumah sakit ini'
};
// Pernyataan negatif (reverse worded): respons positif = Sangat Tidak Setuju / Tidak Setuju (atau Tidak Pernah / Jarang)
const LB_RW = new Set(['A5', 'A7', 'A8', 'A10', 'A12', 'A14', 'A16', 'A17', 'B3', 'B4', 'C6', 'F2', 'F3', 'F5', 'F6', 'F7', 'F9', 'F11']);

// 12 dimensi. `dasbor` = nama yang dipakai di dasbor_budaya.html (kunci skor yang sama).
const LB_DIMENSI = [
    { kode: 'D01', nama: 'Kerja Sama dalam Unit', dasbor: 'Kerjasama dalam Unit', butir: ['A1', 'A3', 'A4', 'A11'], budaya: 'Budaya Fleksibel',
      definisi: 'Staf saling mendukung, saling menghormati, dan bekerja sama sebagai tim di unitnya.' },
    { kode: 'D02', nama: 'Harapan dan Tindakan Atasan dalam Mempromosikan Keselamatan Pasien', dasbor: 'Harapan Manajer', butir: ['B1', 'B2', 'B3', 'B4'], budaya: 'Budaya Belajar',
      definisi: 'Atasan mempertimbangkan masukan staf, memberi pujian atas pelaksanaan prosedur keselamatan, dan tidak mengabaikan masalah keselamatan pasien.' },
    { kode: 'D03', nama: 'Pembelajaran Organisasi dan Perbaikan Berkelanjutan', dasbor: 'Organisasi Pembelajar', butir: ['A6', 'A9', 'A13'], budaya: 'Budaya Belajar',
      definisi: 'Kesalahan dimanfaatkan untuk perubahan ke arah positif dan efektivitas perubahan dievaluasi.' },
    { kode: 'D04', nama: 'Dukungan Manajemen Rumah Sakit terhadap Keselamatan Pasien', dasbor: 'Dukungan Manajemen', butir: ['F1', 'F8', 'F9'], budaya: 'Budaya Belajar',
      definisi: 'Manajemen menciptakan iklim kerja yang mengutamakan keselamatan pasien dan menunjukkannya sebagai prioritas utama.' },
    { kode: 'D05', nama: 'Persepsi Keseluruhan tentang Keselamatan Pasien', dasbor: 'Persepsi Keselamatan', butir: ['A15', 'A18', 'A10', 'A17'], budaya: null,
      definisi: 'Prosedur dan sistem sudah baik dalam mencegah kesalahan dan hanya ada sedikit masalah keselamatan pasien.' },
    { kode: 'D06', nama: 'Umpan Balik dan Komunikasi tentang Kesalahan', dasbor: 'Umpan Balik Komunikasi', butir: ['C1', 'C3', 'C5'], budaya: 'Budaya Belajar',
      definisi: 'Staf diberi informasi tentang insiden, umpan balik atas perbaikan yang dilakukan, dan berdiskusi tentang cara mencegah kesalahan.' },
    { kode: 'D07', nama: 'Keterbukaan Komunikasi', dasbor: 'Keterbukaan Komunikasi', butir: ['C2', 'C4', 'C6'], budaya: 'Budaya Fleksibel',
      definisi: 'Staf bebas berbicara bila melihat sesuatu yang berdampak negatif bagi pasien dan bebas bertanya kepada pihak yang lebih berwenang.' },
    { kode: 'D08', nama: 'Frekuensi Pelaporan Insiden', dasbor: 'Pelaporan Insiden', butir: ['D1', 'D2', 'D3'], budaya: 'Budaya Lapor',
      definisi: 'Kesalahan yang terkoreksi sebelum mengenai pasien, tanpa potensi cedera, dan berpotensi cedera tetapi tidak terjadi, tetap dilaporkan.' },
    { kode: 'D09', nama: 'Kerja Sama antar Unit', dasbor: 'Kerjasama Antar Unit', butir: ['F4', 'F10', 'F2', 'F6'], budaya: 'Budaya Fleksibel',
      definisi: 'Unit-unit di rumah sakit bekerja sama dan berkoordinasi untuk memberikan pelayanan terbaik bagi pasien.' },
    { kode: 'D10', nama: 'Ketenagaan (Staffing)', dasbor: 'Aspek Ketenagaan', butir: ['A2', 'A5', 'A7', 'A14'], budaya: 'Budaya Fleksibel',
      definisi: 'Jumlah staf cukup untuk beban kerja dan jam kerja sesuai untuk memberikan pelayanan terbaik bagi keselamatan pasien.' },
    { kode: 'D11', nama: 'Serah Terima dan Perpindahan Pasien', dasbor: 'Serah Terima Jaga', butir: ['F3', 'F5', 'F7', 'F11'], budaya: 'Budaya Fleksibel',
      definisi: 'Informasi penting tentang pasien dikomunikasikan dengan baik antar-unit dan antar-shift.' },
    { kode: 'D12', nama: 'Respons Tidak Menghukum terhadap Kesalahan', dasbor: 'Respon Tdk Menghakimi', butir: ['A8', 'A12', 'A16'], budaya: 'Budaya Adil',
      definisi: 'Staf merasa kesalahan dan laporan insiden tidak digunakan untuk menyalahkan mereka dan tidak dicatat dalam penilaian personal.' }
];
const LB_BUDAYA = ['Budaya Lapor', 'Budaya Adil', 'Budaya Fleksibel', 'Budaya Belajar'];
const LB_BAGIAN = [
    { kode: 'A', judul: 'Bagian A: Area Kerja/Unit', skala: ['STS', 'TS', 'N', 'S', 'SS'] },
    { kode: 'B', judul: 'Bagian B: Penanggung Jawab/Koordinator Unit', skala: ['STS', 'TS', 'N', 'S', 'SS'] },
    { kode: 'C', judul: 'Bagian C: Komunikasi', skala: ['TP', 'J', 'K', 'S', 'SL'] },
    { kode: 'D', judul: 'Bagian D: Frekuensi Pelaporan Insiden', skala: ['TP', 'J', 'K', 'S', 'SL'] },
    { kode: 'F', judul: 'Bagian F: Rumah Sakit', skala: ['STS', 'TS', 'N', 'S', 'SS'] }
];
const LB_OPSI_LAMA = ['Kurang dari 1 tahun', '1 sampai 5 tahun', '6 sampai 10 tahun', '11 sampai 15 tahun', '16 sampai 20 tahun', '21 tahun atau lebih'];
const LB_PERTANYAAN_LAIN = [
    { id: 'E1', judul: 'Penilaian keseluruhan keselamatan pasien di unit', opsi: ['Luar Biasa', 'Sangat Baik', 'Dapat Diterima', 'Buruk', 'Gagal'] },
    { id: 'G1', judul: 'Jumlah laporan insiden yang diisi dalam 12 bulan terakhir', opsi: ['Tidak ada laporan insiden', '1 sampai 2 laporan insiden', '3 sampai 5 laporan insiden', '6 sampai 10 laporan insiden', '11 sampai 20 laporan insiden', '21 atau lebih laporan insiden'] },
    { id: 'H1', judul: 'Lama bekerja di rumah sakit', opsi: LB_OPSI_LAMA },
    { id: 'H2', judul: 'Lama bekerja di unit saat ini', opsi: LB_OPSI_LAMA },
    { id: 'H3', judul: 'Jam kerja per minggu', opsi: ['Kurang dari 20 jam per minggu', '20 sampai 39 jam per minggu', '40 sampai 59 jam per minggu', '60 sampai 79 jam per minggu', '80 sampai 99 jam per minggu', '100 jam per minggu atau lebih'] },
    { id: 'H4', judul: 'Posisi/jabatan', opsi: ['Perawat D3', 'Perawat S1 (Ners)', 'Bidan', 'Dokter tetap', 'Residen/Dokter Muda', 'Apoteker', 'Dietisien', 'Petugas Administrasi Unit', 'Terapis', 'Teknisi (seperti EKG, Lab, Radiologi)', 'Manajemen Rumah Sakit', 'Lainnya'] },
    { id: 'H5', judul: 'Interaksi langsung dengan pasien', opsi: ['YA, saya biasanya memiliki interaksi atau kontak langsung dengan pasien', 'TIDAK, saya biasanya TIDAK memiliki interaksi atau kontak langsung dengan pasien'] },
    { id: 'H6', judul: 'Lama bekerja dalam profesi', opsi: LB_OPSI_LAMA }
];
// Usulan tindak lanjut baku per dimensi (dipakai narasi tanpa AI)
const LB_TINDAK_BAKU = {
    D01: 'Pertahankan kekompakan tim melalui briefing keselamatan rutin dan pengakuan atas kerja sama tim di unit.',
    D02: 'Latih kepala unit dalam kepemimpinan keselamatan pasien (safety walkround, apresiasi kepatuhan prosedur, tindak lanjut masalah berulang).',
    D03: 'Pastikan setiap perubahan hasil analisis insiden dievaluasi efektivitasnya dan hasilnya disosialisasikan ke unit.',
    D04: 'Manajemen menindaklanjuti kejadian nyaris cedera dan risiko, bukan hanya KTD, serta menyampaikan komitmen keselamatan secara terbuka.',
    D05: 'Galakkan pelaporan dan analisis kejadian nyaris cedera agar sistem pencegahan kesalahan diperkuat sebelum terjadi kejadian serius.',
    D06: 'Berikan umpan balik tertulis kepada pelapor dan unit atas setiap laporan insiden beserta perubahan yang dilakukan.',
    D07: 'Selenggarakan forum diskusi keselamatan antara staf dan atasan yang aman secara psikologis dan tidak menghakimi.',
    D08: 'Sosialisasikan kembali tata cara dan kemudahan pelaporan insiden, termasuk kejadian nyaris cedera dan kejadian tidak cedera.',
    D09: 'Perkuat koordinasi lintas unit melalui pertemuan berkala dan alur komunikasi antar-unit yang jelas.',
    D10: 'Lakukan analisis beban kerja per unit sebagai dasar redistribusi atau penambahan tenaga.',
    D11: 'Terapkan dan audit format serah terima terstandar (misalnya SBAR) untuk pergantian shift dan perpindahan pasien.',
    D12: 'Perkuat penerapan just culture: pisahkan pelaporan insiden dari penilaian kinerja personal dan jamin kerahasiaan pelapor.'
};
const LB_PJ_BAKU = { D10: 'Bagian SDM dan kepala unit', D04: 'Direksi', D12: 'Komite Mutu dan Keselamatan Pasien bersama Direksi', D08: 'Komite Mutu dan Keselamatan Pasien', D06: 'Komite Mutu dan Keselamatan Pasien', D11: 'Bidang Keperawatan dan Pelayanan Medis', D02: 'Komite Mutu dan Keselamatan Pasien', D09: 'Bidang Pelayanan', D07: 'Kepala unit', D03: 'Komite Mutu dan Keselamatan Pasien', D05: 'Komite Mutu dan Keselamatan Pasien', D01: 'Kepala unit' };

// ---------------------------------------------------------------------
// Bantuan angka
// ---------------------------------------------------------------------
const lbBulat = (v, d = 1) => v === null || v === undefined || isNaN(v) ? null : Math.round(Number(v) * Math.pow(10, d)) / Math.pow(10, d);
const lbPersen = (a, b) => b ? lbBulat(a / b * 100, 1) : null;
// tampilan Indonesia: 37,5% ; bilangan bulat tanpa desimal
const lbFmt = (v, satuan = '') => v === null || v === undefined || isNaN(v) ? '-' :
    Number(v).toLocaleString('id-ID', { maximumFractionDigits: 1 }) + satuan;
const lbKategori = v => v === null || v === undefined ? '-' : v >= 75 ? 'Kuat' : v >= 50 ? 'Sedang' : 'Perlu perbaikan';
const lbKategoriBudaya = v => v === null || v === undefined ? '-' : v >= 75 ? 'tinggi' : v >= 50 ? 'sedang' : 'rendah';
const lbWarnaKat = v => v >= 75 ? '0B7A0B' : v >= 50 ? '9A6700' : 'B42318';
const lbIsiKat = v => v >= 75 ? 'E3F4E3' : v >= 50 ? 'FFF4D6' : 'FBE3E1';
const lbTglPanjang = d => d ? new Date(String(d).length === 10 ? d + 'T00:00:00' : d).toLocaleDateString('id-ID', { day: 'numeric', month: 'long', year: 'numeric' }) : '-';

// Ukuran sampel minimal Krejcie & Morgan (1970): chi² 3,841; P 0,5; d 0,05
function lbKrejcieMorgan(N) {
    if (!N || N < 1) return null;
    const x2 = 3.841, P = 0.5, d = 0.05;
    return Math.ceil((x2 * N * P * (1 - P)) / (d * d * (N - 1) + x2 * P * (1 - P)));
}

// Skor dari sekumpulan jawaban (sama dengan hitungSkor() di dasbor_budaya.html)
function lbSkor(rows) {
    const butir = {};
    Object.keys(LB_BUTIR).forEach(k => {
        const n = [0, 0, 0, 0, 0];
        rows.forEach(r => { const v = parseInt((r.jawaban_survey || {})[k], 10); if (v >= 1 && v <= 5) n[v - 1]++; });
        const valid = n.reduce((a, b) => a + b, 0);
        const rw = LB_RW.has(k);
        const pos = rw ? n[0] + n[1] : n[3] + n[4], neg = rw ? n[3] + n[4] : n[0] + n[1], net = n[2];
        butir[k] = { kode: k, teks: LB_BUTIR[k], rw, n, valid, positif: pos, netral: net, negatif: neg, persen: valid ? pos / valid * 100 : 0 };
    });
    const dimensi = LB_DIMENSI.map(d => {
        const it = d.butir.map(k => butir[k]);
        const skor = parseFloat((it.reduce((a, b) => a + b.persen, 0) / it.length).toFixed(1));
        return { ...d, skor, kategori: lbKategori(skor), positif: it.reduce((a, b) => a + b.positif, 0), netral: it.reduce((a, b) => a + b.netral, 0),
                 negatif: it.reduce((a, b) => a + b.negatif, 0), jumlah: it.reduce((a, b) => a + b.valid, 0) };
    });
    const s = nama => (dimensi.find(x => x.dasbor === nama) || {}).skor || 0;
    const budaya = {
        'Budaya Lapor': s('Pelaporan Insiden'),
        'Budaya Adil': s('Respon Tdk Menghakimi'),
        'Budaya Fleksibel': parseFloat(((s('Kerjasama Antar Unit') + s('Kerjasama dalam Unit') + s('Aspek Ketenagaan') + s('Serah Terima Jaga') + s('Keterbukaan Komunikasi')) / 5).toFixed(1)),
        'Budaya Belajar': parseFloat(((s('Organisasi Pembelajar') + s('Umpan Balik Komunikasi') + s('Dukungan Manajemen') + s('Harapan Manajer')) / 4).toFixed(1))
    };
    const keseluruhan = parseFloat((dimensi.reduce((a, d) => a + d.skor, 0) / dimensi.length).toFixed(1));
    return { butir, dimensi, budaya, keseluruhan };
}

function lbFrekuensi(rows, q) {
    const f = {};
    rows.forEach(r => { const v = (r.jawaban_survey || {})[q.id]; if (v !== undefined && v !== null && String(v).trim() !== '') f[String(v)] = (f[String(v)] || 0) + 1; });
    const total = Object.values(f).reduce((a, b) => a + b, 0);
    const label = [...q.opsi.filter(o => f[o]), ...Object.keys(f).filter(k => !q.opsi.includes(k)).sort()];
    return { id: q.id, judul: q.judul, total, kosong: rows.length - total, baris: label.map(l => ({ label: l, n: f[l], persen: lbPersen(f[l], total) })) };
}

/**
 * Semua angka laporan.
 * o: { semua (seluruh baris survei), periode (objek periode), daftarPeriode, staf (survei_budaya_staf), cakupan ('SEMUA' | nama unit) }
 */
function lbSusunData(o) {
    const cakupan = o.cakupan || 'SEMUA';
    const cocokUnit = r => cakupan === 'SEMUA' || r.unit_kerja === cakupan;
    const P = o.periode;
    const rows = o.semua.filter(r => r.id_periode === P.id && cocokUnit(r));
    const skor = lbSkor(rows);
    const urut = skor.dimensi.slice().sort((a, b) => b.skor - a.skor);

    // tingkat respons
    const staf = {}; (o.staf || []).filter(s => s.id_periode === P.id && (cakupan === 'SEMUA' || s.unit_kerja === cakupan)).forEach(s => { staf[s.unit_kerja] = s.jumlah_staf; });
    const respUnit = {}; rows.forEach(r => { const u = r.unit_kerja || '-'; respUnit[u] = (respUnit[u] || 0) + 1; });
    let totStaf = 0, totResp = 0;
    const respons = [...new Set([...Object.keys(staf), ...Object.keys(respUnit)])].sort((a, b) => a.localeCompare(b, 'id')).map(u => {
        const n = respUnit[u] || 0, N = staf[u] || null;
        if (N) { totStaf += N; totResp += Math.min(n, N); }
        return { unit: u, staf: N, responden: n, persen: N ? lbPersen(n, N) : null };
    });
    const tingkat = { adaStaf: totStaf > 0, staf: totStaf, responden: totResp, persen: totStaf ? lbPersen(totResp, totStaf) : null,
                      target: P.target_respons != null ? Number(P.target_respons) : null, sampelMinimal: lbKrejcieMorgan(totStaf), perUnit: respons };

    // pembanding: periode sebelum P (terbaru) yang berisi data untuk cakupan ini
    const sebelumnya = (o.daftarPeriode || []).filter(p => p.id !== P.id && p.tanggal_mulai < P.tanggal_mulai)
        .sort((a, b) => b.tanggal_mulai.localeCompare(a.tanggal_mulai))
        .map(p => ({ p, rows: o.semua.filter(r => r.id_periode === p.id && cocokUnit(r)) })).find(x => x.rows.length);
    let banding = null;
    if (sebelumnya) {
        const s2 = lbSkor(sebelumnya.rows);
        banding = { nama: sebelumnya.p.nama, responden: sebelumnya.rows.length, keseluruhan: s2.keseluruhan, budaya: s2.budaya,
                    dimensi: Object.fromEntries(s2.dimensi.map(d => [d.kode, d.skor])) };
    }

    // per unit (hanya laporan seluruh RS)
    let perUnit = [];
    if (cakupan === 'SEMUA') {
        const unit = [...new Set(rows.map(r => r.unit_kerja).filter(Boolean))].sort((a, b) => a.localeCompare(b, 'id'));
        perUnit = unit.map(u => {
            const ru = rows.filter(r => r.unit_kerja === u), su = lbSkor(ru);
            const lemah = su.dimensi.slice().sort((a, b) => a.skor - b.skor)[0];
            return { unit: u, responden: ru.length, keseluruhan: su.keseluruhan, budaya: su.budaya, dimensi: Object.fromEntries(su.dimensi.map(d => [d.kode, d.skor])), terlemah: lemah ? lemah.nama : '-' };
        });
    }

    const komentar = rows.map(r => String((r.jawaban_survey || {}).I1 || '').trim())
        .filter(t => t.length >= 4 && !/^(-+|tidak ada|tdk ada|nihil|cukup|sudah baik|ok|oke|n\/?a)\.?$/i.test(t));
    const profesi = {}; rows.forEach(r => { const p = (r.profesi || '').trim() || '-'; profesi[p] = (profesi[p] || 0) + 1; });

    return {
        cakupan, periode: { id: P.id, nama: P.nama, mulai: P.tanggal_mulai, selesai: P.tanggal_selesai, status: P.status },
        responden: rows.length, skor, urut, terkuat: urut.slice(0, 3), terlemah: urut.slice(-3).reverse(),
        butirTerendah: Object.values(skor.butir).filter(b => b.valid).sort((a, b) => a.persen - b.persen).slice(0, 5),
        butirTertinggi: Object.values(skor.butir).filter(b => b.valid).sort((a, b) => b.persen - a.persen).slice(0, 5),
        tingkat, banding, perUnit, komentar,
        profesi: Object.entries(profesi).sort((a, b) => b[1] - a[1]).map(([nama, n]) => ({ nama, n, persen: lbPersen(n, rows.length) })),
        frekuensi: Object.fromEntries(LB_PERTANYAAN_LAIN.map(q => [q.id, lbFrekuensi(rows, q)]))
    };
}

// ---------------------------------------------------------------------
// Konteks agen AI (agregat, tanpa identitas)
// ---------------------------------------------------------------------
const lbRingkasFrek = f => f ? f.baris.map(b => ({ jawaban: b.label, n: b.n, persen: b.persen })) : [];
function lbKonteksDimensi(D, d) {
    return { nama: d.nama, definisi: d.definisi, persen_positif: d.skor, kategori: d.kategori,
        respons: { positif: d.positif, netral: d.netral, negatif: d.negatif, jumlah: d.jumlah },
        survei_sebelumnya: D.banding ? { nama: D.banding.nama, persen_positif: D.banding.dimensi[d.kode], perubahan: lbBulat(d.skor - D.banding.dimensi[d.kode], 1) } : null,
        butir: d.butir.map(k => { const b = D.skor.butir[k]; return { kode: k, teks: b.teks, rw: b.rw, persen_positif: lbBulat(b.persen, 1) }; }) };
}
function lbKonteksUmum(D) {
    return {
        rumah_sakit_atau_unit: D.cakupan === 'SEMUA' ? 'Seluruh rumah sakit' : 'Unit ' + D.cakupan,
        periode_survei: `${D.periode.nama} (${D.periode.mulai} s.d. ${D.periode.selesai})`,
        jumlah_responden: D.responden,
        tingkat_respons: D.tingkat.adaStaf ? { persen: D.tingkat.persen, responden: D.tingkat.responden, jumlah_staf: D.tingkat.staf, target_persen: D.tingkat.target, sampel_minimal_krejcie_morgan: D.tingkat.sampelMinimal } : 'jumlah staf belum diisi',
        skor_keseluruhan_persen: D.skor.keseluruhan, kategori_keseluruhan: lbKategoriBudaya(D.skor.keseluruhan),
        empat_budaya: D.skor.budaya,
        dimensi: D.urut.map(d => ({ nama: d.nama, persen_positif: d.skor, kategori: d.kategori })),
        butir_terendah: D.butirTerendah.map(b => ({ kode: b.kode, teks: b.teks, rw: b.rw, persen_positif: lbBulat(b.persen, 1) })),
        penilaian_keseluruhan_E1: lbRingkasFrek(D.frekuensi.E1),
        laporan_insiden_12_bulan_G1: lbRingkasFrek(D.frekuensi.G1),
        survei_sebelumnya: D.banding ? { nama: D.banding.nama, responden: D.banding.responden, skor_keseluruhan_persen: D.banding.keseluruhan, empat_budaya: D.banding.budaya } : null,
        unit_skor_terendah: D.perUnit.filter(u => u.responden >= 5).sort((a, b) => a.keseluruhan - b.keseluruhan).slice(0, 5).map(u => ({ unit: u.unit, responden: u.responden, skor_persen: u.keseluruhan, dimensi_terlemah: u.terlemah }))
    };
}
/** tugas: 'budaya_dimensi' (ex.dimensi = daftar objek dimensi) | 'budaya_komentar' | 'budaya_simpulan' (ex.narasi) */
function lbKonteksAI(tugas, D, ex = {}) {
    if (tugas === 'budaya_dimensi') return { cakupan: D.cakupan === 'SEMUA' ? 'Seluruh rumah sakit' : 'Unit ' + D.cakupan, jumlah_responden: D.responden,
                                             dimensi: (ex.dimensi || D.skor.dimensi).map(d => lbKonteksDimensi(D, d)) };
    if (tugas === 'budaya_komentar') {
        // batasi total karakter agar tidak melewati batas penyedia AI gratis
        const out = []; let n = 0;
        for (const k of D.komentar) { const t = k.slice(0, 300); if (n + t.length > 14000) break; out.push(t); n += t.length; }
        return { jumlah_komentar: D.komentar.length, komentar: out };
    }
    const u = lbKonteksUmum(D);
    if (ex.narasi && ex.narasi.dimensi) u.ringkasan_dimensi = LB_DIMENSI.map(d => ({ nama: d.nama, tindak_lanjut: (ex.narasi.dimensi[d.kode] || {}).tindak_lanjut || '' })).filter(x => x.tindak_lanjut);
    if (ex.narasi && ex.narasi.tema_komentar && ex.narasi.tema_komentar.length) u.tema_komentar_responden = ex.narasi.tema_komentar.map(t => t.tema);
    return u;
}

// ---------------------------------------------------------------------
// Narasi cadangan tanpa AI
// ---------------------------------------------------------------------
function lbKataPengantarBaku(D, inst) {
    const nm = inst.nama_rs || 'rumah sakit';
    return `Puji syukur kami panjatkan ke hadirat Tuhan Yang Maha Esa atas rahmat dan karunia-Nya sehingga Laporan Hasil Survei Budaya Keselamatan Pasien ${nm} ${D.periode.nama} dapat diselesaikan.

Survei budaya keselamatan pasien merupakan bagian dari program peningkatan mutu dan keselamatan pasien (PMKP) yang dilaksanakan di seluruh unit kerja. Hasil survei ini menggambarkan persepsi staf terhadap budaya keselamatan dan menjadi dasar penyusunan program kerja keselamatan pasien pada periode berikutnya.

Kami menyampaikan terima kasih kepada seluruh staf yang telah meluangkan waktu mengisi survei, serta kepada semua pihak yang telah membantu pelaksanaan survei dan penyusunan laporan ini. Kritik dan saran untuk perbaikan sangat kami harapkan.`;
}
function lbNarasiDimensiAturan(D, d) {
    const it = d.butir.map(k => D.skor.butir[k]).sort((a, b) => a.persen - b.persen);
    const rendah = it[0], tinggi = it[it.length - 1];
    const kal = [`Dimensi ${d.nama} memperoleh respons positif ${lbFmt(d.skor, '%')} (${d.positif} respons positif, ${d.netral} netral, dan ${d.negatif} negatif dari ${d.jumlah} respons), sehingga termasuk kategori ${d.kategori.toLowerCase()}.`];
    if (d.skor >= 75) kal.push('Dimensi ini merupakan area kekuatan budaya keselamatan yang perlu dipertahankan.');
    else if (d.skor >= 50) kal.push('Dimensi ini sudah cukup baik tetapi masih perlu ditingkatkan agar mencapai ambang 75%.');
    else kal.push('Dimensi ini menjadi prioritas perbaikan karena kurang dari separuh respons bernilai positif.');
    if (rendah && tinggi && rendah.kode !== tinggi.kode) {
        kal.push(`Butir dengan respons positif terendah adalah ${rendah.kode} ("${rendah.teks}") sebesar ${lbFmt(lbBulat(rendah.persen), '%')}` +
            (rendah.rw ? ', yang merupakan pernyataan negatif sehingga respons positif berarti staf tidak setuju dengan pernyataan tersebut.' : '.') +
            ` Butir tertinggi adalah ${tinggi.kode} sebesar ${lbFmt(lbBulat(tinggi.persen), '%')}.`);
    }
    if (D.banding && D.banding.dimensi[d.kode] !== undefined) {
        const sel = lbBulat(d.skor - D.banding.dimensi[d.kode], 1);
        kal.push(sel === 0 ? `Skor ini sama dengan ${D.banding.nama}.` : `Dibandingkan ${D.banding.nama} (${lbFmt(D.banding.dimensi[d.kode], '%')}), skor ${sel > 0 ? 'naik' : 'turun'} ${lbFmt(Math.abs(sel))} poin persentase.`);
    }
    return { teks: kal.join(' '), tindak_lanjut: d.skor >= 75 ? 'Pertahankan praktik yang sudah baik dan jadikan contoh bagi dimensi lain.' : LB_TINDAK_BAKU[d.kode] };
}
function lbNarasiAturan(D, inst) {
    const sk = D.skor, kat = lbKategoriBudaya(sk.keseluruhan);
    const dimensi = {}; sk.dimensi.forEach(d => { dimensi[d.kode] = lbNarasiDimensiAturan(D, d); });
    const tr = D.tingkat;
    const kalTr = tr.adaStaf ? `Survei diikuti ${D.responden} responden dari ${tr.staf} staf (tingkat respons ${lbFmt(tr.persen, '%')}${tr.target != null ? `, target ${lbFmt(tr.target, '%')}` : ''}).` : `Survei diikuti ${D.responden} responden.`;
    const kuat = D.terkuat.map(d => `${d.nama} (${lbFmt(d.skor, '%')})`).join(', ');
    const lemah = D.terlemah.map(d => `${d.nama} (${lbFmt(d.skor, '%')})`).join(', ');
    const bud = LB_BUDAYA.map(b => `${b.toLowerCase()} ${lbFmt(sk.budaya[b], '%')}`).join(', ');
    const ringkasan = `${kalTr} Budaya keselamatan pasien ${D.cakupan === 'SEMUA' ? 'rumah sakit' : 'unit ' + D.cakupan} secara keseluruhan sebesar ${lbFmt(sk.keseluruhan, '%')} dan termasuk kategori ${kat}. Skor empat budaya adalah ${bud}.

Dimensi terkuat adalah ${kuat}, sedangkan dimensi yang menjadi prioritas perbaikan adalah ${lemah}.${D.banding ? ` Dibandingkan ${D.banding.nama}, skor keseluruhan ${sk.keseluruhan >= D.banding.keseluruhan ? 'naik' : 'turun'} dari ${lbFmt(D.banding.keseluruhan, '%')} menjadi ${lbFmt(sk.keseluruhan, '%')}.` : ''}`;
    const nPerbaikan = sk.dimensi.filter(d => d.skor < 50).length, nKuat = sk.dimensi.filter(d => d.skor >= 75).length;
    const pengantar = `Survei budaya keselamatan pasien menggambarkan persepsi staf pada satu titik waktu sehingga perlu diulang secara berkala untuk memantau perkembangan. Hasil survei ${D.periode.nama} menunjukkan budaya keselamatan sebesar ${lbFmt(sk.keseluruhan, '%')} (kategori ${kat}), dengan ${nKuat} dimensi pada kategori kuat (≥ 75%) dan ${nPerbaikan} dimensi yang perlu perbaikan (< 50%).

Pembahasan berikut menguraikan setiap dimensi, butir pertanyaan yang paling rendah, serta usulan tindak lanjut. Dimensi-dimensi saling berkaitan; misalnya respons tidak menghukum terhadap kesalahan memengaruhi kesediaan staf melaporkan insiden, dan kecukupan tenaga memengaruhi kualitas serah terima pasien.`;
    const kesimpulan = `Budaya keselamatan pasien ${D.cakupan === 'SEMUA' ? 'rumah sakit' : 'unit ' + D.cakupan} pada ${D.periode.nama} sebesar ${lbFmt(sk.keseluruhan, '%')} dan termasuk kategori ${kat}. Dimensi terkuat adalah ${kuat}, yang menjadi modal untuk membangun budaya keselamatan.

Dimensi yang memerlukan perhatian adalah ${lemah}. Perbaikan pada dimensi tersebut perlu dituangkan dalam program kerja keselamatan pasien dan dievaluasi melalui survei berikutnya.`;
    const saran = D.terlemah.filter(d => d.skor < 75).map(d => ({ uraian: LB_TINDAK_BAKU[d.kode], penanggung_jawab: LB_PJ_BAKU[d.kode] || 'Komite Mutu dan Keselamatan Pasien', prioritas: d.skor < 50 ? 'tinggi' : 'sedang', tenggat: d.skor < 50 ? '3 bulan' : '6 bulan' }));
    saran.push({ uraian: 'Laksanakan survei budaya keselamatan pasien ulang untuk menilai efektivitas program perbaikan.', penanggung_jawab: 'Komite Mutu dan Keselamatan Pasien', prioritas: 'sedang', tenggat: '12 bulan' });
    return { kata_pengantar: lbKataPengantarBaku(D, inst || {}), ringkasan_eksekutif: ringkasan, pengantar_pembahasan: pengantar, dimensi,
             tema_komentar: [], saran_responden: '', kesimpulan, saran, sumber: { semua: 'aturan' } };
}

// Ubah jawaban AI menjadi bentuk narasi
const lbGabung = v => Array.isArray(v) ? v.filter(Boolean).map(String).join('\n\n') : String(v || '');
function lbTerapkanAI(narasi, tugas, hasil, model) {
    narasi.sumber = narasi.sumber || {};
    if (tugas === 'budaya_dimensi') {
        (hasil.dimensi || []).forEach(x => {
            const d = LB_DIMENSI.find(y => y.nama.toLowerCase() === String(x.nama || '').toLowerCase()) ||
                      LB_DIMENSI.find(y => String(x.nama || '').toLowerCase().includes(y.dasbor.toLowerCase()) || y.nama.toLowerCase().includes(String(x.nama || '').toLowerCase()));
            if (!d || !x.pembahasan) return;
            narasi.dimensi[d.kode] = { teks: String(x.pembahasan), tindak_lanjut: String(x.tindak_lanjut || '') };
            narasi.sumber['dim_' + d.kode] = 'ai:' + model;
        });
    } else if (tugas === 'budaya_komentar') {
        narasi.tema_komentar = (hasil.tema || []).filter(t => t && t.tema).map(t => ({ tema: String(t.tema), uraian: String(t.uraian || ''), frekuensi: String(t.frekuensi || '') }));
        narasi.saran_responden = (hasil.saran_responden || []).map(String).join('\n');
        narasi.sumber.komentar = 'ai:' + model;
    } else if (tugas === 'budaya_simpulan') {
        if (hasil.ringkasan_eksekutif) narasi.ringkasan_eksekutif = lbGabung(hasil.ringkasan_eksekutif);
        if (hasil.pengantar_pembahasan) narasi.pengantar_pembahasan = lbGabung(hasil.pengantar_pembahasan);
        if (hasil.kesimpulan) narasi.kesimpulan = lbGabung(hasil.kesimpulan);
        if (Array.isArray(hasil.saran) && hasil.saran.length) narasi.saran = hasil.saran.filter(s => s && s.uraian).map(s => ({ uraian: String(s.uraian), penanggung_jawab: String(s.penanggung_jawab || ''), prioritas: String(s.prioritas || ''), tenggat: String(s.tenggat_saran || s.tenggat || '') }));
        ['ringkasan_eksekutif', 'pengantar_pembahasan', 'kesimpulan', 'saran'].forEach(k => { if (hasil[k]) narasi.sumber[k] = 'ai:' + model; });
    }
    return narasi;
}

// ---------------------------------------------------------------------
// Pemeriksa angka (grounding)
// ---------------------------------------------------------------------
const LB_ANGKA_BAKU = [75, 50, 100, 42, 12, 4, 3, 5, 0.05, 3.841, 0.5];
function lbAngkaDalam(obj, set = new Set()) {
    if (obj === null || obj === undefined) return set;
    if (typeof obj === 'number') { const a = Math.abs(obj); [a, lbBulat(a, 1), lbBulat(a, 0), lbBulat(a, 2)].forEach(x => set.add(String(x))); return set; }
    if (typeof obj === 'string') { (obj.match(/\d+(?:[.,]\d+)?/g) || []).forEach(t => { const n = Number(t.replace(',', '.')); if (!isNaN(n)) lbAngkaDalam(n, set); }); return set; }
    if (Array.isArray(obj)) { obj.forEach(x => lbAngkaDalam(x, set)); set.add(String(obj.length)); return set; }
    if (typeof obj === 'object') Object.entries(obj).forEach(([k, v]) => { lbAngkaDalam(k, set); lbAngkaDalam(v, set); });
    return set;
}
function lbHimpunanSah(D) {
    const set = new Set();
    LB_ANGKA_BAKU.forEach(n => lbAngkaDalam(n, set));
    lbAngkaDalam(lbKonteksUmum(D), set);
    lbAngkaDalam(lbKonteksAI('budaya_dimensi', D), set);
    // selisih antardimensi/butir dan dengan ambang 75% kadang ditulis AI; anggap sah
    D.skor.dimensi.forEach(d => { lbAngkaDalam(lbBulat(75 - d.skor, 1), set); lbAngkaDalam(lbBulat(100 - d.skor, 1), set); });
    Object.values(D.skor.butir).forEach(b => lbAngkaDalam(lbBulat(100 - b.persen, 1), set));
    lbAngkaDalam(D.perUnit, set); lbAngkaDalam(D.tingkat, set); lbAngkaDalam(D.periode, set);
    return set;
}
function lbPeriksaTeks(teks, sah) {
    const temuan = [];
    String(teks || '').split(/(?<=[.!?])\s+/).forEach(k => {
        (k.match(/(?<![\w/-])\d+(?:[.,]\d+)?(?![\w/])/g) || []).forEach(t => {
            const n = Number(t.replace(/\.(?=\d{3}\b)/g, '').replace(',', '.'));
            if (isNaN(n) || (Number.isInteger(n) && n <= 12) || (Number.isInteger(n) && n >= 1990 && n <= 2100)) return;
            if (!sah.has(String(n))) temuan.push({ angka: t, kalimat: k.trim().slice(0, 240) });
        });
    });
    return temuan;
}
/** Kembalikan { kunciBagian: [temuan] } untuk semua teks narasi */
function lbPeriksaNarasi(narasi, D, sah) {
    sah = sah || lbHimpunanSah(D);
    const hasil = {};
    const cek = (k, t) => { const x = lbPeriksaTeks(t, sah); if (x.length) hasil[k] = x; };
    cek('ringkasan_eksekutif', narasi.ringkasan_eksekutif); cek('pengantar_pembahasan', narasi.pengantar_pembahasan); cek('kesimpulan', narasi.kesimpulan);
    Object.entries(narasi.dimensi || {}).forEach(([k, v]) => cek('dim_' + k, (v.teks || '') + ' ' + (v.tindak_lanjut || '')));
    cek('saran', (narasi.saran || []).map(s => s.uraian).join('. '));
    return hasil;
}

// ---------------------------------------------------------------------
// Grafik
// ---------------------------------------------------------------------
function lbGrafik(D) {
    const g = {};
    const urut = D.urut;
    const seriDim = [];
    if (D.banding) seriDim.push({ nama: D.banding.nama, data: urut.map(d => D.banding.dimensi[d.kode]), warna: '#b9b8b2' });
    seriDim.push({ nama: D.periode.nama, data: urut.map(d => d.skor), warna: LG_SERI[0], warnaPer: D.banding ? undefined : urut.map(d => d.skor >= 75 ? LG_STATUS.baik : d.skor >= 50 ? LG_STATUS.waspada : LG_STATUS.kritis) });
    g.dimensi = lgBatang({ horizontal: true, maks: 100, lebar: 620, label: urut.map(d => d.nama), seri: seriDim, garisRef: { nilai: 75, label: 'Kuat ≥ 75%' },
                          tinggi: 40 + urut.length * (seriDim.length > 1 ? 36 : 26) + (seriDim.length > 1 ? 24 : 0) });
    const seriBud = [];
    if (D.banding) seriBud.push({ nama: D.banding.nama, data: LB_BUDAYA.map(b => D.banding.budaya[b]), warna: '#b9b8b2' });
    seriBud.push({ nama: D.periode.nama, data: LB_BUDAYA.map(b => D.skor.budaya[b]), warna: LG_SERI[0] });
    g.budaya = lgBatang({ maks: 100, label: LB_BUDAYA, seri: seriBud, garisRef: { nilai: 75, label: '75%' }, tinggi: 240 });
    const fE = D.frekuensi.E1;
    if (fE && fE.total) g.E1 = lgBatang({ bulat: true, label: fE.baris.map(b => b.label), seri: [{ nama: 'Responden', data: fE.baris.map(b => b.n), warna: LG_SERI[2] }], tinggi: 220 });
    const fG = D.frekuensi.G1;
    if (fG && fG.total) g.G1 = lgBatang({ bulat: true, horizontal: true, label: fG.baris.map(b => b.label), seri: [{ nama: 'Responden', data: fG.baris.map(b => b.n), warna: LG_SERI[1] }] });
    const fH = D.frekuensi.H4;
    if (fH && fH.total) g.H4 = lgBatang({ bulat: true, horizontal: true, label: fH.baris.map(b => b.label), seri: [{ nama: 'Responden', data: fH.baris.map(b => b.n), warna: LG_SERI[6] }] });
    return g;
}

// ---------------------------------------------------------------------
// DOKUMEN WORD
// ---------------------------------------------------------------------
function lbTabelFrekuensi(f, judulKolom) {
    if (!f || !f.total) return [ldP('Tidak ada jawaban untuk pertanyaan ini.', { miring: true })];
    return ldTabel([{ judul: judulKolom || 'Jawaban', lebar: 4 }, { judul: 'Jumlah', lebar: 1, rata: 'tengah' }, { judul: '%', lebar: 1, rata: 'tengah' }],
        [...f.baris.map(b => [b.label, String(b.n), lbFmt(b.persen, '%')]), [{ teks: 'Total', tebal: true }, { teks: String(f.total), tebal: true }, { teks: '100%', tebal: true }]]);
}
const lbTeksSel = v => ({ teks: lbFmt(v, '%'), warna: lbWarnaKat(v), isi: lbIsiKat(v), tebal: true });

/**
 * narasi: hasil lbNarasiAturan/AI yang sudah disunting. inst: pengaturan institusi.
 * meta: { tanggal: 'YYYY-MM-DD', draf: bool }
 */
function lbDokumen(D, narasi, inst, meta = {}) {
    ldInstansiNomor = 0;
    const { TableOfContents } = ldDocx();
    const N = narasi || {};
    const g = lbGrafik(D);
    const nm = inst.nama_rs || 'Rumah Sakit';
    const sk = D.skor;
    const lingkup = D.cakupan === 'SEMUA' ? nm : `Unit ${D.cakupan} — ${nm}`;
    const tahun = (D.periode.selesai || '').slice(0, 4);
    const bulanTahun = D.periode.mulai && D.periode.selesai
        ? (D.periode.mulai.slice(0, 7) === D.periode.selesai.slice(0, 7)
            ? new Date(D.periode.mulai + 'T00:00:00').toLocaleDateString('id-ID', { month: 'long', year: 'numeric' })
            : `${lbTglPanjang(D.periode.mulai)} sampai ${lbTglPanjang(D.periode.selesai)}`) : D.periode.nama;
    let nTabel = 0, nGambar = 0;
    const tabel = j => ldP(`Tabel ${++nTabel}. ${j}`, { rata: 'tengah', tebal: true, ukuran: 20, setelah: 80, tetapBersama: true });
    const gambar = (gr, j, lebar = 15) => gr ? ldGambar(gr, lebar, `Gambar ${++nGambar}. ${j}`) : [];
    const kalimat = t => ldParagraf(t);

    // ---- Sampul ----
    const sampul = ldSampul(inst, ['LAPORAN HASIL SURVEI', 'BUDAYA KESELAMATAN PASIEN', ldNamaRsWilayah(inst), (D.periode.nama || '').toUpperCase()],
        D.cakupan === 'SEMUA' ? `Periode pelaksanaan: ${bulanTahun}` : `Unit ${D.cakupan} · Periode pelaksanaan: ${bulanTahun}`);
    if (meta.draf) sampul.splice(sampul.length - 2, 0, ldP('DRAF — belum disahkan', { rata: 'tengah', miring: true, warna: 'B42318', sebelum: 200 }));

    // ---- Kata pengantar, daftar isi ----
    const pengantar = [ldJudul('KATA PENGANTAR', 1), ...kalimat(N.kata_pengantar || lbKataPengantarBaku(D, inst)),
        ...ldTandaTangan(inst, [{ jabatan: 'Ketua Komite Mutu dan Keselamatan Pasien', nama: inst.ketua_komite_nama, nip: inst.ketua_komite_nip }], meta.tanggal),
        ldJudul('DAFTAR ISI', 1), new TableOfContents('Daftar Isi', { hyperlink: true, headingStyleRange: '1-2' }),
        ldP('Catatan: bila daftar isi belum tampil, klik kanan pada area ini lalu pilih "Update Field".', { miring: true, ukuran: 16, warna: '777777' })];

    // ---- Ringkasan eksekutif ----
    const tr = D.tingkat;
    const ringkas = [ldJudul('RINGKASAN EKSEKUTIF', 1), ...kalimat(N.ringkasan_eksekutif || ''),
        ...ldTabel([{ judul: 'Ukuran', lebar: 3.4 }, { judul: D.periode.nama, lebar: 1.8, rata: 'tengah' }, ...(D.banding ? [{ judul: D.banding.nama, lebar: 1.8, rata: 'tengah' }] : [])], [
            ['Jumlah responden', String(D.responden), ...(D.banding ? [String(D.banding.responden)] : [])],
            ['Tingkat respons', tr.adaStaf ? `${lbFmt(tr.persen, '%')} (${tr.responden}/${tr.staf})` : '-', ...(D.banding ? ['-'] : [])],
            [{ teks: 'Budaya keselamatan keseluruhan', tebal: true }, lbTeksSel(sk.keseluruhan), ...(D.banding ? [lbTeksSel(D.banding.keseluruhan)] : [])],
            ...LB_BUDAYA.map(b => [b, lbTeksSel(sk.budaya[b]), ...(D.banding ? [lbTeksSel(D.banding.budaya[b])] : [])]),
            ['Dimensi terkuat', D.terkuat[0] ? `${D.terkuat[0].nama} (${lbFmt(D.terkuat[0].skor, '%')})` : '-', ...(D.banding ? ['-'] : [])],
            ['Dimensi terlemah', D.terlemah[0] ? `${D.terlemah[0].nama} (${lbFmt(D.terlemah[0].skor, '%')})` : '-', ...(D.banding ? ['-'] : [])]
        ])];

    // ---- BAB I ----
    const bab1 = [ldJudul('BAB I\nPENDAHULUAN', 1),
        ldJudul('A. Latar Belakang', 2),
        ...kalimat(`Keselamatan pasien merupakan isu global dan nasional sekaligus komponen penting mutu pelayanan kesehatan. Kejadian tidak diharapkan (KTD) tidak hanya merugikan pasien, tetapi juga meningkatkan biaya pelayanan, memicu konflik antara petugas dan pasien, serta dapat berujung pada tuntutan hukum terhadap rumah sakit.

Mewujudkan pelayanan yang lebih aman memerlukan perubahan budaya, dari budaya yang menyalahkan individu menjadi budaya yang memandang insiden sebagai kesempatan memperbaiki sistem. Sistem pelaporan yang mengutamakan pembelajaran dari kesalahan merupakan dasar budaya keselamatan. Budaya keselamatan sendiri merupakan hasil dari nilai, sikap, persepsi, kompetensi, dan pola perilaku individu maupun kelompok yang menentukan komitmen dan kemampuan organisasi dalam mengelola keselamatan.

Standar akreditasi rumah sakit mewajibkan pimpinan rumah sakit mengukur budaya keselamatan secara berkala dan menindaklanjuti hasilnya. Karena itu ${nm} melaksanakan survei budaya keselamatan pasien ${D.periode.nama} menggunakan kuesioner Hospital Survey on Patient Safety Culture (HSOPSC) dari Agency for Healthcare Research and Quality (AHRQ).`),
        ldJudul('B. Rumusan Masalah', 2),
        ...kalimat(`Bagaimana gambaran budaya keselamatan pasien ${D.cakupan === 'SEMUA' ? 'pada staf ' + nm : 'pada staf unit ' + D.cakupan} berdasarkan 12 dimensi budaya keselamatan pasien pada ${D.periode.nama}?`),
        ldJudul('C. Tujuan Survei', 2),
        ldP('1. Tujuan umum', { tebal: true, setelah: 60 }),
        ...kalimat(`Mengetahui gambaran budaya keselamatan pasien ${D.cakupan === 'SEMUA' ? 'pada staf ' + nm : 'pada staf unit ' + D.cakupan} periode ${bulanTahun}.`),
        ldP('2. Tujuan khusus', { tebal: true, setelah: 60 }),
        ...ldDaftar(['Meningkatkan kesadaran staf tentang budaya keselamatan pasien.', 'Mengetahui skor budaya keselamatan pasien berdasarkan 12 dimensi dan empat komponen budaya (lapor, adil, fleksibel, belajar).',
                     'Mengidentifikasi dimensi yang menjadi kekuatan dan yang memerlukan perbaikan sebagai dasar program kerja keselamatan pasien.'], 'nomor'),
        ldJudul('D. Manfaat Survei', 2),
        ...kalimat(`Hasil survei menjadi masukan bagi manajemen ${nm} dalam menyusun dan mengevaluasi program keselamatan pasien, serta menjadi data dasar untuk memantau perkembangan budaya keselamatan dari waktu ke waktu.`)];

    // ---- BAB II ----
    const bab2 = [ldJudul('BAB II\nTINJAUAN PUSTAKA', 1),
        ldJudul('A. Keselamatan Pasien Rumah Sakit', 2),
        ...kalimat('Keselamatan pasien rumah sakit adalah suatu sistem yang membuat asuhan pasien lebih aman, meliputi asesmen risiko, identifikasi dan pengelolaan risiko pasien, pelaporan dan analisis insiden, kemampuan belajar dari insiden dan tindak lanjutnya, serta implementasi solusi untuk meminimalkan timbulnya risiko dan mencegah cedera akibat melaksanakan suatu tindakan atau tidak mengambil tindakan yang seharusnya diambil.'),
        ldJudul('B. Budaya Keselamatan Pasien', 2),
        ...kalimat(`Budaya keselamatan pasien adalah produk dari nilai, sikap, persepsi, kompetensi, dan pola perilaku individu maupun kelompok yang menentukan komitmen, gaya, dan kemampuan organisasi dalam mengelola keselamatan. Budaya keselamatan yang matang ditandai komunikasi yang dilandasi rasa saling percaya, persepsi bersama tentang pentingnya keselamatan, dan keyakinan akan efektivitas langkah pencegahan.

Budaya keselamatan dapat dipandang sebagai gabungan empat komponen: budaya lapor (staf bersedia melaporkan kesalahan dan kejadian nyaris cedera), budaya adil (staf diperlakukan adil dan tidak dihukum atas kesalahan sistem), budaya fleksibel (organisasi mampu menyesuaikan diri, termasuk kerja sama tim, ketenagaan, dan komunikasi), dan budaya belajar (organisasi belajar dari insiden dan melakukan perbaikan).`),
        ldJudul('C. Dimensi Budaya Keselamatan Pasien dan Definisinya', 2),
        tabel('Dimensi budaya keselamatan pasien (AHRQ HSOPSC)'),
        ...ldTabel([{ judul: 'No', lebar: 0.45, rata: 'tengah' }, { judul: 'Dimensi', lebar: 2.6 }, { judul: 'Definisi', lebar: 4.2 }, { judul: 'Komponen budaya', lebar: 1.4 }],
            LB_DIMENSI.map((d, i) => [String(i + 1), d.nama, d.definisi, d.budaya || '-']), { ukuran: 17 }),
        ...kalimat('Selain 12 dimensi tersebut, kuesioner juga menanyakan penilaian keseluruhan tingkat keselamatan pasien di unit kerja, jumlah laporan insiden yang telah diisi responden selama 12 bulan terakhir, serta latar belakang responden (lama kerja, jam kerja, posisi, dan interaksi langsung dengan pasien).')];

    // ---- BAB III ----
    const bab3 = [ldJudul('BAB III\nMETODOLOGI', 1),
        ldJudul('A. Desain Survei', 2),
        ...kalimat('Survei menggunakan rancangan deskriptif kuantitatif berupa survei persepsi staf terhadap penerapan budaya keselamatan pasien.'),
        ldJudul('B. Waktu dan Tempat', 2),
        ...kalimat(`Survei dilaksanakan di ${D.cakupan === 'SEMUA' ? nm : 'unit ' + D.cakupan + ' ' + nm} pada ${lbTglPanjang(D.periode.mulai)} sampai ${lbTglPanjang(D.periode.selesai)}.`),
        ldJudul('C. Populasi dan Sampel', 2),
        ...kalimat(`Populasi survei adalah seluruh staf ${D.cakupan === 'SEMUA' ? nm : 'unit ' + D.cakupan}. Survei menggunakan sampel jenuh: seluruh staf diberi kesempatan mengisi kuesioner sehingga semua staf dapat memahami perspektif budaya keselamatan yang tergambar dalam butir pertanyaan.` +
            (tr.adaStaf ? ` Jumlah staf yang tercatat sebanyak ${tr.staf} orang; dengan rumus Krejcie dan Morgan dibutuhkan sekurang-kurangnya ${tr.sampelMinimal} responden. Survei diikuti ${D.responden} responden${tr.responden !== D.responden ? ` (${tr.responden} dari unit yang jumlah stafnya tercatat)` : ''}, sehingga ${D.responden >= tr.sampelMinimal ? 'jumlah sampel minimal terpenuhi' : 'jumlah sampel minimal belum terpenuhi dan hasil perlu ditafsirkan dengan hati-hati'}.` : ` Survei diikuti ${D.responden} responden.`)),
        ldJudul('D. Definisi Operasional', 2),
        ...ldTabel([{ judul: 'Variabel', lebar: 1.6 }, { judul: 'Definisi operasional', lebar: 3 }, { judul: 'Pengukuran', lebar: 2.6 }, { judul: 'Skala', lebar: 1.2 }],
            [['Budaya keselamatan pasien', 'Persepsi staf rumah sakit terhadap tingkat budaya keselamatan pasien di unit dan rumah sakit.', 'Kuesioner HSOPSC AHRQ terjemahan bahasa Indonesia (42 butir dalam 12 dimensi).', 'Likert 1–5'],
             ['Respons positif', 'Jawaban Setuju/Sangat Setuju (atau Sering/Selalu) pada pernyataan positif, dan Tidak Setuju/Sangat Tidak Setuju (atau Tidak Pernah/Jarang) pada pernyataan negatif.', 'Persentase respons positif per butir; skor dimensi = rerata persentase butir.', 'Persen']]),
        ldJudul('E. Instrumen', 2),
        ...kalimat('Instrumen adalah kuesioner Hospital Survey on Patient Safety Culture dari AHRQ yang telah diterjemahkan ke dalam bahasa Indonesia, terdiri atas 42 butir pernyataan untuk 12 dimensi, ditambah pertanyaan penilaian keseluruhan keselamatan pasien, jumlah laporan insiden, latar belakang responden, dan komentar terbuka. Kuesioner diisi secara elektronik dan anonim melalui formulir survei pada sistem informasi mutu rumah sakit.'),
        ldJudul('F. Teknik Analisis Data', 2),
        ...ldDaftar(['Verifikasi: memeriksa kelengkapan jawaban; jawaban di luar skala 1–5 tidak dihitung.',
                     'Tabulasi: jawaban dikelompokkan menjadi respons positif, netral, dan negatif. Pernyataan negatif (ditandai RW pada Lampiran B) dibalik penilaiannya.',
                     'Analisis: persentase respons positif dihitung per butir, dirata-rata per dimensi, lalu per komponen budaya, mengacu pada AHRQ Hospital Survey on Patient Safety Culture: User\'s Guide.',
                     'Interpretasi: ≥ 75% = kuat (area kekuatan), 50–74,9% = sedang (perlu ditingkatkan), < 50% = perlu perbaikan (prioritas). Skor keseluruhan adalah rerata 12 dimensi.'], 'nomor')];

    // ---- BAB IV ----
    const fH1 = D.frekuensi.H1, fH3 = D.frekuensi.H3, fH5 = D.frekuensi.H5, fH4 = D.frekuensi.H4;
    const teksDemo = [];
    const top = f => f && f.total ? f.baris.slice().sort((a, b) => b.n - a.n)[0] : null;
    if (top(fH4)) teksDemo.push(`Berdasarkan posisi, responden terbanyak adalah ${top(fH4).label} (${lbFmt(top(fH4).persen, '%')}).`);
    if (fH5 && fH5.total) { const ya = fH5.baris.find(b => /^YA/i.test(b.label)); if (ya) teksDemo.push(`Sebanyak ${lbFmt(ya.persen, '%')} responden berinteraksi langsung dengan pasien.`); }
    if (top(fH1)) teksDemo.push(`Berdasarkan lama kerja di rumah sakit, kelompok terbanyak adalah ${top(fH1).label.toLowerCase()} (${lbFmt(top(fH1).persen, '%')}).`);
    if (top(fH3)) teksDemo.push(`Sebagian besar responden bekerja ${top(fH3).label.toLowerCase()} (${lbFmt(top(fH3).persen, '%')}).`);
    const bab4 = [ldJudul('BAB IV\nHASIL SURVEI', 1),
        ldJudul('A. Tingkat Respons dan Profil Responden', 2),
        ...kalimat(tr.adaStaf ? `Survei diikuti ${D.responden} responden dari ${tr.staf} staf, dengan tingkat respons ${lbFmt(tr.persen, '%')}${tr.target != null ? ` terhadap target ${lbFmt(tr.target, '%')} (${tr.persen >= tr.target ? 'tercapai' : 'belum tercapai'})` : ''}. ${teksDemo.join(' ')}` : `Survei diikuti ${D.responden} responden. Jumlah staf per unit belum dicatat sehingga tingkat respons belum dapat dihitung. ${teksDemo.join(' ')}`)];
    if (D.cakupan === 'SEMUA' && tr.perUnit.length) {
        bab4.push(tabel('Tingkat respons per unit kerja'),
            ...ldTabel([{ judul: 'No', lebar: 0.45, rata: 'tengah' }, { judul: 'Unit kerja', lebar: 3.4 }, { judul: 'Jumlah staf', lebar: 1.2, rata: 'tengah' }, { judul: 'Responden', lebar: 1.2, rata: 'tengah' }, { judul: 'Tingkat respons', lebar: 1.4, rata: 'tengah' }],
                [...tr.perUnit.map((u, i) => [String(i + 1), u.unit, u.staf ? String(u.staf) : '-', String(u.responden), u.persen == null ? '-' : { teks: lbFmt(u.persen, '%'), warna: tr.target != null && u.persen < tr.target ? 'B42318' : undefined }]),
                 [{ teks: '', gabung: 1 }, { teks: 'Total', tebal: true }, { teks: tr.adaStaf ? String(tr.staf) : '-', tebal: true }, { teks: String(D.responden), tebal: true }, { teks: tr.adaStaf ? lbFmt(tr.persen, '%') : '-', tebal: true }]], { ukuran: 17 }));
    }
    bab4.push(tabel('Profil responden'),
        ...ldTabel([{ judul: 'Karakteristik', lebar: 2.2 }, { judul: 'Kategori', lebar: 3.6 }, { judul: 'Jumlah', lebar: 1, rata: 'tengah' }, { judul: '%', lebar: 1, rata: 'tengah' }],
            ['H4', 'H5', 'H1', 'H2', 'H6', 'H3'].flatMap(id => { const f = D.frekuensi[id]; if (!f || !f.total) return []; return f.baris.map((b, i) => [i === 0 ? { teks: f.judul, tebal: true } : '', b.label.replace(/, saya biasanya.*$/i, ''), String(b.n), lbFmt(b.persen, '%')]); }), { ukuran: 16 }),
        ...gambar(g.H4, 'Distribusi responden berdasarkan posisi/jabatan', 14));

    bab4.push(ldJudul('B. Hasil Survei Keseluruhan', 2),
        ...kalimat(`Budaya keselamatan pasien ${D.cakupan === 'SEMUA' ? nm : 'unit ' + D.cakupan} pada ${D.periode.nama} secara keseluruhan sebesar ${lbFmt(sk.keseluruhan, '%')} dan termasuk kategori ${lbKategoriBudaya(sk.keseluruhan)}. Skor empat komponen budaya ditunjukkan pada tabel dan gambar berikut.`),
        tabel('Skor empat komponen budaya keselamatan'),
        ...ldTabel([{ judul: 'Komponen budaya', lebar: 2.2 }, { judul: 'Dimensi penyusun', lebar: 4.4 }, { judul: '% positif', lebar: 1.2, rata: 'tengah' }, { judul: 'Kategori', lebar: 1.4, rata: 'tengah' }],
            LB_BUDAYA.map(b => [{ teks: b, tebal: true }, LB_DIMENSI.filter(d => d.budaya === b).map(d => d.nama).join('; '), lbTeksSel(sk.budaya[b]), lbKategori(sk.budaya[b])])),
        ...gambar(g.budaya, 'Skor empat komponen budaya keselamatan pasien', 13));
    const fE = D.frekuensi.E1, fG = D.frekuensi.G1;
    if (fE && fE.total) {
        const baik = fE.baris.filter(b => ['Luar Biasa', 'Sangat Baik'].includes(b.label)).reduce((a, b) => a + b.n, 0);
        bab4.push(ldP('Penilaian keseluruhan keselamatan pasien di unit kerja', { tebal: true, setelah: 60, tetapBersama: true }),
            ...kalimat(`Sebanyak ${baik} responden (${lbFmt(lbPersen(baik, fE.total), '%')}) menilai keselamatan pasien di unitnya luar biasa atau sangat baik.`),
            tabel('Penilaian keseluruhan keselamatan pasien (E1)'), ...lbTabelFrekuensi(fE, 'Penilaian'));
    }
    if (fG && fG.total) {
        const nol = (fG.baris.find(b => /^Tidak ada/i.test(b.label)) || { n: 0 }).n;
        bab4.push(ldP('Jumlah laporan insiden yang diisi responden', { tebal: true, setelah: 60, tetapBersama: true }),
            ...kalimat(`Sebanyak ${nol} responden (${lbFmt(lbPersen(nol, fG.total), '%')}) tidak pernah mengisi laporan insiden dalam 12 bulan terakhir.`),
            tabel('Jumlah laporan insiden dalam 12 bulan terakhir (G1)'), ...lbTabelFrekuensi(fG, 'Jumlah laporan'));
    }

    const totPos = sk.dimensi.reduce((a, d) => a + d.positif, 0), totNet = sk.dimensi.reduce((a, d) => a + d.netral, 0), totNeg = sk.dimensi.reduce((a, d) => a + d.negatif, 0), totJml = sk.dimensi.reduce((a, d) => a + d.jumlah, 0);
    bab4.push(ldJudul('C. Distribusi Frekuensi Dimensi Budaya Keselamatan', 2),
        ...kalimat(`Tabel berikut menunjukkan jumlah respons positif, netral, dan negatif pada tiap dimensi. Skor tertinggi dicapai dimensi ${D.terkuat[0].nama} (${lbFmt(D.terkuat[0].skor, '%')}) dan terendah dimensi ${D.terlemah[0].nama} (${lbFmt(D.terlemah[0].skor, '%')}).`),
        tabel('Distribusi frekuensi dimensi budaya keselamatan pasien'),
        ...ldTabel([{ judul: 'No', lebar: 0.45, rata: 'tengah' }, { judul: 'Dimensi', lebar: 3.4 }, { judul: 'Positif (N)', lebar: 0.95, rata: 'tengah' }, { judul: 'Netral (N)', lebar: 0.95, rata: 'tengah' },
                    { judul: 'Negatif (N)', lebar: 0.95, rata: 'tengah' }, { judul: 'Jumlah respons', lebar: 1, rata: 'tengah' }, { judul: '% positif', lebar: 1, rata: 'tengah' }, { judul: 'Kategori', lebar: 1.25, rata: 'tengah' }],
            [...sk.dimensi.map((d, i) => [String(i + 1), d.nama, String(d.positif), String(d.netral), String(d.negatif), String(d.jumlah), lbTeksSel(d.skor), d.kategori]),
             ['', { teks: 'Jumlah', tebal: true }, { teks: String(totPos), tebal: true }, { teks: String(totNet), tebal: true }, { teks: String(totNeg), tebal: true }, { teks: String(totJml), tebal: true }, '', ''],
             ['', { teks: 'Skor keseluruhan (rerata 12 dimensi)', tebal: true }, '', '', '', '', lbTeksSel(sk.keseluruhan), lbKategori(sk.keseluruhan)]], { ukuran: 17 }),
        ...gambar(g.dimensi, `Peringkat 12 dimensi budaya keselamatan pasien${D.banding ? ' dibanding ' + D.banding.nama : ''}`, 16));

    bab4.push(ldJudul('D. Dimensi dan Butir Pertanyaan Terkuat serta Terlemah', 2),
        tabel('Tiga dimensi terkuat dan tiga dimensi prioritas perbaikan'),
        ...ldTabel([{ judul: 'Peringkat', lebar: 0.9, rata: 'tengah' }, { judul: 'Dimensi terkuat', lebar: 3 }, { judul: '%', lebar: 0.9, rata: 'tengah' }, { judul: 'Dimensi prioritas perbaikan', lebar: 3 }, { judul: '%', lebar: 0.9, rata: 'tengah' }],
            [0, 1, 2].map(i => [String(i + 1), D.terkuat[i] ? D.terkuat[i].nama : '-', D.terkuat[i] ? lbTeksSel(D.terkuat[i].skor) : '-', D.terlemah[i] ? D.terlemah[i].nama : '-', D.terlemah[i] ? lbTeksSel(D.terlemah[i].skor) : '-'])),
        tabel('Lima butir pertanyaan dengan respons positif terendah'),
        ...ldTabel([{ judul: 'Kode', lebar: 0.8, rata: 'tengah' }, { judul: 'Pernyataan', lebar: 5 }, { judul: 'Dimensi', lebar: 2.2 }, { judul: '% positif', lebar: 1, rata: 'tengah' }],
            D.butirTerendah.map(b => [b.kode + (b.rw ? ' (RW)' : ''), b.teks, (LB_DIMENSI.find(d => d.butir.includes(b.kode)) || {}).nama || '-', lbTeksSel(lbBulat(b.persen))]), { ukuran: 17 }));

    if (D.banding) {
        bab4.push(ldJudul('E. Perbandingan dengan Survei Sebelumnya', 2),
            ...kalimat(`Skor keseluruhan ${sk.keseluruhan >= D.banding.keseluruhan ? 'naik' : 'turun'} dari ${lbFmt(D.banding.keseluruhan, '%')} pada ${D.banding.nama} (${D.banding.responden} responden) menjadi ${lbFmt(sk.keseluruhan, '%')} pada ${D.periode.nama}.`),
            tabel(`Perbandingan skor dengan ${D.banding.nama}`),
            ...ldTabel([{ judul: 'Budaya / dimensi', lebar: 4 }, { judul: D.banding.nama, lebar: 1.5, rata: 'tengah' }, { judul: D.periode.nama, lebar: 1.5, rata: 'tengah' }, { judul: 'Perubahan', lebar: 1.2, rata: 'tengah' }],
                [[{ teks: 'Skor keseluruhan', tebal: true }, lbFmt(D.banding.keseluruhan, '%'), lbTeksSel(sk.keseluruhan), lbDelta(sk.keseluruhan - D.banding.keseluruhan)],
                 ...LB_BUDAYA.map(b => [{ teks: b, tebal: true }, lbFmt(D.banding.budaya[b], '%'), lbTeksSel(sk.budaya[b]), lbDelta(sk.budaya[b] - D.banding.budaya[b])]),
                 ...sk.dimensi.map(d => [d.nama, lbFmt(D.banding.dimensi[d.kode], '%'), lbTeksSel(d.skor), lbDelta(d.skor - D.banding.dimensi[d.kode])])], { ukuran: 17 }));
    }
    if (D.cakupan === 'SEMUA' && D.perUnit.length > 1) {
        bab4.push(ldJudul(`${D.banding ? 'F' : 'E'}. Skor Budaya Keselamatan per Unit Kerja`, 2),
            ...kalimat('Skor per unit memberi gambaran unit yang memerlukan pendampingan. Hasil unit dengan responden kurang dari 5 orang perlu ditafsirkan dengan hati-hati. Skor 12 dimensi per unit disajikan pada Lampiran C.'),
            tabel('Skor budaya keselamatan per unit kerja'),
            ...ldTabel([{ judul: 'Unit kerja', lebar: 2.6 }, { judul: 'n', lebar: 0.55, rata: 'tengah' }, { judul: 'Kesel.', lebar: 0.9, rata: 'tengah' },
                        ...LB_BUDAYA.map(b => ({ judul: b.replace('Budaya ', ''), lebar: 0.9, rata: 'tengah' })), { judul: 'Dimensi terlemah', lebar: 2.4 }],
                D.perUnit.slice().sort((a, b) => a.keseluruhan - b.keseluruhan).map(u => [u.unit, { teks: String(u.responden), warna: u.responden < 5 ? '9A6700' : undefined }, lbTeksSel(u.keseluruhan),
                    ...LB_BUDAYA.map(b => lbTeksSel(u.budaya[b])), u.terlemah]), { ukuran: 16 }));
    }

    // ---- BAB V ----
    const bab5 = [ldJudul('BAB V\nPEMBAHASAN', 1), ...kalimat(N.pengantar_pembahasan || ''), ldJudul('A. Pembahasan per Dimensi Budaya Keselamatan', 2)];
    sk.dimensi.forEach((d, i) => {
        const n = (N.dimensi || {})[d.kode] || lbNarasiDimensiAturan(D, d);
        bab5.push(ldJudul(`${i + 1}. ${d.nama} (${lbFmt(d.skor, '%')})`, 3),
            ...ldTabel([{ judul: 'Kode', lebar: 0.9, rata: 'tengah' }, { judul: 'Pernyataan', lebar: 6 }, { judul: '% positif', lebar: 1.1, rata: 'tengah' }],
                d.butir.map(k => { const b = sk.butir[k]; return [k + (b.rw ? ' (RW)' : ''), b.teks, lbTeksSel(lbBulat(b.persen))]; }), { ukuran: 16 }),
            ...kalimat(n.teks || ''));
        if (n.tindak_lanjut) bab5.push(ldP([ldTeks('Usulan tindak lanjut: ', { tebal: true }), ldTeks(n.tindak_lanjut)], { indent: 0 }));
    });
    bab5.push(ldJudul('B. Komentar dan Saran Responden', 2));
    const tema = N.tema_komentar || [];
    const saranResp = String(N.saran_responden || '').split('\n').map(s => s.replace(/^[-•*\d.)\s]+/, '').trim()).filter(Boolean);
    if (!tema.length && !saranResp.length) bab5.push(...kalimat(D.komentar.length ? `Terdapat ${D.komentar.length} komentar terbuka dari responden. Komentar telah ditelaah oleh Komite Mutu dan Keselamatan Pasien sebagai masukan program kerja.` : 'Tidak ada komentar terbuka dari responden pada survei ini.'));
    if (tema.length) {
        bab5.push(...kalimat(`Dari ${D.komentar.length} komentar terbuka responden, terdapat beberapa tema utama sebagai berikut.`),
            ...ldTabel([{ judul: 'Tema', lebar: 2 }, { judul: 'Uraian', lebar: 5 }, { judul: 'Frekuensi', lebar: 1.2, rata: 'tengah' }], tema.map(t => [{ teks: t.tema, tebal: true }, t.uraian, t.frekuensi || '-'])));
    }
    if (saranResp.length) bab5.push(ldP('Saran responden yang perlu diperhatikan pimpinan untuk meningkatkan budaya keselamatan pasien:', { setelah: 60 }), ...ldDaftar(saranResp, 'nomor'));

    // ---- BAB VI ----
    const saran = (N.saran || []).filter(s => (s.uraian || '').trim());
    const bab6 = [ldJudul('BAB VI\nKESIMPULAN DAN SARAN', 1), ldJudul('A. Kesimpulan', 2), ...kalimat(N.kesimpulan || ''), ldJudul('B. Saran', 2),
        ...kalimat(`Manajemen ${nm} disarankan mempertahankan program keselamatan pasien yang telah berjalan, menindaklanjuti dimensi yang memerlukan perbaikan secara sistematis di seluruh unit, dan mengevaluasi penerapan budaya keselamatan secara berkelanjutan. Rencana tindak lanjut yang diusulkan:`),
        ...ldTabel([{ judul: 'No', lebar: 0.45, rata: 'tengah' }, { judul: 'Rekomendasi', lebar: 4.6 }, { judul: 'Penanggung jawab', lebar: 2 }, { judul: 'Tenggat', lebar: 1.1, rata: 'tengah' }, { judul: 'Prioritas', lebar: 1, rata: 'tengah' }],
            saran.map((s, i) => [String(i + 1), s.uraian, s.penanggung_jawab || '-', s.tenggat || '-', { teks: s.prioritas || '-', warna: /tinggi/i.test(s.prioritas) ? 'B42318' : undefined, tebal: /tinggi/i.test(s.prioritas) }]), { kosong: 'Belum ada rekomendasi.' }),
        ldJudul('PENUTUP', 1),
        ...kalimat(`Demikian Laporan Hasil Survei Budaya Keselamatan Pasien ${D.periode.nama} ini disusun sebagai bahan evaluasi dan dasar penyusunan program kerja keselamatan pasien. Komite Mutu dan Keselamatan Pasien akan memantau pelaksanaan rencana tindak lanjut dan melaporkannya kepada Direktur.`),
        ...ldTandaTangan(inst, [{ atas: 'Mengetahui,', jabatan: `Direktur ${nm}`, nama: inst.direktur_nama, nip: inst.direktur_nip },
                                { jabatan: 'Ketua Komite Mutu dan Keselamatan Pasien', nama: inst.ketua_komite_nama, nip: inst.ketua_komite_nip }], meta.tanggal)];

    // ---- LAMPIRAN ----
    const lampA = [ldJudul('LAMPIRAN', 1), ldJudul('A. Rekapitulasi Jawaban Kuesioner', 2),
        ...kalimat(`Jumlah jawaban per butir pertanyaan (n = ${D.responden}). STS = sangat tidak setuju, TS = tidak setuju, N = netral, S = setuju, SS = sangat setuju; TP = tidak pernah, J = jarang, K = kadang-kadang, S = sering, SL = selalu. RW = pernyataan negatif yang penilaiannya dibalik.`)];
    LB_BAGIAN.forEach(bg => {
        const kode = Object.keys(LB_BUTIR).filter(k => k[0] === bg.kode);
        const jml = [0, 0, 0, 0, 0];
        lampA.push(ldP(bg.judul, { tebal: true, setelah: 60, sebelum: 120, tetapBersama: true }),
            ...ldTabel([{ judul: 'Kode', lebar: 0.8, rata: 'tengah' }, { judul: 'Pernyataan', lebar: 4.6 }, ...bg.skala.map(s => ({ judul: s, lebar: 0.6, rata: 'tengah' })), { judul: 'n', lebar: 0.6, rata: 'tengah' }, { judul: '% positif', lebar: 0.95, rata: 'tengah' }],
                [...kode.map(k => { const b = sk.butir[k]; b.n.forEach((x, i) => { jml[i] += x; }); return [k + (b.rw ? ' (RW)' : ''), b.teks, ...b.n.map(String), String(b.valid), lbFmt(lbBulat(b.persen), '%')]; }),
                 ['', { teks: 'Jumlah', tebal: true }, ...jml.map(x => ({ teks: String(x), tebal: true })), { teks: String(jml.reduce((a, b) => a + b, 0)), tebal: true }, '']], { ukuran: 15 }));
    });
    lampA.push(ldP('Bagian E, G, dan H', { tebal: true, setelah: 60, sebelum: 120, tetapBersama: true }));
    LB_PERTANYAAN_LAIN.forEach(q => { const f = D.frekuensi[q.id]; lampA.push(ldP(`${q.id}. ${q.judul}`, { tebal: true, ukuran: 20, setelah: 40, tetapBersama: true }), ...lbTabelFrekuensi(f)); });
    const lampB = [ldJudul('B. Pemetaan Dimensi dan Butir Pertanyaan', 2),
        ...ldTabel([{ judul: 'No', lebar: 0.45, rata: 'tengah' }, { judul: 'Dimensi budaya keselamatan pasien', lebar: 3.6 }, { judul: 'Butir kuesioner', lebar: 2.6 }, { judul: 'Komponen budaya', lebar: 1.6 }],
            LB_DIMENSI.map((d, i) => [String(i + 1), d.nama, d.butir.map(k => k + (LB_RW.has(k) ? ' (RW)' : '')).join(', '), d.budaya || '-']))];

    const seksi = [
        { ...ldSeksi(sampul, { sampul: true }) },
        ldSeksi([...pengantar, ...ringkas, ...bab1, ...bab2, ...bab3, ...bab4, ...bab5, ...bab6, ...lampA, ...lampB], { kepala: `Laporan Survei Budaya Keselamatan Pasien — ${lingkup} — ${D.periode.nama}` })
    ];
    if (D.cakupan === 'SEMUA' && D.perUnit.length > 1) {
        const LEBAR_LS = 16838 - 2 * 1417;
        seksi.push(ldSeksi([ldJudul('C. Skor 12 Dimensi per Unit Kerja', 2),
            ldP(`Persentase respons positif per dimensi untuk setiap unit kerja. Warna: hijau ≥ 75%, kuning 50–74,9%, merah < 50%. Kode dimensi: ${LB_DIMENSI.map((d, i) => `${i + 1} = ${d.nama}`).join('; ')}.`, { ukuran: 16 }),
            ...ldTabel([{ judul: 'Unit kerja', lebar: 2.6 }, { judul: 'n', lebar: 0.5, rata: 'tengah' }, ...LB_DIMENSI.map((d, i) => ({ judul: String(i + 1), lebar: 0.62, rata: 'tengah' })), { judul: 'Kesel.', lebar: 0.75, rata: 'tengah' }],
                [...D.perUnit.map(u => [u.unit, String(u.responden), ...LB_DIMENSI.map(d => lbTeksSel(u.dimensi[d.kode])), lbTeksSel(u.keseluruhan)]),
                 [{ teks: D.cakupan === 'SEMUA' ? 'Rumah sakit' : D.cakupan, tebal: true }, { teks: String(D.responden), tebal: true }, ...sk.dimensi.map(d => lbTeksSel(d.skor)), lbTeksSel(sk.keseluruhan)]], { ukuran: 15, lebarTotal: LEBAR_LS })],
            { kepala: `Laporan Survei Budaya Keselamatan Pasien — ${lingkup} — ${D.periode.nama}`, lanskap: true }));
    }
    return ldDokumen(`Laporan Hasil Survei Budaya Keselamatan Pasien ${D.periode.nama}`, seksi);
}
function lbDelta(v) {
    const x = lbBulat(v, 1);
    return { teks: x > 0 ? `▲ +${lbFmt(x)}` : x < 0 ? `▼ ${lbFmt(x)}` : '0', warna: x > 0 ? '0B7A0B' : x < 0 ? 'B42318' : undefined, tebal: x !== 0 };
}

if (typeof module !== 'undefined') module.exports = { lbSusunData, lbSkor, lbKonteksAI, lbNarasiAturan, lbTerapkanAI, lbPeriksaNarasi, lbHimpunanSah, lbDokumen, lbKrejcieMorgan, LB_DIMENSI, LB_BUTIR };
