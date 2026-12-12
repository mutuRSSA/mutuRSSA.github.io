// =====================================================================
// laporan_insiden_kemenkes.js — Laporan Insiden Keselamatan Pasien per kasus
// mengikuti format pelaporan insiden Kementerian Kesehatan RI (KNKP):
//   DATA PASIEN → RINCIAN KEJADIAN (14 butir) → GRADING → HASIL INVESTIGASI (14 butir)
// diadaptasi untuk rumah sakit: kop RS, informasi alur penanganan internal
// (verifikasi, batas investigasi, pelaporan ke KNKP), tindak lanjut, dan tanda tangan.
//
//   lkSusun(row, tindakLanjut, opsi) : model laporan (satu sumber untuk Word & cetak)
//   lkDokumenWord(model, inst)       : dokumen Word (.docx) — butuh docx & laporan_docx.js
//   lkHtmlCetak(model, inst)         : dokumen A4 siap cetak / simpan PDF — butuh config.js
//   lkCetak(model, inst)             : cetak lewat iframe tersembunyi (tanpa pop-up)
// =====================================================================

const LK_JENIS = {
    KNC: 'Kejadian Nyaris Cedera / KNC (Near Miss)',
    KTC: 'Kejadian Tidak Cedera / KTC (No Harm Incident)',
    KTD: 'Kejadian Tidak Diharapkan / KTD (Adverse Event)',
    Sentinel: 'Kejadian Sentinel (Sentinel Event)',
    KPC: 'Kondisi Potensial Cedera / KPC (Reportable Circumstance)'
};
const LK_DAMPAK = ['Tidak ada cedera', 'Cedera ringan', 'Cedera sedang', 'Cedera berat', 'Kematian'];
const LK_PROB = ['Sangat jarang (> 5 tahun/kali)', 'Jarang (> 2–5 tahun/kali)', 'Mungkin (1–2 tahun/kali)', 'Sering (beberapa kali/tahun)', 'Sangat sering (tiap minggu/bulan)'];
const LK_GRADING = {
    Merah: { label: 'MERAH — Risiko Ekstrem', hex: 'D03B3B', teks: 'FFFFFF', tindak: 'Investigasi komprehensif / RCA paling lama 45 hari; perlu tindakan segera dan perhatian pimpinan.' },
    Kuning: { label: 'KUNING — Risiko Tinggi', hex: 'FAB219', teks: '000000', tindak: 'Investigasi komprehensif / RCA paling lama 45 hari; perlu perhatian manajemen.' },
    Hijau: { label: 'HIJAU — Risiko Sedang', hex: '0CA30C', teks: 'FFFFFF', tindak: 'Investigasi sederhana paling lama 2 minggu; dikelola oleh manajer/pimpinan unit.' },
    Biru: { label: 'BIRU — Risiko Rendah', hex: '2A78D6', teks: 'FFFFFF', tindak: 'Investigasi sederhana paling lama 1 minggu; dikelola dengan prosedur rutin.' }
};
const LK_STATUS_TL = { rencana: 'Rencana', berjalan: 'Berjalan', selesai: 'Selesai', batal: 'Batal' };
const LK_STRIP = '–';

