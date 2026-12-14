// =====================================================================
// arsip_excel.js — Arsip Data Mentah Tahunan (Excel) untuk Pusat Kontrol Database.
//
// Satu workbook berisi seluruh data mentah satu tahun dalam bentuk yang mudah dibaca:
//   Info · Capaian Indikator · satu sheet per formulir mutu (judul kolom = label Form Builder)
//   · Insiden · Tindak Lanjut Insiden · Risiko · Tindakan Risiko · Review Risiko
//   · PDSA · FMEA · Validasi Data · Survei Budaya · Kamus Survei
// Data mutu diambil dari tabel aktif; bila tahun itu sudah Tutup Tahun, dari tabel cadangan
// (data_mutu_harian_arsip) dan ringkasan beku (arsip_capaian_mutu).
// Butuh: XLSX (SheetJS), config.js (supabaseClient, ambilSemuaBaris, ambilInstitusi),
//        engine_mutu.js (susunRingkasanDariHasil); laporan_budaya.js (opsional, teks butir survei).
// =====================================================================

const AX_BULAN = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
const AX_MAKS_SEL = 32000;   // batas isi sel Excel 32.767 karakter

// Label kolom yang sudah dikenal; selebihnya dari nama kolom (snake_case -> kalimat)
const AX_LABEL = {
    unit_kerja: 'Unit kerja', bulan: 'Bulan', tahun: 'Tahun', id_indikator: 'ID formulir/indikator', id_form: 'ID formulir',
    waktu_insiden: 'Waktu insiden', waktu_lapor: 'Waktu lapor', jenis_insiden: 'Jenis insiden', grading_risiko: 'Grading',
    skor_dampak: 'Skor dampak', skor_probabilitas: 'Skor probabilitas', lokasi_kejadian: 'Tempat kejadian', unit_pelapor: 'Unit pelapor',
    nama_pelapor: 'Nama pelapor', nama_pasien: 'Nama pasien', no_rm: 'No. RM', tindakan_segera: 'Tindakan segera', pelaksana_tindakan: 'Tindakan dilakukan oleh',
    status_investigasi: 'Status penanganan', jenis_investigasi: 'Jenis investigasi', batas_investigasi: 'Batas investigasi',
    lapor_eksternal_pada: 'Dilaporkan ke KNKP', lapor_eksternal_nomor: 'Nomor laporan KNKP',
    umur_tahun: 'Umur (tahun)', umur_bulan: 'Umur (bulan)', umur_hari: 'Umur (hari)', jenis_kelamin: 'Jenis kelamin', penanggung_biaya: 'Penanggung biaya',
    tgl_pelayanan: 'Tanggal pelayanan', terjadi_pada_pasien: 'Insiden terjadi pada pasien', menyangkut_pasien: 'Insiden menyangkut pasien',
    unit_penyebab: 'Unit penyebab', pelapor_pertama: 'Pelapor pertama', pernah_terjadi_sebelumnya: 'Pernah terjadi di unit lain', tindakan_pencegahan: 'Tindakan pencegahan',
    tipe_insiden: 'Tipe insiden', tipe_harm: 'Tipe harm', masalah_cmp: 'Masalah CMP', masalah_sdp: 'Masalah SDP', penyebab_langsung: 'Penyebab langsung',
    akar_masalah: 'Akar masalah', root_cause_select: 'Kategori akar masalah', orang_terlibat: 'Orang terlibat', proses_pelayanan: 'Proses pelayanan',
    faktor_kontributor: 'Faktor kontributor', mitigasi_pasien: 'Mitigasi untuk pasien', mitigasi_fasyankes: 'Mitigasi untuk fasyankes', mitigasi_faktor: 'Mitigasi faktor penyebab',
    cara_mendeteksi: 'Cara mendeteksi', dampak_fasyankes: 'Dampak pada fasyankes', rekomendasi: 'Rekomendasi', tindakan_dilakukan: 'Tindakan yang akan dilakukan',
    pj_tindakan: 'Penanggung jawab tindakan', tenggat_tindakan: 'Tenggat tindakan', pembelajaran: 'Pembelajaran', safety_alert: 'Safety alert',
    tanggal_investigasi: 'Tanggal investigasi', tanggal_diperbarui: 'Diperbarui', tindakan: 'Tindakan', pic: 'PIC', tenggat: 'Tenggat', status: 'Status',
    bukti: 'Bukti', dibuat_pada: 'Dibuat pada', selesai_pada: 'Selesai pada', diperbarui_pada: 'Diperbarui pada', tanggal_dibuat: 'Tanggal dibuat',
    judul_indikator: 'Indikator', periode_analisis: 'Periode analisis', fase_saat_ini: 'Fase PDSA', profesi: 'Profesi', timestamp: 'Waktu kirim'
};
const axLabel = k => AX_LABEL[k] || (String(k).charAt(0).toUpperCase() + String(k).slice(1)).replace(/_/g, ' ');
const AX_TGL_ISO = /^\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$/;

