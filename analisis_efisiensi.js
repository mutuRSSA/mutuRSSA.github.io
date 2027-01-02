// =====================================================================
// analisis_efisiensi.js — analisis efisiensi biaya & sumber daya untuk
// Laporan Terintegrasi TAHUNAN: satu proyek prioritas perbaikan per tahun,
// sebelum vs sesudah perbaikan (STARKES, PMKP 4).
//
//   1. Perhitungan (fungsi murni)      : efHitung, efSusun, efNarasi
//   2. Bab laporan Word                : efBab (memakai laporan_docx.js)
//   3. Tab isian di laporan_komprehensif.html : efMuat, efGambar, efSimpan
//
// Prinsip: harga satuan sebelum = sesudah (harga konstan), jadi selisih biaya
// murni karena perubahan pemakaian sumber daya. Biaya dibandingkan PER LAYANAN
// agar perbedaan jumlah pasien tidak mengaburkan hasil. Setiap harga ditandai
// "data" atau "asumsi" beserta dasarnya.
// =====================================================================

const EF_JENIS = ['SDM', 'Obat', 'Bahan habis pakai', 'Alat medis', 'Sarana & utilitas', 'Lainnya'];
const EF_MENIT_EFEKTIF = 75000;     // menit kerja efektif per orang per tahun (1.250 jam)
const efAngka = v => v === null || v === undefined || String(v).trim() === '' || !isFinite(Number(v)) ? null : Number(v);
const efBulat = (v, d = 2) => v === null ? null : Math.round(v * 10 ** d) / 10 ** d;
const efRp = v => {
    if (v === null || v === undefined) return '-';
    const a = Math.abs(v), t = a.toLocaleString('id-ID', { maximumFractionDigits: a < 100 ? 2 : 0 });
    return `${v < 0 && t !== '0' ? '-' : ''}Rp ${t}`;
};
const efNilai = (v, satuan) => v === null || v === undefined ? '-' : `${Number(v).toLocaleString('id-ID', { maximumFractionDigits: 2 })}${/%|persen/i.test(satuan || '') ? '%' : satuan ? ' ' + satuan : ''}`;
const efBulan = ym => { const m = /^(\d{4})-(\d\d)$/.exec(ym || ''); return m ? `${LAP_BULAN[Number(m[2]) - 1]} ${m[1]}` : '-'; };
const efRentang = (a, b) => a === b ? efBulan(a) : `${efBulan(a)} s.d. ${efBulan(b)}`;

// ---------------------------------------------------------------------
// 1. Perhitungan
// ---------------------------------------------------------------------
function efHitung(e) {
    const kurang = [];
    const v0 = efAngka(e.volume_sebelum), v1 = efAngka(e.volume_sesudah), c0 = efAngka(e.capaian_sebelum), c1 = efAngka(e.capaian_sesudah);
    if (!String(e.proyek || '').trim()) kurang.push('nama proyek');
    if (!e.sebelum_awal || !e.sebelum_akhir || !e.sesudah_awal || !e.sesudah_akhir) kurang.push('periode sebelum & sesudah');
    else if (e.sebelum_awal > e.sebelum_akhir || e.sesudah_awal > e.sesudah_akhir || e.sebelum_akhir >= e.sesudah_awal) kurang.push('urutan periode (sebelum harus berakhir sebelum periode sesudah dimulai)');
    if (!(v0 > 0) || !(v1 > 0)) kurang.push('jumlah layanan per bulan');
    if (c0 === null || c1 === null) kurang.push('capaian mutu sebelum & sesudah');
    const baris = (e.komponen || []).filter(k => String(k.uraian || '').trim());
    if (!baris.length) kurang.push('komponen sumber daya');
    const belum = baris.filter(k => [k.sebelum, k.sesudah, k.harga].some(x => efAngka(x) === null || efAngka(x) < 0));
    if (belum.length) kurang.push(`jumlah/harga pada ${belum.map(k => `"${k.uraian}"`).join(', ')}`);
    const inv = (e.investasi || []).filter(k => String(k.uraian || '').trim());
    const invBelum = inv.filter(k => [k.jumlah, k.harga].some(x => efAngka(x) === null || efAngka(x) < 0));
    if (invBelum.length) kurang.push(`jumlah/harga investasi ${invBelum.map(k => `"${k.uraian}"`).join(', ')}`);
    const tanpaDasar = [...baris, ...inv].filter(k => k.sumber !== 'data' && !String(k.dasar || '').trim());
    if (tanpaDasar.length) kurang.push(`dasar asumsi harga ${tanpaDasar.map(k => `"${k.uraian}"`).join(', ')}`);
    if (kurang.length) return { lengkap: false, kurang };

    const komponen = baris.map(k => {
        const h = Number(k.harga), q0 = Number(k.sebelum), q1 = Number(k.sesudah), perBulan = k.basis === 'bulan';
        const b0 = q0 * h / (perBulan ? v0 : 1), b1 = q1 * h / (perBulan ? v1 : 1);
        return { jenis: k.jenis || 'Lainnya', uraian: String(k.uraian).trim(), satuan: k.satuan || '', basis: perBulan ? 'bulan' : 'layanan', q0, q1, harga: h,
                 sumber: k.sumber === 'data' ? 'data' : 'asumsi', dasar: k.dasar || '', b0, b1 };
    });
    const investasi = inv.map(k => ({ uraian: String(k.uraian).trim(), jumlah: Number(k.jumlah), harga: Number(k.harga), total: Number(k.jumlah) * Number(k.harga), sumber: k.sumber === 'data' ? 'data' : 'asumsi', dasar: k.dasar || '' }));
    const jml = (xs, f) => xs.reduce((a, x) => a + f(x), 0);
    // hitung dengan pengali untuk semua harga asumsi (uji ketahanan)
    const hasilDengan = f => {
        const p = x => x.sumber === 'asumsi' ? f : 1;
        const s0 = jml(komponen, k => k.b0 * p(k)), s1 = jml(komponen, k => k.b1 * p(k)), iv = jml(investasi, k => k.total * p(k));
        const hemat = s0 - s1, hematTahun = hemat * v1 * 12;
        return { s0, s1, investasi: iv, hemat, persen: s0 > 0 ? hemat / s0 * 100 : null, hematBulan: hemat * v1, hematTahun, bersihTahun1: hematTahun - iv,
                 balikModal: iv > 0 && hemat > 0 ? iv / (hemat * v1) : null };
    };
    const d = hasilDengan(1);
    const hematSdm = jml(komponen.filter(k => k.jenis === 'SDM'), k => k.b0 - k.b1) * v1;
    const perJenis = EF_JENIS.map(j => { const xs = komponen.filter(k => k.jenis === j); return xs.length ? { jenis: j, b0: jml(xs, k => k.b0), b1: jml(xs, k => k.b1) } : null; }).filter(Boolean);
    const turun = e.arah === 'turun';
    const mutu = c1 === c0 ? 'tetap' : (c1 > c0) !== turun ? 'membaik' : 'menurun';
    const eps = Math.max(0.005, d.s0 * 1e-6);
    const biaya = Math.abs(d.hemat) <= eps ? 'tetap' : d.hemat > 0 ? 'turun' : 'naik';
    const putusan = mutu === 'menurun' ? (biaya === 'turun' ? 'hemat_mutu_turun' : 'tidak_efisien')
        : biaya === 'turun' ? 'efisien' : mutu === 'membaik' ? (biaya === 'tetap' ? 'efisien' : 'investasi_mutu') : biaya === 'tetap' ? 'tanpa_perubahan' : 'tidak_efisien';
    // Biaya per layanan yang memenuhi standar (hanya untuk capaian persen)
    const persen = /%|persen/i.test(e.satuan || '');
    const sesuai = c => { const p = turun ? 100 - c : c; return persen && p > 0 && p <= 100 ? p / 100 : null; };
    const efektif0 = sesuai(c0) ? d.s0 / sesuai(c0) : null, efektif1 = sesuai(c1) ? d.s1 / sesuai(c1) : null;
    const adaAsumsi = [...komponen, ...investasi].some(k => k.sumber === 'asumsi');
    let uji = null;
    if (adaAsumsi) {
        const r = hasilDengan(0.8), t = hasilDengan(1.2);
        const tanda = x => Math.abs(x.hemat) <= eps ? 0 : Math.sign(x.hemat);
        uji = { rendah: r, tinggi: t, tetap: tanda(r) === tanda(d) && tanda(t) === tanda(d) };
    }
    return { lengkap: true, kurang: [], ...d, komponen, investasiDaftar: investasi, perJenis, hematSdmBulan: hematSdm, hematLainBulan: d.hematBulan - hematSdm,
             mutu, biaya, putusan, efektif0, efektif1, uji, adaAsumsi, v0, v1, c0, c1 };
}

