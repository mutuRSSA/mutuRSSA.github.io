// =====================================================================
// pratinjau_formulir.js - PRATINJAU LANGSUNG DI FORM BUILDER
// =====================================================================
// Menggambar formulir yang sedang disusun seperti yang dilihat petugas di Input Mutu:
//   * Form Tunggal  (meniru renderFormTunggal di input_mutu.html)
//   * Tabel Excel   (meniru susunan & lebar kolom renderExcelTabel)
// Kolom otomatis benar-benar dihitung. Isian hanya contoh dan tidak pernah disimpan.
// Bila tampilan input_mutu.html diubah, sesuaikan juga pfIsian / pfTabel di sini.
// Butuh: config.js (esc), engine_mutu.js (mutuDaftarAkses), rumus_kolom_builder.js (rk...), HyperFormula.
// =====================================================================
const PF = {
    wadah: null, sumber: () => ({ id: '', kolom: [], unit: [] }),   // kolom: [{kunci, judul, tipe, opsi, formula, format, lebar, akses, sembunyi}]
    buka: () => {},                                                 // dipanggil dengan kunci kolom saat isian di pratinjau diklik "atur"
    mode: 'form', unit: '', isi: {}, tanda: '', jam: null, sorot: ''
};
const PF_CSS = `
.pf{background:#fff;border-radius:12px;box-shadow:0 2px 8px rgba(0,0,0,.08);display:flex;flex-direction:column;overflow:hidden}
.pf-kepala{padding:14px 16px;border-bottom:1px solid #dee2e6}
.pf-isi{padding:16px;overflow:auto;background:#f4f6f9;flex:1 1 auto;min-height:0}
.pf-kertas{background:#fdfdfe;border:1px solid #e9ecef;border-left:4px solid #6f42c1;border-radius:8px;padding:16px;container-type:inline-size}
.pf-kisi{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:14px 16px}
.pf-kolom{border-radius:6px;padding:4px;margin:-4px;scroll-margin:20px}.pf-kolom.penuh{grid-column:1/-1}
.pf-kolom.sorot,.pf-tabel .sorot{outline:2px solid #0dcaf0;outline-offset:1px}
.pf-label{font-weight:600;color:#34495e;font-size:.85rem;margin-bottom:.3rem;display:flex;gap:6px;align-items:baseline;overflow-wrap:anywhere}
.pf-label label{flex:1 1 auto;min-width:0}.pf-atur{border:0;background:none;color:#0e7490;font-size:.78rem;padding:0 2px;flex:none}
.pf-rumus{background:#e8f5e9!important;border-color:#81c784!important;color:#2e7d32!important;font-weight:700}
.pf-gulir{overflow-x:auto;border:1px solid #ced4da;background:#fff}
.pf-tabel{border-collapse:collapse;table-layout:fixed;font-size:.84rem;color:#212529}
.pf-tabel th{background:#e9ecef;font-weight:400;text-align:center;padding:8px 4px;line-height:1.4;overflow-wrap:anywhere}
.pf-tabel th,.pf-tabel td{border:1px solid #ced4da}.pf-tabel td{padding:4px 6px;height:28px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.pf-tabel .no{width:40px;text-align:center;background:#e9ecef}.pf-tabel .otomatis{background:#eef1f4;color:#0a4f9e;font-weight:700}.pf-tabel .kunci{background:#eef1f4;color:#6c757d}
@container(max-width:330px){.pf-kisi{grid-template-columns:minmax(0,1fr)}}
/* tata letak di jendela Form Builder */
#pfTata.pf-berdua{display:grid;gap:20px;align-items:start}
@media(min-width:1200px){
  .modal-dialog:has(#pfTata.pf-berdua){max-width:min(1700px,96vw)}
  #pfTata.pf-berdua{grid-template-columns:minmax(0,1fr) minmax(360px,32%)}
  #pfTata.pf-berdua .pf{position:sticky;top:0;max-height:calc(100vh - 265px);min-height:320px}
}
`;

const pfKosong = v => v === undefined || v === null || v === '';
const pfBolehIsi = k => { const d = mutuDaftarAkses(k.akses); return !PF.unit || !d.length || d.some(u => u.trim().toLowerCase() === PF.unit.trim().toLowerCase()); };
const pfOtomatis = k => rkTipe(k) === 'readonly';
const pfOpsi = k => String(k.opsi || '').split(',').map(s => s.trim()).filter(Boolean);