// Nilai sel yang mudah dibaca: tanggal -> Date, objek/array -> teks, gambar base64 dibuang
function axNilai(v) {
    if (v === null || v === undefined) return '';
    if (typeof v === 'number' || typeof v === 'boolean') return typeof v === 'boolean' ? (v ? 'Ya' : 'Tidak') : v;
    if (typeof v === 'string') {
        if (/^data:[a-z]+\/[a-z0-9.+-]+;base64,/i.test(v)) return '(berkas/gambar tidak disertakan)';
        if (AX_TGL_ISO.test(v.trim())) { const d = new Date(v.trim().length === 10 ? v.trim() + 'T00:00:00' : v.trim()); if (!isNaN(d)) return d; }
        return v.length > AX_MAKS_SEL ? v.slice(0, AX_MAKS_SEL) + ' …(terpotong)' : v;
    }
    if (Array.isArray(v)) {
        if (!v.length) return '';
        if (v.every(x => x === null || typeof x !== 'object')) return v.filter(x => x !== null && x !== '').join(', ');
        return axNilai(v.map((x, i) => `${i + 1}) ` + Object.entries(x || {}).filter(([, y]) => y !== '' && y != null).map(([k, y]) => `${axLabel(k)}: ${y}`).join('; ')).join('\n'));
    }
    return axNilai(JSON.stringify(v));
}
// Ratakan satu baris: objek bertingkat menjadi kolom "Awalan: label"
function axRatakan(row, awalanObjek = {}, buang = []) {
    const out = {};
    Object.entries(row || {}).forEach(([k, v]) => {
        if (buang.includes(k)) return;
        if (v && typeof v === 'object' && !Array.isArray(v) && awalanObjek[k] !== undefined) {
            Object.entries(v).forEach(([k2, v2]) => { out[`${awalanObjek[k]}${axLabel(k2)}`] = axNilai(v2); });
        } else out[axLabel(k)] = axNilai(v);
    });
    return out;
}
// Daftar objek -> sheet (kolom = gabungan semua kunci, urutan pertama muncul)
function axSheetDariObjek(rows, depan = []) {
    const kolom = [...depan];
    rows.forEach(r => Object.keys(r).forEach(k => { if (!kolom.includes(k)) kolom.push(k); }));
    return axSheetDariAoa([kolom, ...rows.map(r => kolom.map(k => r[k] === undefined ? '' : r[k]))]);
}
function axSheetDariAoa(aoa) {
    const ws = XLSX.utils.aoa_to_sheet(aoa, { cellDates: true, dateNF: 'dd/mm/yyyy hh:mm' });
    const lebar = (aoa[0] || []).map((_, c) => {
        let m = 8;
        for (let r = 0; r < Math.min(aoa.length, 300); r++) {
            const v = aoa[r][c];
            const t = v instanceof Date ? 16 : String(v ?? '').split('\n')[0].length;
            m = Math.max(m, Math.min(t, 60));
        }
        return { wch: m + 2 };
    });
    ws['!cols'] = lebar;
    if (aoa.length > 1 && aoa[0].length) ws['!autofilter'] = { ref: XLSX.utils.encode_range({ s: { r: 0, c: 0 }, e: { r: aoa.length - 1, c: aoa[0].length - 1 } }) };
    return ws;
}
function axNamaSheet(nama, sudah) {
    let n = String(nama).replace(/[\[\]:*?\/\\]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 31) || 'Sheet';
    let i = 2, dasar = n;
    while (sudah.has(n.toLowerCase())) { const akhir = ` (${i++})`; n = dasar.slice(0, 31 - akhir.length) + akhir; }
    sudah.add(n.toLowerCase());
    return n;
}
// Tahun sebuah baris dari kolom tanggal yang tersedia
function axTahunBaris(r, kolom) {
    for (const k of kolom) {
        const v = r[k];
        if (v === null || v === undefined || v === '') continue;
        if (typeof v === 'number') return v;
        const m = /^(\d{4})/.exec(String(v));
        if (m) return Number(m[1]);
    }
    return null;
}
async function axAmbil(tabel, urut, filter) {
    const data = await ambilSemuaBaris(() => { let q = supabaseClient.from(tabel).select('*'); if (filter) q = filter(q); return urut ? q.order(urut) : q; });
    return data || [];
}
const axTimeout = e => e && (e.code === '57014' || /statement timeout/i.test(e.message || ''));