const EF_PUTUSAN = {
    efisien: 'Efisien', investasi_mutu: 'Mutu membaik dengan tambahan biaya', hemat_mutu_turun: 'Biaya turun tetapi mutu menurun',
    tidak_efisien: 'Belum efisien', tanpa_perubahan: 'Tidak ada perubahan'
};
function efKalimatPutusan(h) {
    return { efisien: h.biaya === 'tetap' ? 'Proyek dinilai efisien: mutu membaik dengan biaya per layanan yang sama.' : `Proyek dinilai efisien: biaya per layanan turun dan mutu ${h.mutu === 'membaik' ? 'membaik' : 'tetap terjaga'}.`,
        investasi_mutu: 'Proyek meningkatkan mutu, tetapi memerlukan tambahan biaya per layanan. Tambahan ini perlu dinilai sebagai investasi mutu, bukan penghematan.',
        hemat_mutu_turun: 'Biaya per layanan turun, tetapi capaian mutu menurun. Kondisi ini belum dapat disebut efisien karena penghematan disertai penurunan mutu.',
        tidak_efisien: 'Proyek belum efisien: biaya dan mutu tidak menunjukkan perbaikan yang sepadan, sehingga rancangan perbaikan perlu dievaluasi.',
        tanpa_perubahan: 'Biaya per layanan dan capaian mutu tidak berubah, sehingga dampak proyek belum terlihat.' }[h.putusan];
}
/** Pembahasan berbasis aturan: semua angka dari hasil hitung */
function efNarasi(e, h) {
    const L = e.satuan_layanan || 'pasien', out = [];
    out.push(`Biaya sumber daya yang dianalisis ${h.biaya === 'tetap' ? `tetap ${efRp(h.s1)}` : `berubah dari ${efRp(h.s0)} menjadi ${efRp(h.s1)}`} per ${L}${h.persen !== null && h.biaya !== 'tetap' ? `, atau ${h.hemat > 0 ? 'turun' : 'naik'} ${efNilai(Math.abs(h.persen), '%')}` : ''}. Pada saat yang sama, capaian ${e.indikator || 'mutu'} ${h.mutu === 'tetap' ? `tetap ${efNilai(h.c1, e.satuan)}` : `${h.mutu} dari ${efNilai(h.c0, e.satuan)} menjadi ${efNilai(h.c1, e.satuan)}`}. ${efKalimatPutusan(h)}`);
    const ubah = h.komponen.map(k => ({ ...k, s: k.b0 - k.b1 })).filter(k => Math.abs(k.s) > 0.005).sort((a, b) => Math.abs(b.s) - Math.abs(a.s)).slice(0, 3);
    if (ubah.length) out.push(`Perubahan biaya terbesar berasal dari ${ubah.map(k => `${k.uraian} (${k.s > 0 ? 'turun' : 'naik'} ${efRp(Math.abs(k.s))} per ${L})`).join('; ')}.`);
    if (h.hemat > 0 && h.biaya !== 'tetap') {
        out.push(`Dengan rata-rata ${efNilai(h.v1)} ${L} per bulan, potensi penghematan mencapai ${efRp(h.hematBulan)} per bulan atau ${efRp(h.hematTahun)} bila dipertahankan selama 12 bulan.${h.investasi > 0 ? ` Biaya perbaikan yang dikeluarkan satu kali sebesar ${efRp(h.investasi)}${h.balikModal !== null ? `, setara dengan penghematan selama ${efNilai(h.balikModal)} bulan` : ''}.` : ''}`);
        if (h.hematSdmBulan > 0.005) out.push(`Dari jumlah tersebut, ${efRp(h.hematSdmBulan)} per bulan merupakan nilai waktu kerja SDM. Nilai ini berarti kapasitas kerja yang dapat dialihkan ke pelayanan lain, bukan pengurangan pengeluaran tunai rumah sakit.`);
    } else if (h.biaya === 'naik') out.push(`Tambahan biaya sekitar ${efRp(-h.hematBulan)} per bulan pada volume ${efNilai(h.v1)} ${L} per bulan${h.investasi > 0 ? `, di luar biaya perbaikan satu kali sebesar ${efRp(h.investasi)}` : ''}.`);
    if (h.uji) out.push(h.uji.tetap ? `Sebagian harga memakai asumsi. Bila seluruh harga asumsi 20% lebih rendah atau 20% lebih tinggi, selisih biaya per ${L} berada antara ${efRp(Math.min(h.uji.rendah.hemat, h.uji.tinggi.hemat))} dan ${efRp(Math.max(h.uji.rendah.hemat, h.uji.tinggi.hemat))}, sehingga arah kesimpulan tidak berubah.`
        : 'Sebagian harga memakai asumsi. Arah kesimpulan berubah bila harga asumsi bergeser 20%, sehingga harga tersebut perlu dipastikan dengan data riil sebelum dipakai untuk keputusan.');
    return out;
}
/** Baris tabel -> bagian snapshot laporan. null/undefined = belum diisi */
function efSusun(row) {
    if (!row) return { ada: false };
    const { id, dibuat_pada, ...isi } = row;
    return { ada: true, isi, hasil: efHitung(row) };
}
function efKesiapan(ef) {
    const ok = !!(ef && ef.ada && ef.hasil.lengkap);
    return { judul: 'Analisis efisiensi (laporan tahunan)', status: ok ? 'ok' : 'peringatan',
             detail: ok ? `${ef.isi.proyek}: ${EF_PUTUSAN[ef.hasil.putusan]}.` : !ef || !ef.ada ? 'Belum diisi. Buka tab Efisiensi Biaya.' : `Belum lengkap: ${ef.hasil.kurang.join('; ')}.` };
}
/** Ringkas untuk analis AI (integrasi & eksekutif) */
function efUntukAI(ef) {
    if (!ef || !ef.ada || !ef.hasil.lengkap) return undefined;
    const e = ef.isi, h = ef.hasil;
    return { proyek: e.proyek, indikator: e.indikator, capaian_sebelum: h.c0, capaian_sesudah: h.c1, satuan_layanan: e.satuan_layanan, biaya_per_layanan_sebelum_rp: efBulat(h.s0, 0), biaya_per_layanan_sesudah_rp: efBulat(h.s1, 0),
             penurunan_biaya_persen: efBulat(h.persen, 1), kesimpulan: efKalimatPutusan(h), catatan: h.adaAsumsi ? 'Sebagian harga memakai asumsi; sebutkan bila angka biaya dikutip.' : undefined };
}