// Satu baris dihitung sekaligus dengan mesin Input Mutu. Hasil: larik teks tampilan kolom otomatis.
function pfHitung(kolom, mode) {
    const hasil = kolom.map(() => '');
    if (typeof HyperFormula === 'undefined' || !kolom.some(k => pfOtomatis(k) && k.formula)) return hasil;
    const baris = kolom.map(k => {
        if (pfOtomatis(k)) return k.formula ? '=' + String(k.formula).replace(/\[(\d+)\]/g, (m, n) => rkHuruf(Number(n)) + '1') : null;
        const v = PF.isi[k.kunci], t = rkTipe(k);
        if (t === 'checkbox') return v === 'Ya' ? 'Ya' : mode === 'form' ? 'Tidak' : null;
        if (pfKosong(v)) return null;
        return t === 'number' ? parseFloat(v) : t === 'calendar' ? v.split('-').reverse().join('/') : t === 'time' && v.length === 5 ? v + ':00' : v;
    });
    let hf;
    try {
        hf = HyperFormula.buildFromArray([baris], rkHfKonfig);
        kolom.forEach((k, i) => {
            if (!pfOtomatis(k) || !k.formula) return;
            const v = hf.getCellValue({ sheet: 0, row: 0, col: i });
            if (v === null || typeof v === 'object') return;      // galat: Input Mutu juga menampilkannya kosong
            hasil[i] = rkTampil(typeof v === 'number' && !k.format ? Math.round(v * 100) / 100 : v, k.format || '');
        });
    } catch (e) { /* rumus sedang diketik dan belum sah */ }
    if (hf) hf.destroy();
    return hasil;
}

function pfIsian(k, i) {
    const t = rkTipe(k), v = PF.isi[k.kunci], boleh = pfBolehIsi(k), id = `pf_${k.kunci}`, a = `id="${id}" data-pf="${esc(k.kunci)}" ${boleh ? '' : 'disabled'}`;
    const setengah = ['number', 'time', 'readonly', 'calendar', 'dropdown'].includes(t);
    let isi;
    if (t === 'readonly') isi = `<input class="form-control pf-rumus" id="${id}" data-pf-hasil="${i}" readonly placeholder="${k.formula ? 'Otomatis' : 'Rumus belum diatur'}">`;
    else if (t === 'dropdown') isi = `<select class="form-select" ${a}><option value="">-- Pilih --</option>${pfOpsi(k).map(o => `<option ${o === v ? 'selected' : ''}>${esc(o)}</option>`).join('')}</select>${pfOpsi(k).length ? '' : '<div class="small" style="color:#b45309">Opsi dropdown belum diisi.</div>'}`;
    else if (t === 'checkbox') isi = `<div class="form-check fs-5 mt-1 border rounded p-2 bg-white"><input class="form-check-input ms-1" type="checkbox" ${a} ${v === 'Ya' ? 'checked' : ''}><label class="form-check-label text-secondary ms-2" for="${id}" style="font-size:.9rem">Tandai jika "Ya"</label></div>`;
    else isi = `<input class="form-control" type="${({ calendar: 'date', number: 'number', time: 'time' })[t] || 'text'}" step="${t === 'time' ? 1 : 'any'}" ${a} value="${esc(v ?? '')}" placeholder="${({ durasi_hm: 'jj:mm', durasi_ms: 'mm:dd', durasi_hms: 'jj:mm:dd' })[t] || ''}">`;
    return `<div class="pf-kolom ${setengah ? '' : 'penuh'}" data-pf-kolom="${esc(k.kunci)}"><div class="pf-label"><label for="${id}">${k.judul ? esc(k.judul) : '<i class="text-muted">(belum diberi nama)</i>'}${boleh ? '' : ' <small class="text-muted fw-normal"><i class="fas fa-lock"></i> unit lain</small>'}</label>
        <button type="button" class="pf-atur" data-pf-buka="${esc(k.kunci)}" title="Atur kolom ini" aria-label="Atur kolom ${esc(k.judul)}"><i class="fas fa-pen"></i></button></div>${isi}</div>`;
}
function pfTabel(tampil, hasil) {
    const lebar = k => Math.max(30, parseInt(k.lebar) || 200);
    const sel = ({ k, i }, contoh) => {
        const t = rkTipe(k), v = PF.isi[k.kunci], kls = t === 'readonly' ? 'otomatis' : pfBolehIsi(k) ? '' : 'kunci';
        let isi = '';
        if (t === 'checkbox') isi = `<input type="checkbox" disabled ${contoh && v === 'Ya' ? 'checked' : ''} aria-label="${esc(k.judul)}">`;
        else if (t === 'readonly') isi = contoh ? esc(hasil[i]) : '';
        else if (contoh && !pfKosong(v)) isi = esc(t === 'calendar' ? v.split('-').reverse().join('/') : t === 'time' && v.length === 5 ? v + ':00' : v);
        return `<td class="${kls}" ${t === 'checkbox' || k.format ? 'style="text-align:center"' : ''}>${isi}${t === 'dropdown' ? '<span class="float-end text-muted">▾</span>' : ''}</td>`;
    };
    return `<div class="pf-gulir"><table class="pf-tabel" style="width:${40 + tampil.reduce((a, x) => a + lebar(x.k), 0)}px"><colgroup><col style="width:40px">${tampil.map(x => `<col style="width:${lebar(x.k)}px">`).join('')}</colgroup>
        <thead><tr><th class="no"></th>${tampil.map(x => `<th data-pf-kolom="${esc(x.k.kunci)}">${esc(x.k.judul || '(belum diberi nama)')}</th>`).join('')}</tr></thead>
        <tbody>${[1, 2, 3, 4].map(n => `<tr><td class="no">${n}</td>${tampil.map(x => sel(x, n === 1)).join('')}</tr>`).join('')}</tbody></table></div>
        <p class="small text-muted mt-2 mb-0">Baris 1 memakai isian contoh dari tampilan Form Tunggal. Geser ke samping untuk melihat semua kolom.</p>`;
}