/**
 * Capaian indikator satu tahun dari mesin rumus database, dihitung PER BULAN
 * (satu panggilan setahun penuh melewati batas waktu query Supabase, kode 57014).
 * Bila satu bulan masih terlalu berat, bulan itu dipecah lagi per unit kerja.
 * Dipakai arsip Excel dan Tutup Tahun.
 */
async function hitungCapaianTahunan(tahun, log = () => {}) {
    return hitungCapaianMutu(tahun, null, { log: m => log('   ' + m) });   // config.js
}

function axPecahKronologi(t) {
    const m = /^\s*Insiden:\s*([\s\S]*?)\n\s*\n\s*Kronologis:\s*\n?([\s\S]*)$/i.exec(String(t || ''));
    return m ? { insiden: m[1].trim(), kronologis: m[2].trim() } : { insiden: '', kronologis: String(t || '').trim() };
}

/**
 * Susun & unduh workbook arsip satu tahun.
 * opsi.log(pesan) untuk menulis ke terminal; kembali { namaBerkas, sheet: [{nama, baris}] , peringatan: [] }
 */
async function unduhArsipTahunExcel(tahun, opsi = {}) {
    const log = opsi.log || (() => {});
    const wb = XLSX.utils.book_new();
    const namaSheet = new Set(['info']);
    const daftar = [], peringatan = [];
    const tambah = (nama, ws, jml, ket) => { const n = axNamaSheet(nama, namaSheet); XLSX.utils.book_append_sheet(wb, ws, n); daftar.push({ nama: n, baris: jml, ket: ket || '' }); };
    const aman = async (judul, fn) => { try { await fn(); } catch (e) {
        console.error(judul, e);
        const pesan = axTimeout(e) ? 'waktu query database habis (data terlalu besar)' : (e.message || String(e));
        peringatan.push(`${judul}: ${pesan}`); log(`⚠️ ${judul} dilewati: ${pesan}`); } };

    // ---------------- Data mutu ----------------
    let sumberMutu = 'data_mutu_harian';
    await aman('Data mutu', async () => {
        log(`Arsip Excel: membaca data mutu tahun ${tahun}...`);
        const perBulan = async tabel => { const out = []; for (let b = 1; b <= 12; b++) out.push(...await axAmbil(tabel, 'id', q => q.eq('tahun', tahun).eq('bulan', b))); return out; };
        let mutu = await perBulan('data_mutu_harian');
        if (!mutu.length) {
            const arsip = await perBulan('data_mutu_harian_arsip').catch(() => []);
            if (arsip.length) { mutu = arsip; sumberMutu = 'data_mutu_harian_arsip'; log(`   Tahun ${tahun} sudah Tutup Tahun: data diambil dari tabel cadangan.`); }
        }
        const formulir = await axAmbil('setup_formulir', 'id_form');
        const kolomForm = new Map(formulir.map(f => [f.id_form, Array.isArray(f.kolom) ? f.kolom : []]));
        const namaForm = new Map(formulir.map(f => [f.id_form, f.nama_form || f.judul_form || f.nama || '']));
        const perForm = new Map();
        mutu.forEach(r => { const k = r.id_indikator || r.id_form || '(tanpa formulir)'; if (!perForm.has(k)) perForm.set(k, []); perForm.get(k).push(r); });
        const urutForm = [...perForm.keys()].sort((a, b) => String(a).localeCompare(String(b), 'id', { numeric: true }));
        urutForm.forEach(idForm => {
            const rows = perForm.get(idForm).slice().sort((a, b) => (a.bulan - b.bulan) || String(a.unit_kerja).localeCompare(String(b.unit_kerja), 'id'));
            const kol = kolomForm.get(idForm) || [];
            const nKolom = Math.max(kol.length, ...rows.map(r => Array.isArray(r.data_input) ? r.data_input.length : 0));
            const judul = Array.from({ length: nKolom }, (_, i) => kol[i] ? `${kol[i].judul || 'Kolom ' + (i + 1)}${kol[i].sembunyi ? ' (tersembunyi)' : ''}` : `Kolom ${i + 1} (tidak ada di formulir)`);
            const lain = [...new Set(rows.flatMap(r => Object.keys(r)))].filter(k => !['data_input', 'unit_kerja', 'bulan', 'tahun', 'id_indikator'].includes(k));
            const aoa = [['No', 'Unit kerja', 'Bulan', 'Tahun', ...judul, ...lain.map(axLabel)],
                ...rows.map((r, i) => [i + 1, r.unit_kerja || '', AX_BULAN[(r.bulan || 1) - 1] || r.bulan, r.tahun,
                    ...Array.from({ length: nKolom }, (_, c) => axNilai((Array.isArray(r.data_input) ? r.data_input : [])[c])), ...lain.map(k => axNilai(r[k]))])];
            const nm = namaForm.get(idForm);
            tambah(`Mutu ${idForm}${nm ? ' ' + nm : ''}`, axSheetDariAoa(aoa), rows.length, `Formulir ${idForm}${nm ? ' — ' + nm : ''}`);
        });
        log(`   ${mutu.length} baris data mutu dari ${urutForm.length} formulir.`);
    });

    // ---------------- Capaian indikator ----------------
    let capaian = [];
    await aman('Capaian indikator', async () => {
        log('Arsip Excel: menyusun capaian indikator...');
        const master = await axAmbil('master_indikator', 'id_indikator');
        if (sumberMutu === 'data_mutu_harian') {
            const hasil = await hitungCapaianTahunan(tahun, log);
            capaian = typeof susunRingkasanDariHasil === 'function' ? susunRingkasanDariHasil(tahun, master, hasil || []) : [];
        }
        if (!capaian.length) capaian = await axAmbil('arsip_capaian_mutu', null, q => q.eq('tahun', tahun)).catch(() => []);
        const kat = new Map(master.map(m => [m.id_indikator, m.kategori_indikator]));
        capaian.sort((a, b) => String(a.kategori_indikator || kat.get(a.id_indikator) || '').localeCompare(String(b.kategori_indikator || kat.get(b.id_indikator) || '')) ||
            String(a.judul_indikator).localeCompare(String(b.judul_indikator), 'id') || String(a.unit_pelaksana).localeCompare(String(b.unit_pelaksana), 'id') || a.bulan - b.bulan);
        const aoa = [['Kategori', 'Indikator', 'Unit', 'Bulan', 'Numerator', 'Denominator', 'Capaian', 'Satuan', 'Target', 'Tercapai'],
            ...capaian.map(c => [c.kategori_indikator || kat.get(c.id_indikator) || '', c.judul_indikator || '', c.unit_pelaksana || c.unit_kerja || '', AX_BULAN[(c.bulan || 1) - 1] || c.bulan,
                Number(c.numerator) || 0, Number(c.denominator) || 0, c.capaian === null || c.capaian === undefined ? '' : Number(c.capaian), c.satuan || '',
                c.target === null || c.target === undefined ? '' : Number(c.target), c.is_tercapai === true ? 'Ya' : c.is_tercapai === false ? 'Tidak' : '-'])];
        tambah('Capaian Indikator', axSheetDariAoa(aoa), capaian.length, sumberMutu === 'data_mutu_harian' ? 'Dihitung mesin rumus database' : 'Ringkasan beku Tutup Tahun');
    });

    // ---------------- Insiden ----------------
    let idInsiden = new Set();
    await aman('Insiden', async () => {
        log('Arsip Excel: membaca insiden keselamatan pasien...');
        const semua = await axAmbil('data_insiden', 'waktu_insiden');
        const rows = semua.filter(r => axTahunBaris(r, ['waktu_insiden', 'waktu_lapor']) === tahun);
        idInsiden = new Set(rows.map(r => r.id_insiden));
        const obj = rows.map((r, i) => {
            const kr = axPecahKronologi(r.kronologi);
            const { kronologi, ...sisa } = r;
            return { 'No': i + 1, 'Insiden': kr.insiden, 'Kronologis': kr.kronologis, ...axRatakan(sisa, { detail_spesifik: 'Detail: ', investigasi_komite: 'Investigasi: ' }) };
        });
        tambah('Insiden', axSheetDariObjek(obj, ['No', 'Waktu insiden', 'Waktu lapor', 'Jenis insiden', 'Grading', 'Status penanganan', 'Tempat kejadian', 'Unit pelapor', 'Insiden', 'Kronologis']), rows.length,
            'Memuat identitas pasien — simpan di tempat yang aman');
        const tl = (await axAmbil('insiden_tindak_lanjut', 'dibuat_pada')).filter(t => idInsiden.has(t.id_insiden));
        tambah('Tindak Lanjut Insiden', axSheetDariObjek(tl.map((t, i) => ({ 'No': i + 1, ...axRatakan(t) }))), tl.length);
        log(`   ${rows.length} insiden, ${tl.length} tindak lanjut.`);
    });

    // ---------------- Risiko ----------------
    await aman('Risiko', async () => {
        log('Arsip Excel: membaca register risiko...');
        const semua = await axAmbil('data_risiko', 'id_risiko');
        const rows = semua.filter(r => axTahunBaris(r, ['tahun', 'dibuat_pada', 'tanggal_dibuat', 'created_at']) === tahun);
        const id = new Set(rows.map(r => r.id_risiko));
        tambah('Risiko', axSheetDariObjek(rows.map((r, i) => ({ 'No': i + 1, ...axRatakan(r, Object.fromEntries(Object.keys(r).filter(k => r[k] && typeof r[k] === 'object' && !Array.isArray(r[k])).map(k => [k, axLabel(k) + ': ']))) }))), rows.length);
        const tind = (await axAmbil('risiko_tindakan', 'dibuat_pada')).filter(t => id.has(t.id_risiko));
        tambah('Tindakan Risiko', axSheetDariObjek(tind.map((t, i) => ({ 'No': i + 1, ...axRatakan(t) }))), tind.length);
        const rev = (await axAmbil('risiko_review', 'tanggal')).filter(t => id.has(t.id_risiko));
        tambah('Review Risiko', axSheetDariObjek(rev.map((t, i) => ({ 'No': i + 1, ...axRatakan(t, {}, ['dibuat_oleh']) }))), rev.length);
        log(`   ${rows.length} risiko, ${tind.length} tindakan, ${rev.length} review.`);
    });

    // ---------------- Profil risiko RS, Ceklis Supervisi Risiko & PMKP ----------------
    await aman('Profil risiko', async () => {
        const item = await axAmbil('profil_risiko_item', 'id', q => q.eq('tahun', tahun));
        tambah('Profil Risiko RS', axSheetDariObjek(item.map((r, i) => ({ 'No': i + 1, ...axRatakan(r) }))), item.length);
        const sk = await axAmbil('profil_risiko_sk', 'tahun', q => q.eq('tahun', tahun));
        if (sk.length) tambah('SK Profil Risiko', axSheetDariObjek(sk.map((r, i) => ({ 'No': i + 1, ...axRatakan(r) }))), sk.length);
    });
    await aman('Supervisi risiko', async () => {
        log('Arsip Excel: membaca ceklis supervisi risiko...');
        const sesi = await axAmbil('supervisi_sesi', 'id', q => q.gte('tanggal', `${tahun}-01-01`).lte('tanggal', `${tahun}-12-31`));
        tambah('Supervisi Risiko', axSheetDariObjek(sesi.map((r, i) => ({ 'No': i + 1, ...axRatakan(r) }))), sesi.length, 'Sesi supervisi (draf & selesai)');
        const idSesi = new Set(sesi.map(r => r.id));
        const hasil = idSesi.size ? (await axAmbil('supervisi_hasil', 'id')).filter(h => idSesi.has(h.id_sesi)) : [];
        const unitSesi = new Map(sesi.map(r => [r.id, r.unit_kerja]));
        tambah('Hasil Supervisi', axSheetDariObjek(hasil.sort((x, y) => String(x.id_sesi).localeCompare(String(y.id_sesi)) || x.urut - y.urut)
            .map((h, i) => ({ 'No': i + 1, 'Unit kerja': unitSesi.get(h.id_sesi) || '', ...axRatakan(h) }))), hasil.length, 'Penilaian per langkah mitigasi');
        log(`   ${sesi.length} sesi supervisi, ${hasil.length} langkah dinilai.`);
    });
    await aman('Supervisi PMKP', async () => {
        log('Arsip Excel: membaca ceklis supervisi PMKP...');
        const sesi = await axAmbil('supervisi_pmkp_sesi', 'id', q => q.gte('tanggal', `${tahun}-01-01`).lte('tanggal', `${tahun}-12-31`));
        tambah('Supervisi PMKP', axSheetDariObjek(sesi.map((r, i) => ({ 'No': i + 1, ...axRatakan(r, {}, ['data_pendukung']) }))), sesi.length, 'Sesi supervisi PMKP (draf & selesai)');
        const idSesi = new Set(sesi.map(r => r.id));
        const hasil = idSesi.size ? (await axAmbil('supervisi_pmkp_hasil', 'id')).filter(h => idSesi.has(h.id_sesi)) : [];
        const unitSesi = new Map(sesi.map(r => [r.id, r.unit_kerja]));
        tambah('Hasil Supervisi PMKP', axSheetDariObjek(hasil.sort((x, y) => String(x.id_sesi).localeCompare(String(y.id_sesi)) || x.urut - y.urut)
            .map((h, i) => ({ 'No': i + 1, 'Unit kerja': unitSesi.get(h.id_sesi) || '', ...axRatakan(h, {}, ['id_butir', 'kode_data']) }))), hasil.length, 'Penilaian per unsur ceklis');
        log(`   ${sesi.length} sesi supervisi PMKP, ${hasil.length} unsur dinilai.`);
    });

    // ---------------- PDSA ----------------
    await aman('PDSA', async () => {
        log('Arsip Excel: membaca PDSA...');
        const rows = (await axAmbil('data_pdsa', 'tanggal_dibuat')).filter(r => axTahunBaris(r, ['periode_tahun', 'tanggal_dibuat']) === tahun);
        const obj = rows.map((r, i) => ({ 'No': i + 1, ...axRatakan(r, { plan_data: 'Plan: ', do_data: 'Do: ', study_data: 'Study: ', act_data: 'Act: ' }) }));
        tambah('PDSA', axSheetDariObjek(obj, ['No', 'Unit kerja', 'Indikator', 'Periode analisis', 'Fase PDSA']), rows.length);
        log(`   ${rows.length} PDSA.`);
    });

    // ---------------- FMEA & validasi ----------------
    await aman('FMEA', async () => {
        const semua = await axAmbil('data_fmea');
        const rows = semua.filter(r => axTahunBaris(r, ['tahun', 'tanggal_dibuat', 'dibuat_pada', 'tanggal', 'created_at']) === tahun);
        tambah('FMEA', axSheetDariObjek(rows.map((r, i) => ({ 'No': i + 1, ...axRatakan(r) }))), rows.length);
    });
    await aman('Validasi data', async () => {
        const rows = await axAmbil('validasi_sesi', 'bulan', q => q.eq('tahun', tahun));
        tambah('Validasi Data', axSheetDariObjek(rows.map((r, i) => ({ 'No': i + 1, ...axRatakan(r) }))), rows.length);
    });

    // ---------------- Survei budaya ----------------
    await aman('Survei budaya', async () => {
        log('Arsip Excel: membaca survei budaya keselamatan...');
        const periode = await axAmbil('survei_budaya_periode', 'tanggal_mulai').catch(() => []);
        const namaPer = new Map(periode.map(p => [p.id, p.nama]));
        const semua = await axAmbil('data_survey_budaya', 'id_survey');
        const rows = semua.filter(r => axTahunBaris(r, ['timestamp']) === tahun);
        const urutBag = b => 'ABCDEFGHI'.indexOf(b[0]) * 100 + (parseInt(b.slice(1), 10) || 0);
        const kode = [...new Set(rows.flatMap(r => Object.keys(r.jawaban_survey || {})))].sort((a, b) => urutBag(a) - urutBag(b) || a.localeCompare(b));
        const aoa = [['No', 'Periode survei', 'Waktu kirim', 'Unit kerja', 'Profesi', ...kode],
            ...rows.map((r, i) => [i + 1, namaPer.get(r.id_periode) || '', axNilai(r.timestamp), r.unit_kerja || '', r.profesi || '',
                ...kode.map(k => { const v = (r.jawaban_survey || {})[k]; return /^[1-5]$/.test(String(v)) && /^[A-DF]\d+$/.test(k) ? Number(v) : axNilai(v); })])];
        tambah('Survei Budaya', axSheetDariAoa(aoa), rows.length, 'Kode kolom dijelaskan di sheet Kamus Survei');
        const butir = typeof LB_BUTIR !== 'undefined' ? LB_BUTIR : {};
        const rw = typeof LB_RW !== 'undefined' ? LB_RW : new Set();
        const lain = { E1: 'Penilaian keseluruhan keselamatan pasien di unit', G1: 'Jumlah laporan insiden yang diisi dalam 12 bulan terakhir', H1: 'Lama bekerja di rumah sakit',
                       H2: 'Lama bekerja di unit saat ini', H3: 'Jam kerja per minggu', H4: 'Posisi/jabatan', H5: 'Interaksi langsung dengan pasien', H6: 'Lama bekerja dalam profesi', I1: 'Komentar terbuka' };
        const skala = k => /^[ABF]/.test(k) ? '1 = Sangat tidak setuju … 5 = Sangat setuju' : /^[CD]/.test(k) ? '1 = Tidak pernah … 5 = Selalu' : 'Teks pilihan';
        tambah('Kamus Survei', axSheetDariAoa([['Kode', 'Pertanyaan', 'Skala jawaban', 'Pernyataan negatif (skor dibalik)'],
            ...kode.map(k => [k, butir[k] || lain[k] || '', skala(k), rw.has(k) ? 'Ya' : ''])]), kode.length);
        log(`   ${rows.length} responden survei.`);
    });

    // ---------------- Info (sheet pertama) ----------------
    let inst = {};
    try { inst = await ambilInstitusi(); } catch (e) { inst = {}; }
    let pengunduh = '';
    try { const s = JSON.parse(localStorage.getItem('sessionMutu') || '{}'); pengunduh = s.nama_lengkap || s.username || ''; } catch (e) { /* abaikan */ }
    const info = [
        ['ARSIP DATA MENTAH TAHUNAN — SIM PMKP'], [inst.nama_rs || ''], [],
        ['Tahun data', tahun], ['Diunduh pada', new Date()], ['Diunduh oleh', pengunduh],
        ['Sumber data mutu', sumberMutu === 'data_mutu_harian' ? 'Tabel aktif (data_mutu_harian)' : 'Tabel cadangan Tutup Tahun (data_mutu_harian_arsip)'], [],
        ['Sheet', 'Jumlah baris', 'Keterangan'], ...daftar.map(d => [d.nama, d.baris, d.ket]),
        ...(peringatan.length ? [[], ['Bagian yang gagal dibaca'], ...peringatan.map(p => [p])] : []), [],
        ['RAHASIA: berkas ini memuat data pasien dan laporan insiden. Simpan di media yang aman dan jangan disebarluaskan.']
    ];
    const wsInfo = XLSX.utils.aoa_to_sheet(info, { cellDates: true, dateNF: 'dd/mm/yyyy hh:mm' });
    wsInfo['!cols'] = [{ wch: 34 }, { wch: 16 }, { wch: 60 }];
    XLSX.utils.book_append_sheet(wb, wsInfo, 'Info');
    wb.SheetNames.unshift(wb.SheetNames.pop());   // Info di depan

    const kini = new Date(), dua = n => String(n).padStart(2, '0');
    const namaBerkas = `Arsip_Data_Mentah_${tahun}_${kini.getFullYear()}-${dua(kini.getMonth() + 1)}-${dua(kini.getDate())}.xlsx`;
    XLSX.writeFile(wb, namaBerkas, { compression: true });
    log(`Arsip Excel ${namaBerkas} diunduh (${daftar.length} sheet${peringatan.length ? ', ' + peringatan.length + ' bagian dilewati' : ''}).`);
    return { namaBerkas, sheet: daftar, peringatan, sumberMutu };
}

if (typeof module !== 'undefined') module.exports = { unduhArsipTahunExcel, hitungCapaianTahunan, axNilai, axRatakan, axNamaSheet, axPecahKronologi };