// ---------------------------------------------------------------------
// 2. Bab laporan Word
// ---------------------------------------------------------------------
function efBab(ef, romawi) {
    const judul = ldJudul(`BAB ${romawi}\nANALISIS EFISIENSI BIAYA DAN SUMBER DAYA`, 1);
    if (!ef.ada || !ef.hasil.lengkap) return [judul, ldP('Analisis efisiensi terhadap proyek prioritas perbaikan tahun ini belum selesai disusun.', { miring: true })];
    const e = ef.isi, h = ef.hasil, L = e.satuan_layanan;
    const semuaHarga = [...h.komponen.map(k => [k.uraian, `per ${k.satuan || 'satuan'}`, k]), ...h.investasiDaftar.map(k => [`${k.uraian} (investasi)`, 'per satuan', k])];
    const selisih = (a, b) => { const d = b - a; return { teks: `${d > 0 ? '+' : ''}${efRp(d)}`, warna: Math.abs(d) < 0.005 ? undefined : d < 0 ? '0B7A0B' : 'B42318' }; };
    const teks = (label, isi) => String(isi || '').trim() ? [[label, isi]] : [];
    const grafik = lgBatang({ label: h.perJenis.map(j => j.jenis), lebar: 640, tinggi: 270,
        seri: [{ nama: `Sebelum (Rp per ${L})`, data: h.perJenis.map(j => j.b0), warna: LG_NETRAL }, { nama: `Sesudah (Rp per ${L})`, data: h.perJenis.map(j => j.b1), warna: LG_SERI[0] }] });
    return [judul, ldJudul('A. Proyek Prioritas Perbaikan', 2),
        ldP('Analisis dilakukan terhadap satu proyek prioritas perbaikan yang dipilih pada tahun ini, dengan membandingkan biaya dan sumber daya sebelum dan sesudah perbaikan.'),
        ...ldTabel([{ judul: 'Uraian', lebar: 1.6 }, { judul: 'Keterangan', lebar: 5 }], [['Proyek', { teks: e.proyek, tebal: true }], ...teks('Indikator', e.indikator), ...teks('Unit', e.unit), ...teks('Dasar pemilihan', e.alasan), ...teks('Masalah sebelum perbaikan', e.masalah),
            ...teks('Perubahan yang dilakukan', e.perubahan), ['Periode sebelum', efRentang(e.sebelum_awal, e.sebelum_akhir)], ['Periode sesudah', efRentang(e.sesudah_awal, e.sesudah_akhir)], ['Jumlah layanan', `${efNilai(h.v0)} menjadi ${efNilai(h.v1)} ${L} per bulan (rata-rata)`]]),
        ldJudul('B. Metode dan Dasar Harga', 2),
        ...ldParagraf(`Biaya dihitung dari jumlah sumber daya yang dipakai dikalikan harga satuan, lalu dinyatakan per ${L} agar perbedaan jumlah layanan tidak memengaruhi hasil. Harga satuan yang sama dipakai untuk periode sebelum dan sesudah, sehingga selisih biaya hanya mencerminkan perubahan pemakaian sumber daya. Yang dihitung adalah sumber daya yang terkait langsung dengan proses yang diperbaiki, bukan seluruh biaya pelayanan.${h.adaAsumsi ? ' Harga yang tidak tersedia datanya memakai asumsi dengan dasar yang disebutkan pada tabel.' : ''}`),
        ...ldTabel([{ judul: 'Komponen', lebar: 2.6 }, { judul: 'Harga satuan', lebar: 1.8, rata: 'kanan' }, { judul: 'Sumber', lebar: 0.9, rata: 'tengah' }, { judul: 'Dasar harga', lebar: 3 }],
            semuaHarga.map(([u, s, k]) => [u, `${efRp(k.harga)}\n${s}`, k.sumber === 'data' ? 'Data' : 'Asumsi', k.dasar || '-'])),
        ldJudul('C. Pemakaian Sumber Daya dan Biaya', 2),
        ...ldTabel([{ judul: 'Jenis', lebar: 1.1 }, { judul: 'Sumber daya', lebar: 2.1 }, { judul: 'Pemakaian sebelum', lebar: 1.3, rata: 'tengah' }, { judul: 'Pemakaian sesudah', lebar: 1.3, rata: 'tengah' },
                    { judul: `Biaya sebelum per ${L}`, lebar: 1.3, rata: 'kanan' }, { judul: `Biaya sesudah per ${L}`, lebar: 1.3, rata: 'kanan' }, { judul: 'Selisih', lebar: 1.2, rata: 'kanan' }],
            h.komponen.map(k => { const s = `${k.satuan ? ' ' + k.satuan : ''}\nper ${k.basis === 'bulan' ? 'bulan' : L}`; return [k.jenis, k.uraian, efNilai(k.q0) + s, efNilai(k.q1) + s, efRp(k.b0), efRp(k.b1), selisih(k.b0, k.b1)]; })
                .concat([[{ teks: 'Total', tebal: true }, '', '', '', { teks: efRp(h.s0), tebal: true }, { teks: efRp(h.s1), tebal: true }, { ...selisih(h.s0, h.s1), tebal: true }]]), { ukuran: 16 }),
        ...ldGambar(grafik, 14.5, `Gambar ${LAP_ROMAWI_BAB.indexOf(romawi) + 1}.1 Biaya per ${L} menurut jenis sumber daya, sebelum dan sesudah perbaikan`),
        ...(h.investasiDaftar.length ? [ldP('Biaya perbaikan yang dikeluarkan satu kali:', { tebal: true, setelah: 60, tetapBersama: true }),
            ...ldTabel([{ judul: 'Uraian', lebar: 3 }, { judul: 'Jumlah', lebar: 1, rata: 'tengah' }, { judul: 'Harga satuan', lebar: 1.5, rata: 'kanan' }, { judul: 'Total', lebar: 1.5, rata: 'kanan' }],
                h.investasiDaftar.map(k => [k.uraian, efNilai(k.jumlah), efRp(k.harga), efRp(k.total)]).concat([[{ teks: 'Total', tebal: true }, '', '', { teks: efRp(h.investasi), tebal: true }]]), { utuh: true })] : []),
        ldJudul('D. Hasil Analisis Efisiensi', 2),
        ...ldTabel([{ judul: 'Ukuran', lebar: 3.4 }, { judul: 'Sebelum', lebar: 1.4, rata: 'tengah' }, { judul: 'Sesudah', lebar: 1.4, rata: 'tengah' }], [
            [`Capaian ${e.indikator || 'mutu'}`, efNilai(h.c0, e.satuan), efNilai(h.c1, e.satuan)], [`Biaya per ${L}`, efRp(h.s0), efRp(h.s1)],
            ...(h.efektif0 !== null && h.efektif1 !== null ? [[`Biaya per ${L} yang memenuhi standar`, efRp(h.efektif0), efRp(h.efektif1)]] : [])], { utuh: true }),
        ...ldTabel([{ judul: 'Dampak terhadap biaya', lebar: 4 }, { judul: 'Nilai', lebar: 2.2, rata: 'kanan' }], [
            [`${h.hemat < 0 ? 'Tambahan biaya' : 'Penghematan'} per ${L}`, `${efRp(Math.abs(h.hemat))}${h.persen !== null ? ` (${efNilai(Math.abs(h.persen), '%')})` : ''}`],
            [`${h.hemat < 0 ? 'Tambahan biaya' : 'Potensi penghematan'} per bulan`, efRp(Math.abs(h.hematBulan))], ['  - bagian waktu kerja SDM', efRp(h.hemat < 0 ? -h.hematSdmBulan : h.hematSdmBulan)], ['  - bagian bukan SDM', efRp(h.hemat < 0 ? -h.hematLainBulan : h.hematLainBulan)],
            ['Proyeksi 12 bulan', efRp(Math.abs(h.hematTahun))],
            ...(h.investasi > 0 ? [['Biaya perbaikan satu kali', efRp(h.investasi)], [`Manfaat bersih tahun pertama (proyeksi${h.hematSdmBulan > 0.005 ? ', termasuk nilai waktu SDM' : ''})`, efRp(h.bersihTahun1)], [`Waktu balik biaya perbaikan${h.hematSdmBulan > 0.005 ? ' (termasuk nilai waktu SDM)' : ''}`, h.balikModal === null ? '-' : `${efNilai(h.balikModal)} bulan`]] : []),
            [{ teks: 'Penilaian', tebal: true }, { teks: EF_PUTUSAN[h.putusan], tebal: true, warna: h.putusan === 'efisien' ? '0B7A0B' : /tidak|turun/.test(h.putusan) ? 'B42318' : undefined }]], { utuh: true }),
        ...(h.uji ? [ldP('Uji ketahanan asumsi harga:', { tebal: true, setelah: 60, tetapBersama: true }),
            ...ldTabel([{ judul: 'Skenario', lebar: 3 }, { judul: `Selisih biaya per ${L}`, lebar: 1.8, rata: 'kanan' }, { judul: 'Perubahan', lebar: 1.2, rata: 'tengah' }],
                [['Harga asumsi 20% lebih rendah', h.uji.rendah], ['Harga asumsi yang dipakai', h], ['Harga asumsi 20% lebih tinggi', h.uji.tinggi]].map(([n, x]) => [n, `${x.hemat < 0 ? '+' : ''}${efRp(-x.hemat)}`, efNilai(x.persen === null ? null : -x.persen, '%')]), { utuh: true })] : []),
        ldJudul('E. Pembahasan dan Kesimpulan', 2), ...efNarasi(e, h).flatMap(t => ldParagraf(t)), ...ldParagraf(e.kesimpulan)];
}