function pfGambar(paksa) {
    const w = PF.wadah; if (!w) return;
    const s = PF.sumber();
    if (PF.unit && !s.unit.some(u => u.nama === PF.unit)) PF.unit = '';
    const tanda = JSON.stringify([s, PF.mode, PF.unit]);
    if (!paksa && tanda === PF.tanda) return;
    PF.tanda = tanda;
    const tampil = s.kolom.map((k, i) => ({ k, i })).filter(x => !x.k.sembunyi), hasil = pfHitung(s.kolom, PF.mode);
    const opsi = (d, label) => d.length ? `<optgroup label="${label}">${d.map(u => `<option value="${esc(u.nama)}" ${u.nama === PF.unit ? 'selected' : ''}>${esc(u.nama)}</option>`).join('')}</optgroup>` : '';
    const aktif = document.activeElement && w.contains(document.activeElement) ? document.activeElement.id : '';
    const isi = w.querySelector('.pf-isi'), gulir = isi ? isi.scrollTop : 0, samping = w.querySelector('.pf-gulir')?.scrollLeft || 0;
    const terkunci = tampil.filter(x => !pfOtomatis(x.k) && !pfBolehIsi(x.k)).length, sembunyi = s.kolom.length - tampil.length;
    w.innerHTML = `<div class="pf-kepala"><div class="d-flex align-items-center gap-2 mb-2"><h6 class="fw-bold mb-0 me-auto"><i class="fas fa-eye text-info me-2"></i>Pratinjau di Input Mutu</h6>
            <button type="button" class="btn btn-sm btn-outline-secondary" id="pf_contoh">${Object.values(PF.isi).some(v => !pfKosong(v)) ? 'Kosongkan' : 'Isi contoh'}</button></div>
        <div class="btn-group btn-group-sm w-100 mb-2" role="group" aria-label="Tampilan">${[['form', 'fa-list', 'Form Tunggal'], ['tabel', 'fa-table', 'Tabel Excel']].map(([m, i, t]) => `<button type="button" class="btn ${PF.mode === m ? 'btn-primary' : 'btn-outline-primary'}" aria-pressed="${PF.mode === m}" data-pf-mode="${m}"><i class="fas ${i} me-1"></i>${t}</button>`).join('')}</div>
        <div class="d-flex align-items-center gap-2"><label class="small text-nowrap" for="pf_unit">Dilihat oleh</label><select class="form-select form-select-sm" id="pf_unit"><option value="">Semua kolom terbuka</option>${opsi(s.unit.filter(u => u.pakai), 'Unit yang memakai formulir ini')}${opsi(s.unit.filter(u => !u.pakai), 'Unit lain')}</select></div>
        ${terkunci || sembunyi ? `<div class="small text-muted mt-2">${[terkunci ? `${terkunci} kolom terkunci untuk unit ini` : '', sembunyi ? `${sembunyi} kolom disembunyikan` : ''].filter(Boolean).join(', ')}.</div>` : ''}</div>
        <div class="pf-isi">${!tampil.length ? '<p class="text-muted text-center my-4">Belum ada kolom. Sisipkan kolom untuk melihat formulirnya.</p>'
            : PF.mode === 'form' ? `<div class="pf-kertas"><div class="pf-kisi">${tampil.map(x => pfIsian(x.k, x.i)).join('')}</div></div>` : pfTabel(tampil, hasil)}</div>`;
    w.querySelector('.pf-isi').scrollTop = gulir;
    if (samping && w.querySelector('.pf-gulir')) w.querySelector('.pf-gulir').scrollLeft = samping;
    pfTulisHasil(hasil); pfSorot(PF.sorot, false);
    if (aktif) document.getElementById(aktif)?.focus({ preventScroll: true });
}
function pfTulisHasil(hasil) { PF.wadah.querySelectorAll('[data-pf-hasil]').forEach(el => { el.value = hasil[el.dataset.pfHasil]; }); }
// Kolom yang sedang diatur ditandai di pratinjau
function pfSorot(kunci, gulir = true) {
    PF.sorot = kunci; if (!PF.wadah) return;
    PF.wadah.querySelectorAll('.sorot').forEach(e => e.classList.remove('sorot'));
    const el = kunci && PF.wadah.querySelector(`[data-pf-kolom="${CSS.escape(kunci)}"]`); if (!el) return;
    el.classList.add('sorot');
    const isi = PF.wadah.querySelector('.pf-isi'), a = el.getBoundingClientRect(), b = isi.getBoundingClientRect();
    if (gulir && (a.top < b.top || a.bottom > b.bottom)) isi.scrollTop += a.top - b.top - 40;       // hanya menggulir kotak pratinjau, bukan halaman
    const g = el.closest('.pf-gulir'); if (gulir && g) g.scrollLeft = el.offsetLeft - 60;
}
function pfSegarkan() { clearTimeout(PF.jam); PF.jam = setTimeout(() => pfGambar(false), 120); }
function pfMulai() { PF.isi = {}; PF.unit = ''; PF.mode = 'form'; PF.sorot = ''; PF.tanda = ''; pfGambar(true); }
function pfIsiContoh() {
    if (Object.values(PF.isi).some(v => !pfKosong(v))) { PF.isi = {}; return pfGambar(true); }
    const kini = new Date(), dua = x => String(x).padStart(2, '0'); let menit = 480, n = 0;
    PF.sumber().kolom.forEach(k => {
        const t = rkTipe(k), jam = `${dua(Math.floor(menit / 60) % 24)}:${dua(menit % 60)}`;
        if (t === 'calendar') PF.isi[k.kunci] = `${kini.getFullYear()}-${dua(kini.getMonth() + 1)}-${dua(kini.getDate())}`;
        else if (t === 'time') { PF.isi[k.kunci] = jam; menit += 25; }
        else if (t === 'number') PF.isi[k.kunci] = String([2, 3, 50, 20][n++ % 4]);
        else if (t === 'checkbox') PF.isi[k.kunci] = 'Ya';
        else if (t === 'dropdown') PF.isi[k.kunci] = pfOpsi(k)[0] || '';
        else if (t.startsWith('durasi_')) PF.isi[k.kunci] = t === 'durasi_hms' ? '00:30:00' : '00:30';
    });
    pfGambar(true);
}
function pfPasang(wadah, pengaturan) {
    Object.assign(PF, pengaturan, { wadah });
    wadah.classList.add('pf');
    if (!document.getElementById('pf-css')) document.head.insertAdjacentHTML('beforeend', `<style id="pf-css">${PF_CSS}</style>`);
    const isian = e => {
        if (e.target.id === 'pf_unit') { PF.unit = e.target.value; return pfGambar(true); }
        const k = e.target.dataset.pf; if (!k) return;
        PF.isi[k] = e.target.type === 'checkbox' ? (e.target.checked ? 'Ya' : 'Tidak') : e.target.value;
        pfTulisHasil(pfHitung(PF.sumber().kolom, PF.mode));
        const b = document.getElementById('pf_contoh'); if (b) b.textContent = 'Kosongkan';
    };
    wadah.addEventListener('input', isian); wadah.addEventListener('change', e => { if (e.target.type !== 'checkbox' && e.target.tagName !== 'SELECT') isian(e); });
    wadah.addEventListener('click', e => {
        const m = e.target.closest('[data-pf-mode]'), b = e.target.closest('[data-pf-buka]');
        if (m) { PF.mode = m.dataset.pfMode; pfGambar(true); }
        else if (b) { pfSorot(b.dataset.pfBuka, false); PF.buka(b.dataset.pfBuka); }
        else if (e.target.closest('#pf_contoh')) pfIsiContoh();
    });
}