const lkTeks = v => (v === null || v === undefined || String(v).trim() === '') ? '' : String(v).trim();
const lkAtau = (v, ganti = LK_STRIP) => lkTeks(v) || ganti;
function lkTgl(v, jam) {
    if (!v) return '';
    const s = String(v);
    const d = new Date(s.length === 10 ? s + 'T00:00:00' : s);
    if (isNaN(d)) return s;
    const t = d.toLocaleDateString('id-ID', { day: 'numeric', month: 'long', year: 'numeric' });
    return jam ? `${t}, pukul ${d.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit' }).replace('.', ':')} WIB` : t;
}
function lkUmur(s) {
    const b = [[s.umur_tahun, 'Tahun'], [s.umur_bulan, 'Bulan'], [s.umur_hari, 'Hari']].filter(([v]) => v !== undefined && v !== null && String(v).trim() !== '' && Number(v) > 0);
    return b.length ? b.map(([v, l]) => `${Number(v)} ${l}`).join(' ') : '';
}
// Formulir IKP menyimpan "Insiden: ...\n\nKronologis:\n..." dalam satu kolom
function lkPecahKronologi(teks) {
    const t = String(teks || '');
    const m = /^\s*Insiden:\s*([\s\S]*?)\n\s*\n\s*Kronologis:\s*\n?([\s\S]*)$/i.exec(t);
    return m ? { insiden: m[1].trim(), kronologis: m[2].trim() } : { insiden: '', kronologis: t.trim() };
}
const lkTanpaNomor = s => String(s || '').replace(/^\s*\d+\.\s*/, '').trim();
// "11. JATUH | a. Tipe Jatuh: Kolaps | b. Keterlibatan saat jatuh: Tangga"
function lkTipeInsiden(teks) {
    const p = String(teks || '').split('|').map(s => s.trim()).filter(Boolean);
    if (!p.length) return '';
    return [lkTanpaNomor(p[0]), ...p.slice(1).map(x => '   ' + x)].join('\n');
}
const lkPisahPipa = teks => String(teks || '').split('|').map(s => s.trim()).filter(Boolean).join('\n');
const lkInisial = nama => String(nama || '').trim().split(/\s+/).filter(Boolean).map(k => k[0].toUpperCase() + '.').join(' ');

/**
 * row: baris data_insiden; tl: baris insiden_tindak_lanjut; opsi: { identitas: 'tidak' | 'inisial' | 'lengkap' }
 * Butir: { no, label, isi } — isi berupa teks (baris dipisah \n) atau [{ sub, teks }].
 */