// ---------------------------------------------------------------------
// 3. Tab isian (laporan_komprehensif.html; memakai lap, snap, bisaUbah)
// ---------------------------------------------------------------------
let efData = null, efTahun = null, efUbah = false;
const EF_KOSONG = tahun => ({ tahun, proyek: '', id_indikator: null, indikator: '', satuan: '%', arah: 'naik', unit: '', alasan: '', masalah: '', perubahan: '', sebelum_awal: '', sebelum_akhir: '', sesudah_awal: '', sesudah_akhir: '',
    satuan_layanan: 'pasien', volume_sebelum: null, volume_sesudah: null, capaian_sebelum: null, capaian_sesudah: null, komponen: [], investasi: [], kesimpulan: '' });
const EF_ANGKA = ['volume_sebelum', 'volume_sesudah', 'capaian_sebelum', 'capaian_sesudah'];

async function efMuat() {
    const tab = document.getElementById('navEfisiensi'), w = document.getElementById('isiEfisiensi'), tahunan = lap.jenis === 'tahunan', tahun = lap.tahun;
    tab.classList.toggle('d-none', !tahunan);
    if (!tahunan) {
        if (tab.querySelector('.active')) bootstrap.Tab.getOrCreateInstance(document.querySelector('[data-bs-target="#tabData"]')).show();
        efData = null; efTahun = null; efUbah = false; return;
    }
    if (efTahun === tahun && efUbah) { efGambar(); return; }     // isian yang belum disimpan dipertahankan
    w.innerHTML = '<div class="text-muted small">Memuat...</div>';
    const { data, error } = await supabaseClient.from('analisis_efisiensi').select('*').eq('tahun', tahun).maybeSingle();
    if (lap.tahun !== tahun || lap.jenis !== 'tahunan') return;
    if (error) { w.innerHTML = `<div class="alert alert-warning small">Data tidak dapat dibaca (${esc(error.message)}). Jalankan migrasi 20261229140000_analisis_efisiensi.sql.</div>`; return; }
    efData = data || EF_KOSONG(tahun); efTahun = tahun; efUbah = false; efGambar();
}
function efGambar() {
    const e = efData, ro = bisaUbah() ? '' : 'disabled', w = document.getElementById('isiEfisiensi');
    if (!e) return;
    const ind = snap ? snap.mutu.indikator.filter(i => !i.tidakLapor && i.nilai !== null) : [];
    const teks = (f, label, o = {}) => `<div class="${o.kol || 'col-md-6'}"><label class="small fw-bold">${label}</label>${o.baris ? `<textarea class="form-control form-control-sm ef" data-f="${f}" rows="${o.baris}" placeholder="${esc(o.ph || '')}" ${ro}>${esc(e[f] || '')}</textarea>`
        : `<input class="form-control form-control-sm ef" data-f="${f}" type="${o.tipe || 'text'}" ${o.tipe === 'number' ? 'step="any"' : ''} placeholder="${esc(o.ph || '')}" value="${esc(e[f] ?? '')}" ${ro}>`}</div>`;
    const sel = (kelas, attr, nilai, opsi) => `<select class="form-select form-select-sm ${kelas}" ${attr} ${ro}>${opsi.map(([v, t]) => `<option value="${esc(v)}" ${String(nilai ?? '') === String(v) ? 'selected' : ''}>${esc(t)}</option>`).join('')}</select>`;
    const inp = (d, i, f, v, o = {}) => `<input class="form-control form-control-sm efb" data-d="${d}" data-i="${i}" data-f="${f}" type="${o.t || 'text'}" ${o.t ? 'step="any" min="0"' : ''} value="${esc(v ?? '')}" placeholder="${esc(o.ph || '')}" ${ro}>`;
    const sumber = (d, i, k) => sel('efb', `data-d="${d}" data-i="${i}" data-f="sumber"`, k.sumber || 'asumsi', [['asumsi', 'Asumsi'], ['data', 'Data']]);
    const hapus = (d, i) => `<button class="btn btn-sm btn-outline-danger" onclick="efHapus('${d}', ${i})" title="Hapus baris" ${ro}><i class="fas fa-trash"></i></button>`;
    w.innerHTML = `<div class="small text-muted mb-2">Pilih <b>satu proyek prioritas perbaikan</b> tahun ini dan bandingkan sumber daya sebelum dan sesudah perbaikan. Bila harga riil tidak tersedia, pakai asumsi dan tuliskan dasarnya; laporan menandai mana yang data dan mana yang asumsi.</div>
        <h6 class="fw-bold">1. Proyek</h6><div class="row g-2 mb-3">
            <div class="col-md-6"><label class="small fw-bold">Indikator proyek</label><select class="form-select form-select-sm" id="efPilihInd" onchange="efPilih(this.value)" ${ro}><option value="">${ind.length ? '— pilih dari laporan —' : '— kompilasi data dulu, atau isi manual —'}</option>
                ${ind.map((i, k) => `<option value="${k}" ${i.id === e.id_indikator && (i.jenis !== 'IMP-Unit' || i.unit === e.unit) ? 'selected' : ''}>[${esc(i.jenis)}] ${esc(i.judul)}${i.jenis === 'IMP-Unit' ? ' — ' + esc(i.unit) : ''}${i.pdsa && i.pdsa.status !== 'belum' ? ' (ada PDSA)' : ''}</option>`).join('')}</select></div>
            ${teks('proyek', 'Nama proyek perbaikan', { ph: 'Misal: Percepatan pelayanan rawat jalan' })}
            ${teks('indikator', 'Indikator mutu')}${teks('unit', 'Unit', { kol: 'col-md-3' })}${teks('satuan', 'Satuan capaian', { kol: 'col-md-1' })}
            <div class="col-md-2"><label class="small fw-bold">Arah target</label>${sel('ef', 'data-f="arah"', e.arah, [['naik', 'Makin tinggi makin baik'], ['turun', 'Makin rendah makin baik']])}</div>
            ${teks('alasan', 'Dasar pemilihan proyek', { baris: 2, kol: 'col-md-4', ph: 'Misal: volume tinggi, keluhan terbanyak' })}${teks('masalah', 'Masalah sebelum perbaikan', { baris: 2, kol: 'col-md-4' })}${teks('perubahan', 'Perubahan yang dilakukan', { baris: 2, kol: 'col-md-4' })}</div>
        <h6 class="fw-bold">2. Periode, jumlah layanan, dan capaian</h6>
        <div class="table-responsive mb-1"><table class="table table-sm small align-middle mb-0" style="min-width:760px"><thead class="table-light"><tr><th></th><th>Bulan awal</th><th>Bulan akhir</th><th>Rata-rata layanan / bulan</th><th>Capaian mutu</th></tr></thead><tbody>
            ${[['sebelum', 'Sebelum perbaikan'], ['sesudah', 'Sesudah perbaikan']].map(([s, n]) => `<tr><td class="fw-bold">${n}</td>${['awal', 'akhir'].map(a => `<td><input type="month" class="form-control form-control-sm ef" data-f="${s}_${a}" value="${esc(e[`${s}_${a}`] || '')}" placeholder="2026-01" ${ro}></td>`).join('')}
                <td><input type="number" step="any" min="0" class="form-control form-control-sm ef" data-f="volume_${s}" value="${esc(e['volume_' + s] ?? '')}" ${ro}></td><td><input type="number" step="any" class="form-control form-control-sm ef" data-f="capaian_${s}" value="${esc(e['capaian_' + s] ?? '')}" ${ro}></td></tr>`).join('')}</tbody></table></div>
        <div class="d-flex gap-2 align-items-end flex-wrap mb-3"><div><label class="small fw-bold">Satuan layanan</label><input class="form-control form-control-sm ef" data-f="satuan_layanan" value="${esc(e.satuan_layanan || '')}" placeholder="pasien / resep / tindakan" ${ro}></div>
            <button class="btn btn-sm btn-outline-secondary" onclick="efAmbilCapaian()" ${ro}><i class="fas fa-calculator me-1"></i> Ambil capaian dari laporan</button></div>
        <h6 class="fw-bold">3. Sumber daya yang dipakai</h6>
        <div class="table-responsive mb-1"><table class="table table-sm small align-middle mb-0" style="min-width:1180px"><thead class="table-light"><tr><th style="width:130px">Jenis</th><th style="width:190px">Uraian</th><th style="width:90px">Satuan</th><th style="width:120px">Dihitung per</th><th style="width:90px">Sebelum</th><th style="width:90px">Sesudah</th><th style="width:150px">Harga satuan (Rp)</th><th style="width:95px">Sumber</th><th>Dasar harga</th><th></th></tr></thead><tbody>
            ${e.komponen.map((k, i) => `<tr><td>${sel('efb', `data-d="komponen" data-i="${i}" data-f="jenis"`, k.jenis, EF_JENIS.map(j => [j, j]))}</td><td>${inp('komponen', i, 'uraian', k.uraian)}</td><td>${inp('komponen', i, 'satuan', k.satuan)}</td>
                <td>${sel('efb', `data-d="komponen" data-i="${i}" data-f="basis"`, k.basis || 'layanan', [['layanan', 'layanan'], ['bulan', 'bulan']])}</td><td>${inp('komponen', i, 'sebelum', k.sebelum, { t: 'number' })}</td><td>${inp('komponen', i, 'sesudah', k.sesudah, { t: 'number' })}</td>
                <td><div class="input-group input-group-sm">${inp('komponen', i, 'harga', k.harga, { t: 'number' })}${k.jenis === 'SDM' ? `<button class="btn btn-outline-secondary" onclick="efGaji(${i})" title="Hitung harga per menit dari penghasilan" ${ro}><i class="fas fa-user-clock"></i></button>` : ''}</div></td>
                <td>${sumber('komponen', i, k)}</td><td>${inp('komponen', i, 'dasar', k.dasar, { ph: 'Misal: harga e-katalog, kuitansi' })}</td><td>${hapus('komponen', i)}</td></tr>`).join('') || '<tr><td colspan="10" class="text-muted">Belum ada baris.</td></tr>'}</tbody></table></div>
        <div class="d-flex gap-2 mb-1 flex-wrap"><button class="btn btn-sm btn-outline-primary" onclick="efTambah('komponen')" ${ro}><i class="fas fa-plus me-1"></i> Tambah sumber daya</button>
            ${e.komponen.length ? '' : `<button class="btn btn-sm btn-outline-secondary" onclick="efContoh()" ${ro}>Isi contoh susunan baris</button>`}</div>
        <div class="small text-muted mb-3">Untuk SDM, isi menit kerja per layanan. Tombol <i class="fas fa-user-clock"></i> menghitung harga per menit dari penghasilan bulanan.</div>
        <h6 class="fw-bold">4. Biaya perbaikan satu kali (boleh kosong)</h6>
        <div class="table-responsive mb-1"><table class="table table-sm small align-middle mb-0" style="min-width:820px"><thead class="table-light"><tr><th>Uraian</th><th style="width:100px">Jumlah</th><th style="width:150px">Harga satuan (Rp)</th><th style="width:95px">Sumber</th><th>Dasar harga</th><th></th></tr></thead><tbody>
            ${e.investasi.map((k, i) => `<tr><td>${inp('investasi', i, 'uraian', k.uraian, { ph: 'Misal: pelatihan, perangkat, cetak SOP' })}</td><td>${inp('investasi', i, 'jumlah', k.jumlah, { t: 'number' })}</td><td>${inp('investasi', i, 'harga', k.harga, { t: 'number' })}</td><td>${sumber('investasi', i, k)}</td><td>${inp('investasi', i, 'dasar', k.dasar)}</td><td>${hapus('investasi', i)}</td></tr>`).join('') || '<tr><td colspan="6" class="text-muted">Belum ada baris.</td></tr>'}</tbody></table></div>
        <button class="btn btn-sm btn-outline-primary mb-3" onclick="efTambah('investasi')" ${ro}><i class="fas fa-plus me-1"></i> Tambah biaya perbaikan</button>
        <h6 class="fw-bold">5. Hasil</h6><div id="efHasil" class="mb-3"></div>
        ${teks('kesimpulan', 'Catatan / kesimpulan tambahan Komite (opsional)', { baris: 3, kol: 'mb-2' })}
        <button class="btn btn-success fw-bold" id="efBtnSimpan" onclick="efSimpan()" ${ro}><i class="fas fa-save me-1"></i> Simpan analisis efisiensi</button>`;
    w.querySelectorAll('.ef').forEach(x => x.addEventListener('input', () => { const f = x.dataset.f; e[f] = EF_ANGKA.includes(f) ? efAngka(x.value) : x.value; efUbah = true; efGambarHasil(); }));
    w.querySelectorAll('.efb').forEach(x => x.addEventListener('input', () => {
        const f = x.dataset.f; e[x.dataset.d][x.dataset.i][f] = ['sebelum', 'sesudah', 'harga', 'jumlah'].includes(f) ? efAngka(x.value) : x.value; efUbah = true;
        if (f === 'jenis') efGambar(); else efGambarHasil();
    }));
    efGambarHasil();
}
function efGambarHasil() {
    const h = efHitung(efData), w = document.getElementById('efHasil'), L = esc(efData.satuan_layanan || 'layanan');
    if (!h.lengkap) { w.innerHTML = `<div class="alert alert-warning small mb-0">Belum lengkap: ${h.kurang.map(esc).join('; ')}.</div>`; return; }
    const kartu = (j, n, k) => `<div class="col-6 col-md-3"><div class="kotak-angka"><div class="small text-muted">${j}</div><div class="nilai" style="font-size:1.1rem">${n}</div><div class="small text-muted">${k || ''}</div></div></div>`;
    w.innerHTML = `<div class="row g-2 mb-2">${kartu(`Biaya per ${L}`, `${efRp(h.s0)} → ${efRp(h.s1)}`, h.persen === null ? '' : `${h.hemat < 0 ? 'naik' : 'turun'} ${efNilai(Math.abs(h.persen), '%')}`)}
        ${kartu('Capaian mutu', `${esc(efNilai(h.c0, efData.satuan))} → ${esc(efNilai(h.c1, efData.satuan))}`, h.mutu)}
        ${kartu(h.hemat < 0 ? 'Tambahan biaya per bulan' : 'Potensi hemat per bulan', efRp(Math.abs(h.hematBulan)), `nilai waktu SDM ${efRp(Math.abs(h.hematSdmBulan))}`)}
        ${kartu('Penilaian', EF_PUTUSAN[h.putusan], h.investasi > 0 ? `biaya perbaikan ${efRp(h.investasi)}` : '')}</div>
        <div class="border rounded p-2 small bg-light">${efNarasi(efData, h).map(t => `<p class="mb-1">${esc(t)}</p>`).join('')}</div>`;
}
window.efTambah = function(d) { efData[d].push(d === 'komponen' ? { jenis: 'SDM', uraian: '', satuan: 'menit', basis: 'layanan', sebelum: null, sesudah: null, harga: null, sumber: 'asumsi', dasar: '' } : { uraian: '', jumlah: 1, harga: null, sumber: 'asumsi', dasar: '' }); efUbah = true; efGambar(); };
window.efHapus = function(d, i) { efData[d].splice(i, 1); efUbah = true; efGambar(); };
window.efContoh = function() {
    efData.komponen = [['SDM', 'Waktu perawat', 'menit'], ['SDM', 'Waktu dokter', 'menit'], ['SDM', 'Waktu petugas administrasi', 'menit'], ['Bahan habis pakai', 'Formulir / kertas', 'lembar']]
        .map(([jenis, uraian, satuan]) => ({ jenis, uraian, satuan, basis: 'layanan', sebelum: null, sesudah: null, harga: null, sumber: 'asumsi', dasar: '' }));
    efUbah = true; efGambar();
};
window.efPilih = function(k) {
    if (k === '') return;
    const i = snap.mutu.indikator.filter(x => !x.tidakLapor && x.nilai !== null)[Number(k)], e = efData, ps = i.pdsa || {};
    e.id_indikator = i.id; e.indikator = i.judul; e.satuan = /%|persen/i.test(i.satuan || '') ? '%' : (i.satuan || ''); e.arah = lapArahKecil(i.arah) ? 'turun' : 'naik'; e.unit = i.unit === 'RS' ? 'Rumah sakit' : i.unit;
    if (!e.proyek) e.proyek = `Perbaikan ${i.judul}`;
    if (!e.masalah && ps.masalah) e.masalah = ps.masalah + (ps.akar ? ` Akar masalah: ${ps.akar}` : '');
    if (!e.perubahan && ps.rencana) e.perubahan = ps.rencana;
    e.capaian_sebelum = null; e.capaian_sesudah = null; efUbah = true; efGambar();
};
/** Capaian gabungan rentang bulan: ΣN/ΣD (rata-rata untuk indikator indeks), sama dengan laporan */
function efCapaianRentang(i, tahun, awal, akhir) {
    if (!awal || !akhir || awal > akhir || Number(awal.slice(0, 4)) !== tahun || Number(akhir.slice(0, 4)) !== tahun) return null;
    const xs = []; for (let b = Number(awal.slice(5)); b <= Number(akhir.slice(5)); b++) if (i.bulan[b]) xs.push(i.bulan[b]);
    if (!xs.length) return null;
    const D = xs.reduce((a, x) => a + (x.d || 0), 0);
    return i.rata || !D ? lapBulat(xs.reduce((a, x) => a + x.c, 0) / xs.length) : hitungCapaianND(xs.reduce((a, x) => a + (x.n || 0), 0), D, i.satuan);
}
window.efAmbilCapaian = function() {
    const e = efData, i = snap && snap.mutu.indikator.find(x => x.id === e.id_indikator && (x.jenis !== 'IMP-Unit' || x.unit === e.unit));
    if (!i) { Swal.fire('Pilih indikator dulu', 'Pilih indikator proyek dari daftar laporan (kompilasi data bila daftarnya kosong).', 'info'); return; }
    const a = efCapaianRentang(i, snap.periode.tahun, e.sebelum_awal, e.sebelum_akhir), b = efCapaianRentang(i, snap.periode.tahun, e.sesudah_awal, e.sesudah_akhir);
    if (a !== null) e.capaian_sebelum = a; if (b !== null) e.capaian_sesudah = b;
    efUbah = true; efGambar();
    if (a === null || b === null) Swal.fire('Sebagian tidak terisi', `Capaian ${a === null ? 'sebelum' : ''}${a === null && b === null ? ' dan ' : ''}${b === null ? 'sesudah' : ''} tidak ditemukan. Isi bulan pada tahun ${snap.periode.tahun} yang ada datanya, atau ketik capaiannya manual.`, 'info');
};
window.efGaji = async function(i) {
    const t = await Swal.fire({ title: 'Harga per menit kerja', input: 'number', inputLabel: 'Penghasilan rata-rata per bulan (Rp)', inputAttributes: { min: 1, step: 'any' }, showCancelButton: true, confirmButtonText: 'Hitung', cancelButtonText: 'Batal',
        html: `<div class="small">Dibagi menit kerja efektif ${EF_MENIT_EFEKTIF.toLocaleString('id-ID')} menit per tahun (1.250 jam).</div>`, inputValidator: v => Number(v) > 0 ? undefined : 'Isi angka lebih dari 0.' });
    if (!t.isConfirmed) return;
    const k = efData.komponen[i], g = Number(t.value);
    k.harga = efBulat(g * 12 / EF_MENIT_EFEKTIF); k.satuan = 'menit';
    k.dasar = `Penghasilan ${efRp(g)} per bulan x 12 ÷ ${EF_MENIT_EFEKTIF.toLocaleString('id-ID')} menit kerja efektif per tahun`;
    efUbah = true; efGambar();
};
window.efSimpan = async function() {
    const e = efData, h = efHitung(e);
    if (!bisaUbah()) return;
    if (String(e.proyek || '').trim().length < 3) { Swal.fire('Belum lengkap', 'Isi nama proyek perbaikan.', 'warning'); return; }
    const btn = document.getElementById('efBtnSimpan'); btn.disabled = true;
    const { id, dibuat_pada, ...isi } = e;
    Object.keys(isi).forEach(k => { if (typeof isi[k] === 'string') isi[k] = isi[k].trim() || null; });
    isi.arah = isi.arah || 'naik'; isi.satuan_layanan = isi.satuan_layanan || 'pasien'; isi.diperbarui_pada = new Date().toISOString();
    try {
        const { data, error } = await supabaseClient.from('analisis_efisiensi').upsert(isi, { onConflict: 'tahun' }).select().single();
        if (error) throw error;
        efData = data; efUbah = false;
        // Salin ke snapshot draf agar langsung masuk laporan tanpa kompilasi ulang
        if (lap.id && snap) {
            const ef = efSusun(data), cek = efKesiapan(ef), baru = { ...snap, efisiensi: ef, kesiapan: (snap.kesiapan || []).filter(k => k.judul !== cek.judul).concat([cek]) };
            const r = await supabaseClient.from('laporan_periodik').update({ data: baru }).eq('id', lap.id).select().single();
            if (r.error) throw r.error;
            lap = r.data; snap = lap.data; gambarInfo(); gambarData();
        }
        efGambar();
        Swal.fire(h.lengkap ? 'Tersimpan' : 'Tersimpan sebagai draf', h.lengkap ? (snap ? 'Bab Analisis Efisiensi sudah masuk ke laporan.' : 'Bab ini masuk ke laporan saat data dikompilasi.') : `Masih perlu dilengkapi: ${h.kurang.map(esc).join('; ')}.`, h.lengkap ? 'success' : 'info');
    } catch (x) { Swal.fire('Gagal', esc(x.message || String(x)), 'error'); }
    finally { const b = document.getElementById('efBtnSimpan'); if (b) b.disabled = !bisaUbah(); }
};

if (typeof module !== 'undefined') module.exports = { efHitung, efNarasi, efSusun, efKesiapan, efUntukAI };