function lkSusun(row, tl = [], opsi = {}) {
    const s = row.detail_spesifik || {};
    const kpc = row.jenis_insiden === 'KPC';
    const kr = lkPecahKronologi(row.kronologi);
    const inv = row.investigasi_komite || null;
    const rca = inv && (row.jenis_investigasi === 'rca' || inv.masalah_cmp !== undefined);
    const d = Number(row.skor_dampak) || null, p = Number(row.skor_probabilitas) || null;
    const st = row.status_investigasi || 'Baru';
    const idPendek = String(row.id_insiden || '').replace(/-/g, '').slice(0, 8).toUpperCase();
    const bagian = [];

    // ---- Informasi laporan (adaptasi RS) ----
    const knkpWajib = row.jenis_insiden === 'Sentinel';
    bagian.push({ judul: 'INFORMASI LAPORAN', baris: [
        { label: 'Nomor laporan', isi: `IKP-${(row.waktu_insiden || row.waktu_lapor || '').slice(0, 4)}-${idPendek}` },
        { label: 'Tanggal laporan diterima', isi: lkTgl(row.waktu_lapor, true) },
        { label: 'Unit pelapor', isi: lkAtau(row.unit_pelapor) },
        { label: 'Nama pelapor', isi: lkAtau(row.nama_pelapor, 'Anonim') },
        { label: 'Status penanganan', isi: st + (row.jenis_investigasi ? ` (${row.jenis_investigasi === 'rca' ? 'RCA' : 'investigasi sederhana'})` : '') +
            (row.diverifikasi_pada ? `\nDiverifikasi ${lkTgl(row.diverifikasi_pada)}${row.diverifikasi_oleh ? ' oleh ' + row.diverifikasi_oleh : ''}` : '\nBelum diverifikasi Komite (data menurut pelapor)') +
            (row.batas_investigasi ? `\nBatas investigasi: ${lkTgl(row.batas_investigasi)}` : '') + (row.selesai_pada ? `\nKasus ditutup: ${lkTgl(row.selesai_pada)}` : '') },
        ...(kpc ? [] : [{ label: 'Pelaporan ke KNKP', isi: row.lapor_eksternal_pada ? `Sudah, ${lkTgl(row.lapor_eksternal_pada)}${row.lapor_eksternal_nomor ? ' (No. ' + row.lapor_eksternal_nomor + ')' : ''}`
            : (knkpWajib ? 'BELUM — kejadian sentinel wajib dilaporkan ke KNKP paling lama 2 x 24 jam' : 'Belum') }])
    ] });

    // ---- Data pasien ----
    if (!kpc) {
        const id = opsi.identitas || 'tidak';
        const baris = [];
        if (id !== 'tidak') {
            baris.push({ label: 'Nama pasien', isi: lkAtau(id === 'inisial' ? lkInisial(row.nama_pasien) : row.nama_pasien) });
            if (id === 'lengkap') baris.push({ label: 'No. rekam medis', isi: lkAtau(row.no_rm) });
        }
        baris.push({ label: 'Umur', isi: lkAtau(lkUmur(s)) }, { label: 'Penanggung biaya pasien', isi: lkAtau(s.penanggung_biaya) },
                   { label: 'Jenis kelamin', isi: lkAtau(s.jenis_kelamin) }, { label: 'Tanggal mendapatkan pelayanan', isi: lkAtau(lkTgl(s.tgl_pelayanan, String(s.tgl_pelayanan || '').length > 10)) });
        bagian.push({ judul: 'DATA PASIEN', baris });
    }

    // ---- Rincian kejadian ----
    const rinci = [
        { no: 1, label: kpc ? 'Tanggal dan waktu ditemukan' : 'Tanggal dan waktu insiden', isi: lkTgl(row.waktu_insiden, true) },
        ...(kpc ? [{ no: 2, label: 'Kondisi potensial cedera yang ditemukan', isi: lkAtau([kr.insiden, kr.kronologis].filter(Boolean).join('\n')) }]
                : [{ no: 2, label: 'Insiden', isi: lkAtau(kr.insiden) }, { no: 3, label: 'Kronologis insiden', isi: lkAtau(kr.kronologis) }]),
        { no: 4, label: 'Jenis insiden', isi: LK_JENIS[row.jenis_insiden] || lkAtau(row.jenis_insiden) }
    ];
    if (!kpc) {
        rinci.push({ no: 5, label: 'Insiden terjadi pada pasien (sesuai kasus penyakit/spesialisasi)', isi: lkAtau(s.terjadi_pada_pasien) },
                   { no: 6, label: 'Dampak insiden terhadap pasien', isi: d ? `${LK_DAMPAK[d - 1]} (skor ${d})` : LK_STRIP },
                   { no: 7, label: 'Probabilitas', isi: p ? `${LK_PROB[p - 1]} (skor ${p})` : LK_STRIP },
                   { no: 8, label: 'Orang pertama yang melaporkan insiden', isi: lkAtau(s.pelapor_pertama) },
                   { no: 9, label: 'Insiden menyangkut pasien', isi: lkAtau(s.menyangkut_pasien || s.jenis_pasien, LK_STRIP + ' (belum tercatat — laporan dibuat sebelum butir ini tersedia di formulir)') });
    }
    rinci.push({ no: 10, label: kpc ? 'Tempat ditemukan' : 'Tempat insiden', isi: lkAtau(row.lokasi_kejadian) });
    if (!kpc) rinci.push({ no: 11, label: 'Unit/departemen terkait penyebab insiden', isi: lkAtau(s.unit_penyebab) });
    rinci.push({ no: 12, label: 'Tindakan yang dilakukan segera setelah kejadian, dan hasilnya', isi: lkAtau(row.tindakan_segera) },
               { no: 13, label: 'Tindakan dilakukan oleh', isi: lkAtau(row.pelaksana_tindakan) });
    if (!kpc) rinci.push({ no: 14, label: 'Apakah kejadian yang sama pernah terjadi di unit kerja lain?', isi: s.pernah_terjadi_sebelumnya === 'Ya'
        ? `Ya${lkTeks(s.tindakan_pencegahan) ? '\nLangkah yang diambil agar tidak terulang: ' + s.tindakan_pencegahan : ''}` : lkAtau(s.pernah_terjadi_sebelumnya, 'Tidak') });
    else rinci.push({ no: 0, label: 'Usulan rencana perbaikan pelapor', isi: [lkTeks(s.tindakan_lanjutan), s.pj_tindakan ? 'PIC: ' + s.pj_tindakan : '', s.target_tgl_selesai ? 'Target selesai: ' + lkTgl(s.target_tgl_selesai) : '',
        /^https?:\/\//i.test(String(s.foto_bukti || '').trim()) ? 'Foto bukti: ' + String(s.foto_bukti).trim() : ''].filter(Boolean).join('\n') || LK_STRIP });
    if (kpc) rinci.forEach((b, i) => { b.no = i + 1; });
    bagian.push({ judul: kpc ? 'RINCIAN KONDISI POTENSIAL CEDERA' : 'RINCIAN KEJADIAN', baris: rinci });

    // ---- Grading ----
    const g = row.grading_risiko && LK_GRADING[row.grading_risiko] ? { warna: row.grading_risiko, ...LK_GRADING[row.grading_risiko], d, p,
        catatan: (row.jenis_insiden === 'Sentinel' ? 'Kejadian sentinel selalu digolongkan Merah. ' : '') + (st === 'Baru' ? 'Grading menurut pelapor, belum diverifikasi Komite.' : '') } : null;

    // ---- Hasil investigasi ----
    let investigasi = null;
    if (!kpc) {
        const tlAktif = (tl || []).filter(t => t.status !== 'batal');
        const daftarTL = tlAktif.map(t => `• ${t.tindakan}${t.pic ? ' — PIC: ' + t.pic : ''}${t.tenggat ? ', tenggat ' + lkTgl(t.tenggat) : ''} [${LK_STATUS_TL[t.status] || t.status}${t.status === 'selesai' && t.selesai_pada ? ' ' + lkTgl(t.selesai_pada) : ''}]`).join('\n');
        if (inv) {
            const tidakDinilai = rca ? LK_STRIP : LK_STRIP + ' (tidak dinilai pada investigasi sederhana)';
            const tindakanRencana = [lkTeks(inv.tindakan_dilakukan), inv.pj_tindakan ? 'Penanggung jawab: ' + inv.pj_tindakan : '', inv.tenggat_tindakan ? 'Tenggat: ' + lkTgl(inv.tenggat_tindakan) : ''].filter(Boolean).join('\n');
            const rcaSel = lkTeks(inv.root_cause_select) ? '\nKategori akar masalah: ' + lkPisahPipa(inv.root_cause_select).replace(/\n/g, ' — ') : '';
            investigasi = { jenis: rca ? 'Analisis Akar Masalah (RCA)' : 'Investigasi Sederhana', tanggal: inv.tanggal_investigasi, diperbarui: inv.tanggal_diperbarui, baris: [
                { no: 1, label: 'Tipe insiden dan subtipe insiden', isi: lkAtau(lkTipeInsiden(inv.tipe_insiden)) },
                { no: 2, label: 'Tipe harm', isi: rca ? lkAtau(lkPisahPipa(inv.tipe_harm)) : tidakDinilai },
                { no: 3, label: 'Masalah', isi: rca ? [{ sub: 'A. Masalah asuhan pelayanan / Care Management Problem (CMP)', teks: lkAtau(inv.masalah_cmp) }, { sub: 'B. Masalah pelayanan / Service Delivery Problem (SDP)', teks: lkAtau(inv.masalah_sdp) }] : tidakDinilai },
                { no: 4, label: 'Penyebab insiden', isi: [{ sub: 'A. Penyebab langsung', teks: lkAtau(inv.penyebab_langsung) }, { sub: 'B. Akar masalah', teks: lkAtau(inv.akar_masalah) + rcaSel }] },
                { no: 5, label: 'Orang yang terlibat sebagai penyebab langsung insiden', isi: rca ? lkAtau(lkPisahPipa(inv.orang_terlibat).replace(/\n/g, ' — ')) : tidakDinilai },
                { no: 6, label: 'Proses/fase pelayanan saat terjadi insiden', isi: rca ? lkAtau(inv.proses_pelayanan) : tidakDinilai },
                { no: 7, label: 'Faktor-faktor kontributor', isi: rca ? lkAtau(String(inv.faktor_kontributor || '').replace(/^•\s*/gm, '• ')) : tidakDinilai },
                { no: 8, label: 'Faktor mitigasi', isi: rca ? [{ sub: 'a. Untuk pasien', teks: lkAtau(inv.mitigasi_pasien) }, { sub: 'b. Untuk fasyankes', teks: lkAtau(inv.mitigasi_fasyankes) }, { sub: 'c. Untuk faktor penyebab terkait', teks: lkAtau(inv.mitigasi_faktor) }] : tidakDinilai },
                { no: 9, label: 'Cara mendeteksi insiden', isi: rca ? lkAtau(inv.cara_mendeteksi) : tidakDinilai },
                { no: 10, label: 'Dampak pada fasyankes', isi: rca ? lkAtau(inv.dampak_fasyankes) : tidakDinilai },
                { no: 11, label: 'Rekomendasi', isi: lkAtau(inv.rekomendasi) },
                { no: 12, label: 'Tindakan yang akan dilakukan', isi: lkAtau(tindakanRencana) },
                { no: 13, label: 'Tindakan perbaikan (pemantauan tindak lanjut)', isi: daftarTL || LK_STRIP + ' (belum ada tindak lanjut tercatat)' },
                { no: 14, label: 'Tindakan untuk mengurangi risiko (pembelajaran & peringatan keselamatan)', isi: [lkTeks(inv.pembelajaran) ? 'Pembelajaran: ' + inv.pembelajaran : '', lkTeks(inv.safety_alert) ? 'Safety alert untuk seluruh unit: ' + inv.safety_alert : ''].filter(Boolean).join('\n') || (rca ? LK_STRIP : tidakDinilai) }
            ] };
        } else {
            investigasi = { kosong: st === 'Ditolak' ? `Laporan tidak ditindaklanjuti (ditolak saat verifikasi)${row.alasan_ditolak ? ': ' + row.alasan_ditolak : ''}.` : 'Investigasi belum dilaksanakan.' + (row.batas_investigasi ? ` Batas penyelesaian investigasi ${lkTgl(row.batas_investigasi)}.` : ''), daftarTL };
        }
    }

    return {
        id: row.id_insiden, nomor: bagian[0].baris[0].isi, kpc, jenis: row.jenis_insiden,
        judul: kpc ? 'LAPORAN KONDISI POTENSIAL CEDERA (KPC)' : 'LAPORAN INSIDEN KESELAMATAN PASIEN',
        sub: 'Format Pelaporan Insiden Keselamatan Pasien — Kementerian Kesehatan RI (KNKP)',
        bagian, grading: g, investigasi, catatanVerifikasi: lkTeks(row.catatan_verifikasi),
        dibuat: new Date().toISOString(), rahasia: true
    };
}

// ---------------------------------------------------------------------
// WORD (.docx)
// ---------------------------------------------------------------------
function lkDokumenWord(M, inst, meta = {}) {
    const { Table, TableRow, TableCell, Paragraph, TextRun, WidthType, ShadingType, VerticalAlign, AlignmentType } = ldDocx();
    const W = LD_LEBAR, kiri = Math.round(W * 0.32), kanan = W - kiri;
    const par = (teks, o = {}) => String(teks ?? '').split('\n').map(t => new Paragraph({ alignment: o.rata || AlignmentType.LEFT, spacing: { after: 20, line: 264 },
        indent: o.indent ? { left: o.indent } : undefined, children: [new TextRun({ text: t, bold: o.tebal, size: o.ukuran || 20, color: o.warna, italics: o.miring })] }));
    const sel = (anak, lebar, o = {}) => new TableCell({ width: { size: lebar, type: WidthType.DXA }, columnSpan: o.gabung, verticalAlign: VerticalAlign.CENTER,
        margins: { top: 60, bottom: 60, left: 100, right: 100 }, shading: o.isi ? { fill: o.isi, type: ShadingType.CLEAR, color: 'auto' } : undefined, children: anak });
    const isiSel = isi => Array.isArray(isi) ? isi.flatMap(x => [...par(x.sub, { tebal: true }), ...par(x.teks, { indent: 280 })]) : par(isi);
    const baris = [];
    const judulBagian = t => baris.push(new TableRow({ cantSplit: true, children: [sel(par(t + ' :', { tebal: true }), W, { gabung: 2, isi: 'E7ECF5' })] }));
    const barisIsi = b => baris.push(new TableRow({ cantSplit: true, children: [sel(par(`${b.no ? b.no + '. ' : ''}${b.label}`), kiri), sel(isiSel(b.isi), kanan)] }));

    M.bagian.forEach(bg => { judulBagian(bg.judul); bg.baris.forEach(barisIsi); });
    if (M.grading) {
        const g = M.grading;
        baris.push(new TableRow({ cantSplit: true, children: [sel(par('GRADING RISIKO', { tebal: true }), kiri),
            sel([...par(`${g.label}${g.d && g.p ? `  (dampak ${g.d} × probabilitas ${g.p})` : ''}`, { tebal: true, warna: g.teks }), ...par(g.tindak, { warna: g.teks, ukuran: 18 }),
                 ...(g.catatan ? par(g.catatan, { warna: g.teks, ukuran: 18, miring: true }) : [])], kanan, { isi: g.hex })] }));
        if (M.catatanVerifikasi) barisIsi({ label: 'Catatan verifikasi Komite', isi: M.catatanVerifikasi });
    }
    if (M.investigasi) {
        const I = M.investigasi;
        judulBagian('HASIL INVESTIGASI');
        if (I.kosong) {
            baris.push(new TableRow({ children: [sel(par(I.kosong, { miring: true }), W, { gabung: 2 })] }));
        } else {
            baris.push(new TableRow({ children: [sel(par(`Metode: ${I.jenis}${I.tanggal ? ' · dilaksanakan ' + lkTgl(I.tanggal) : ''}${I.diperbarui ? ' · diperbarui ' + lkTgl(I.diperbarui) : ''}`, { miring: true, ukuran: 18, warna: '555555' }), W, { gabung: 2 })] }));
            I.baris.forEach(barisIsi);
        }
    }
    const tabel = new Table({ width: { size: W, type: WidthType.DXA }, columnWidths: [kiri, kanan], rows: baris });

    const isi = [...ldKop(inst),
        ldP(M.judul, { rata: 'tengah', tebal: true, ukuran: 26, setelah: 20 }),
        ldP(M.sub, { rata: 'tengah', ukuran: 18, setelah: 20, miring: true }),
        ldP(`Nomor: ${M.nomor}`, { rata: 'tengah', ukuran: 20, setelah: 200 }),
        tabel,
        ldP('RAHASIA — tidak boleh difotokopi atau dilampirkan dalam rekam medis pasien. Laporan ini digunakan untuk pembelajaran sistem, bukan untuk menyalahkan individu.', { rata: 'tengah', miring: true, ukuran: 16, warna: 'B42318', sebelum: 160 }),
        ...ldTandaTangan(inst, [{ atas: 'Mengetahui,', jabatan: `Direktur ${inst.nama_rs || ''}`.trim(), nama: inst.direktur_nama, nip: inst.direktur_nip },
                                { jabatan: 'Ketua Komite Mutu dan Keselamatan Pasien', nama: inst.ketua_komite_nama, nip: inst.ketua_komite_nip }], meta.tanggal)];
    return ldDokumen(`${M.judul} ${M.nomor}`, [ldSeksi(isi, { kepala: `${M.nomor} — RAHASIA` })]);
}

// ---------------------------------------------------------------------
// HTML A4 siap cetak (bukan tangkapan layar halaman)
// ---------------------------------------------------------------------
function lkHtmlCetak(M, inst, meta = {}) {
    const e = s => esc(String(s ?? '')).replace(/\n/g, '<br>');
    const isiSel = isi => Array.isArray(isi) ? isi.map(x => `<div class="sub">${e(x.sub)}</div><div class="subisi">${e(x.teks)}</div>`).join('') : e(isi);
    let rows = '';
    const judulBagian = t => { rows += `<tr class="bag"><td colspan="2">${e(t)} :</td></tr>`; };
    const barisIsi = b => { rows += `<tr><td class="lbl">${b.no ? b.no + '. ' : ''}${e(b.label)}</td><td>${isiSel(b.isi)}</td></tr>`; };
    M.bagian.forEach(bg => { judulBagian(bg.judul); bg.baris.forEach(barisIsi); });
    if (M.grading) {
        const g = M.grading;
        rows += `<tr><td class="lbl"><b>GRADING RISIKO</b></td><td><div class="grading"><span class="bulat" style="background:#${g.hex}"></span><div><b>${e(g.label)}</b>${g.d && g.p ? ` <span class="kecil">(dampak ${g.d} × probabilitas ${g.p})</span>` : ''}<div class="kecil">${e(g.tindak)}</div>${g.catatan ? `<div class="kecil"><i>${e(g.catatan)}</i></div>` : ''}</div></div></td></tr>`;
        if (M.catatanVerifikasi) barisIsi({ label: 'Catatan verifikasi Komite', isi: M.catatanVerifikasi });
    }
    if (M.investigasi) {
        const I = M.investigasi;
        judulBagian('HASIL INVESTIGASI');
        if (I.kosong) rows += `<tr><td colspan="2"><i>${e(I.kosong)}</i></td></tr>`;
        else { rows += `<tr><td colspan="2" class="kecil"><i>Metode: ${e(I.jenis)}${I.tanggal ? ' · dilaksanakan ' + e(lkTgl(I.tanggal)) : ''}${I.diperbarui ? ' · diperbarui ' + e(lkTgl(I.diperbarui)) : ''}</i></td></tr>`; I.baris.forEach(barisIsi); }
    }
    return `<!DOCTYPE html><html lang="id"><head><meta charset="utf-8"><title>${e(M.judul)} ${e(M.nomor)}</title><style>
        @page { size: A4; margin: 1.6cm 1.6cm 1.8cm; }
        body { font-family: Arial, Helvetica, sans-serif; font-size: 10.5pt; color: #000; margin: 0; }
        * { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
        .judul { text-align: center; font-weight: bold; font-size: 13pt; margin-top: 4px; }
        .subjudul { text-align: center; font-style: italic; font-size: 9pt; }
        .nomor { text-align: center; font-size: 10pt; margin: 2px 0 10px; }
        table.lap { width: 100%; border-collapse: collapse; }
        table.lap td { border: 1px solid #c8c8c8; padding: 5px 7px; vertical-align: middle; line-height: 1.35; }
        table.lap tr { page-break-inside: avoid; }
        td.lbl { width: 32%; }
        tr.bag td { font-weight: bold; background: #e7ecf5; }
        .sub { font-weight: bold; } .subisi { padding-left: 14px; margin-bottom: 3px; }
        .grading { display: flex; align-items: center; gap: 10px; }
        .bulat { width: 34px; height: 34px; border-radius: 50%; flex: 0 0 34px; border: 1px solid #888; }
        .kecil { font-size: 9pt; color: #333; }
        .rahasia { text-align: center; color: #b42318; font-style: italic; font-size: 8.5pt; margin-top: 8px; }
    </style></head><body>
        ${kopLaporanHTML(inst)}
        <div class="judul">${e(M.judul)}</div><div class="subjudul">${e(M.sub)}</div><div class="nomor">Nomor: ${e(M.nomor)}</div>
        <table class="lap">${rows}</table>
        <div class="rahasia">RAHASIA — tidak boleh difotokopi atau dilampirkan dalam rekam medis pasien. Laporan ini digunakan untuk pembelajaran sistem, bukan untuk menyalahkan individu.</div>
        <div style="page-break-inside: avoid">${ttdHTML(inst, [{ jabatan: `Direktur ${inst.nama_rs || ''}`, nama: inst.direktur_nama, nip: inst.direktur_nip }, { jabatan: 'Ketua Komite Mutu dan Keselamatan Pasien', nama: inst.ketua_komite_nama, nip: inst.ketua_komite_nip }], meta.tanggal)}</div>
    </body></html>`;
}
// Cetak lewat iframe tersembunyi: dialog cetak browser (pilih "Simpan sebagai PDF")
function lkCetak(M, inst, meta = {}) {
    const lama = document.getElementById('lkFrameCetak'); if (lama) lama.remove();
    const f = document.createElement('iframe');
    f.id = 'lkFrameCetak'; f.style.cssText = 'position:fixed;right:0;bottom:0;width:0;height:0;border:0;';
    document.body.appendChild(f);
    const doc = f.contentWindow.document;
    doc.open(); doc.write(lkHtmlCetak(M, inst, meta)); doc.close();
    const jalan = () => { f.contentWindow.focus(); f.contentWindow.print(); };
    const gambar = [...doc.images].filter(i => !i.complete);
    if (!gambar.length) setTimeout(jalan, 250);
    else { let sisa = gambar.length; gambar.forEach(i => { i.onload = i.onerror = () => { if (--sisa === 0) setTimeout(jalan, 100); }; }); }
}

if (typeof module !== 'undefined') module.exports = { lkSusun, lkDokumenWord, lkHtmlCetak, lkPecahKronologi, lkUmur };
