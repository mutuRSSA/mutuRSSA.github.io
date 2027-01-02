// =====================================================================
// rumus_kolom_builder.js - PEMBANGUN RUMUS KOLOM READONLY (Form Builder)
// =====================================================================
// Mengganti kotak "Formula Math Excel" dengan pilihan kalimat untuk pengguna awam.
// Yang DISIMPAN tetap sama: kolom.formula (teks Excel dengan [indeks]) dan kolom.format.
// Jadi Input Mutu, engine_mutu.js, dan database tidak perlu diubah.
//
//   teks rumus --rkUrai--> pohon (AST) --rkKenali--> model visual
//   model visual --rkSusun--> pohon --rkCetak--> teks rumus
//
// Rumus lama hanya dibuka secara visual bila hasil susun ulangnya TERBUKTI setara
// (rkNorm sama). Bila tidak, rumus dibiarkan apa adanya di mode "Ketik rumus".
// Rumus lama yang tidak disentuh tidak pernah ditulis ulang.
//
// Beda dengan rumus_builder.js: itu untuk N/D indikator (banyak baris, JSON),
// sedangkan ini untuk satu baris formulir.
// Butuh: config.js (esc). Uji contoh butuh HyperFormula (mesin yang sama dengan Input Mutu).
// =====================================================================

// ---------------------------------------------------------------------
// 1. TEKS -> POHON
// ---------------------------------------------------------------------
function rkToken(s) {
    const pola = /\s*(?:(\d+(?:\.\d+)?|\.\d+)|"((?:[^"])*)"|\[(\d+)\]|([A-Za-z_][A-Za-z0-9_.]*)|(<>|<=|>=|[-+*\/^&=<>(),:%]))/y;
    const out = []; let p = 0; s = String(s || '').trim();
    while (p < s.length) {
        pola.lastIndex = p;
        const m = pola.exec(s);
        if (!m) throw new Error('Tanda tidak dikenal di dekat "' + s.slice(p, p + 12) + '"');
        p = pola.lastIndex;
        if (m[1] !== undefined) out.push({ t: 'num', v: Number(m[1]) });
        else if (m[2] !== undefined) out.push({ t: 'str', v: m[2] });
        else if (m[3] !== undefined) out.push({ t: 'kol', i: Number(m[3]) });
        else if (m[4] !== undefined) out.push({ t: 'id', v: m[4].toUpperCase() });
        else out.push({ t: 's', v: m[5] });
    }
    return out;
}
const RK_KUAT = { '=': 1, '<>': 1, '<': 1, '>': 1, '<=': 1, '>=': 1, '&': 2, '+': 3, '-': 3, '*': 4, '/': 4, '^': 5 };
function rkUrai(teks) {
    const tk = rkToken(teks); let p = 0;
    const ada = v => tk[p] && tk[p].t === 's' && tk[p].v === v;
    const harus = v => { if (!ada(v)) throw new Error(`Kurang tanda "${v}"`); p++; };
    function primer() {
        const k = tk[p++];
        if (!k) throw new Error('Rumus terpotong');
        if (k.t === 'num' || k.t === 'str') return k;
        if (k.t === 'kol') {
            if (ada(':')) { p++; const b = tk[p++]; if (!b || b.t !== 'kol') throw new Error('Rentang kolom tidak lengkap'); return { t: 'rng', a: k.i, b: b.i }; }
            return k;
        }
        if (k.t === 'id') {
            harus('(');
            const args = [];
            if (!ada(')')) { args.push(ekspr(0)); while (ada(',')) { p++; args.push(ekspr(0)); } }
            harus(')');
            return { t: 'fn', n: k.v, args };
        }
        if (k.v === '(') { const e = ekspr(0); harus(')'); return e; }
        if (k.v === '-') { const e = eksprKuat(6); return e.t === 'num' ? { t: 'num', v: -e.v } : { t: 'neg', a: e }; }
        if (k.v === '+') return eksprKuat(6);
        throw new Error(`Tanda "${k.v}" tidak pada tempatnya`);
    }
    function eksprKuat(min) {
        let a = primer();
        for (;;) {
            if (ada('%')) { p++; a = { t: 'op', op: '/', a, b: { t: 'num', v: 100 } }; continue; }
            const k = tk[p];
            if (!k || k.t !== 's' || !RK_KUAT[k.v] || RK_KUAT[k.v] < min) return a;
            p++;
            a = { t: 'op', op: k.v, a, b: eksprKuat(RK_KUAT[k.v] + 1) };
        }
    }
    function ekspr() { return eksprKuat(1); }
    const hasil = ekspr(0);
    if (p < tk.length) throw new Error('Ada bagian rumus yang berlebih');
    return hasil;
}

// ---------------------------------------------------------------------
// 2. POHON -> TEKS, dan bentuk baku untuk membandingkan dua rumus
// ---------------------------------------------------------------------
const rkNum = v => ({ t: 'num', v });
const rkStr = v => ({ t: 'str', v: String(v ?? '').replace(/"/g, "'") });
const rkKol = i => ({ t: 'kol', i });
const rkOp = (op, a, b) => ({ t: 'op', op, a, b });
const rkFn = (n, ...args) => ({ t: 'fn', n, args });
const rkGabung = (daftar, op) => daftar.reduce((a, b) => rkOp(op, a, b));

function rkCetak(n, min = 0) {
    switch (n.t) {
        case 'num': return n.v < 0 && min > 3 ? `(${n.v})` : String(n.v);
        case 'str': return `"${n.v}"`;
        case 'kol': return `[${n.i}]`;
        case 'rng': return `[${n.a}]:[${n.b}]`;
        case 'neg': return `-${rkCetak(n.a, 6)}`;
        case 'fn': return `${n.n}(${n.args.map(a => rkCetak(a)).join(',')})`;
        default: {
            const k = RK_KUAT[n.op], t = rkCetak(n.a, k) + n.op + rkCetak(n.b, k + 1);
            return k < min ? `(${t})` : t;
        }
    }
}

// Urutan penjumlahan/perkalian/syarat, rentang vs daftar, dan 24*60 vs 1440 dianggap sama
function rkNorm(n) {
    const kolomRentang = a => a.t === 'rng' ? Array.from({ length: Math.abs(a.b - a.a) + 1 }, (_, x) => rkKol(Math.min(a.a, a.b) + x)) : [a];
    function jumlah(x, s, out) {
        if (x.t === 'op' && (x.op === '+' || x.op === '-')) { jumlah(x.a, s, out); jumlah(x.b, x.op === '-' ? -s : s, out); }
        else if (x.t === 'fn' && x.n === 'COUNTIF' && x.args[0] && x.args[0].t === 'rng') kolomRentang(x.args[0]).forEach(k => out.push((s > 0 ? '+' : '-') + rkNorm(rkFn('COUNTIF', k, x.args[1]))));
        else out.push((s > 0 ? '+' : '-') + rkNorm(x));
        return out;
    }
    if (n.t === 'op' && (n.op === '+' || n.op === '-') || n.t === 'fn' && n.n === 'COUNTIF' && n.args[0].t === 'rng') return `JML{${jumlah(n, 1, []).sort().join(' ')}}`;
    if (n.t === 'op' && (n.op === '*' || n.op === '/')) { const f = rkFaktor(n); return `KALI{${f.k}|${f.atas.map(rkNorm).sort()}|${f.bawah.map(rkNorm).sort()}}`; }
    if (n.t === 'op') return `(${rkNorm(n.a)}${n.op}${rkNorm(n.b)})`;
    if (n.t === 'neg') return `NEG(${rkNorm(n.a)})`;
    if (n.t === 'fn') {
        let a = n.args;
        if (n.n === 'AND' || n.n === 'OR') {
            const datar = x => x.t === 'fn' && x.n === n.n ? x.args.flatMap(datar) : [x];
            const isi = [...new Set(a.flatMap(datar).map(rkNorm))].sort();
            return isi.length === 1 ? isi[0] : `${n.n}(${isi})`;
        }
        if (/^(SUM|AVERAGE|MAX|MIN)$/.test(n.n)) return `${n.n}(${a.flatMap(kolomRentang).map(rkNorm).sort()})`;
        return `${n.n}(${a.map(rkNorm)})`;
    }
    return rkCetak(n);
}
// a*b/c*100 -> { k: konstanta, atas: [...], bawah: [...] }
function rkFaktor(n) {
    const f = { k: 1, atas: [], bawah: [] };
    (function jalan(x, balik) {
        if (x.t === 'op' && (x.op === '*' || x.op === '/')) { jalan(x.a, balik); jalan(x.b, x.op === '/' ? !balik : balik); }
        else if (x.t === 'num' && x.v !== 0) f.k = balik ? f.k / x.v : f.k * x.v;
        else (balik ? f.bawah : f.atas).push(x);
    })(n, false);
    f.k = Math.round(f.k * 1e9) / 1e9;
    return f;
}
function rkKolomDari(n, out = new Set()) {
    if (!n) return out;
    if (n.t === 'kol') out.add(n.i);
    if (n.t === 'rng') for (let i = Math.min(n.a, n.b); i <= Math.max(n.a, n.b); i++) out.add(i);
    [n.a, n.b, ...(n.args || [])].forEach(x => { if (x && typeof x === 'object') rkKolomDari(x, out); });
    return out;
}

// ---------------------------------------------------------------------
// 3. MODEL VISUAL
// ---------------------------------------------------------------------
const RK_JENIS = {
    waktu: { nama: 'Selisih waktu', ikon: 'fa-stopwatch', contoh: 'Jam datang sampai jam dilayani' },
    jika: { nama: 'Jika … maka …', ikon: 'fa-code-branch', contoh: 'Jika ≤ 60 menit maka "Ya"' },
    centang: { nama: 'Hitung jawaban', ikon: 'fa-check-double', contoh: 'Berapa langkah dijawab "Ya"' },
    persen: { nama: 'Persentase', ikon: 'fa-percent', contoh: 'Jumlah patuh ÷ jumlah sampel' },
    ringkas: { nama: 'Total atau rata-rata', ikon: 'fa-list-ol', contoh: 'Total dari beberapa kolom' },
    hitung: { nama: 'Hitungan bebas', ikon: 'fa-calculator', contoh: 'Tambah, kurang, kali, bagi' },
    ambil: { nama: 'Ambil jam / tanggal', ikon: 'fa-calendar-day', contoh: 'Jam saja dari tanggal-jam' }
};
const RK_SATUAN = { menit: 1440, jam: 24, hari: 1, detik: 86400 };
const RK_FUNGSI = { SUM: 'Total', AVERAGE: 'Rata-rata', MAX: 'Nilai terbesar', MIN: 'Nilai terkecil' };
const RK_OPERATOR = { '=': 'sama dengan', '<>': 'tidak sama dengan', '<=': 'paling banyak (≤)', '<': 'kurang dari (<)', '>=': 'paling sedikit (≥)', '>': 'lebih dari (>)', berisi: 'mengandung kata', tidak_berisi: 'tidak mengandung kata', kosong: 'belum diisi', tidak_kosong: 'sudah diisi' };
const RK_HITUNG = { '+': 'ditambah', '-': 'dikurangi', '*': 'dikali', '/': 'dibagi' };
const RK_FORMAT = { '': 'Angka / teks apa adanya', durasi_hm: 'Durasi jj:mm (dari menit)', durasi_hms: 'Durasi jj:mm:dd (dari menit)', jam_hm: 'Jam (HH:MM)', jam_hms: 'Jam (HH:MM:SS)', tanggal: 'Tanggal (DD/MM/YYYY)', tanggal_jam: 'Tanggal & jam' };

const rkTipe = k => { const t = String((k && k.tipe) || 'text').toLowerCase(); return ({ numeric: 'number', date: 'calendar' })[t] || t; };
const rkBerwaktu = k => !!k && (['calendar', 'time'].includes(rkTipe(k)) || (rkTipe(k) === 'readonly' && ['jam_hm', 'jam_hms', 'tanggal', 'tanggal_jam'].includes(k.format)));
const rkBerangka = k => !!k && (rkTipe(k) === 'number' || (rkTipe(k) === 'readonly' && !rkBerwaktu(k)));
const rkBerpilihan = k => !!k && ['checkbox', 'dropdown'].includes(rkTipe(k));

function rkModelBaru(jenis, kolom = [], boleh = () => true) {
    const pilih = (f, n) => { const d = kolom.map((k, i) => i).filter(i => f(kolom[i]) && boleh(i)); return d.length === n ? d : []; };
    const dasar = { jenis, bulat: null, kosong: 'biarkan', galat: false };
    if (jenis === 'waktu') { let w = pilih(rkBerwaktu, 2); if (!w.length) w = pilih(k => rkTipe(k) === 'time', 2); return { ...dasar, bulat: 2, kosong: 'kosong', mulai: { i: w[0] ?? '', j: '' }, selesai: { i: w[1] ?? '', j: '' }, satuan: 'menit', malam: false }; }
    if (jenis === 'persen') return { ...dasar, bulat: 2, kosong: 'kosong', galat: true, atas: [''], bawah: [''], kali: 100 };
    if (jenis === 'centang') return { ...dasar, bulat: 2, kolom: [], nilai: 'Ya', hasil: 'jumlah', sebut: 'semua', lawan: 'Tidak', ya: '1', tidak: '0' };
    if (jenis === 'ringkas') return { ...dasar, fungsi: 'SUM', kolom: [] };
    if (jenis === 'hitung') return { ...dasar, kosong: 'kosong', langkah: [{ op: '+', n: { k: 'kolom', i: '' } }, { op: '+', n: { k: 'kolom', i: '' } }] };
    if (jenis === 'ambil') return { ...dasar, i: '' };
    return { ...dasar, kosong: 'kosong', cabang: [{ syarat: [rkSyaratBaru()], hasil: { k: 'teks', v: 'Ya' } }], lain: { k: 'teks', v: 'Tidak' } };
}
const rkSyaratBaru = () => ({ kiri: { k: 'kolom', i: '' }, op: '=', nilai: '', hubung: 'dan' });
const rkAngkaTeks = v => { const t = String(v ?? '').trim().replace(',', '.'); return /^-?\d+(\.\d+)?$/.test(t) ? Number(t) : null; };

// Model -> { ast, masalah }. masalah berisi kalimat untuk pengguna; ast null bila belum lengkap.
function rkSusun(m, kolom) {
    const masalah = [];
    const kurang = t => { if (!masalah.includes(t)) masalah.push(t); return rkNum(0); };
    const kol = (i, t) => i === '' || i === null || i === undefined ? kurang(t) : !kolom[i] ? kurang(`Kolom [${i}] tidak ada di formulir ini`) : rkKol(Number(i));
    const angka = (v, t) => { const a = rkAngkaTeks(v); return a === null ? kurang(t) : rkNum(a); };
    const hitungNilai = (daftar, nilai) => rkGabung(daftar.map(i => rkFn('COUNTIF', kol(i, 'Pilih kolomnya'), rkStr(nilai))), '+');

    function inti(x) {
        if (x.jenis === 'waktu') {
            const titik = (w, t) => { const a = kol(w.i, t); return w.j === '' || w.j === undefined ? a : rkOp('+', a, kol(w.j, t)); };
            let d = rkOp('-', titik(x.selesai, 'Pilih kolom waktu selesai'), titik(x.mulai, 'Pilih kolom waktu mulai'));
            if (x.mulai.i !== '' && x.mulai.i === x.selesai.i && x.mulai.j === x.selesai.j) kurang('Waktu mulai dan selesai memakai kolom yang sama');
            // MOD(x+1,1): MOD bilangan negatif di HyperFormula tetap negatif (beda dengan Excel)
            if (x.malam) d = rkFn('MOD', rkOp('+', d, rkNum(1)), rkNum(1));
            return x.satuan === 'hari' ? d : rkOp('*', d, rkNum(RK_SATUAN[x.satuan]));
        }
        if (x.jenis === 'persen') return rkOp('*', rkOp('/', rkGabung(x.atas.map(i => kol(i, 'Pilih kolom bagian (pembilang)')), '+'), rkGabung(x.bawah.map(i => kol(i, 'Pilih kolom keseluruhan (penyebut)')), '+')), rkNum(x.kali));
        if (x.jenis === 'ringkas') return x.kolom.length ? rkFn(x.fungsi, ...x.kolom.map(i => kol(i, ''))) : kurang('Pilih minimal satu kolom');
        if (x.jenis === 'ambil') return kol(x.i, 'Pilih kolom yang diambil');
        if (x.jenis === 'hitung') return langkah(x.langkah);
        if (x.jenis === 'centang') {
            if (!x.kolom.length) return kurang('Pilih minimal satu kolom jawaban');
            if (!String(x.nilai).trim()) return kurang('Isi jawaban yang dihitung');
            if (x.hasil === 'semua') {
                const sama = x.kolom.map(i => rkOp('=', kol(i, ''), nilaiLiteral(x.nilai)));
                return rkFn('IF', sama.length > 1 ? rkFn('AND', ...sama) : sama[0], nilaiLiteral(x.ya), nilaiLiteral(x.tidak));
            }
            const ya = hitungNilai(x.kolom, x.nilai);
            if (x.hasil === 'jumlah') return ya;
            return rkOp('*', rkOp('/', ya, x.sebut === 'terisi' ? rkOp('+', ya, hitungNilai(x.kolom, x.lawan)) : rkNum(x.kolom.length)), rkNum(100));
        }
        if (x.jenis === 'jika') return x.cabang.reduceRight((lain, c) => rkFn('IF', syarat(c.syarat), hasil(c.hasil), lain), hasil(x.lain));
        return kurang('Pilih jenis rumus');
    }
    const nilaiLiteral = v => { const a = rkAngkaTeks(v); return a === null ? rkStr(v) : rkNum(a); };
    const operand = n => n.k === 'angka' ? angka(n.v, 'Isi angka pada hitungan') : n.k === 'grup' ? langkah(n.langkah) : kol(n.i, 'Pilih kolom pada hitungan');
    const langkah = d => d.slice(1).reduce((a, l) => rkOp(l.op, a, operand(l.n)), operand(d[0].n));
    const bulatkan = (x, a) => x.bulat === null || x.bulat === '' || x.bulat === undefined ? a : rkFn('ROUND', a, rkNum(Number(x.bulat)));
    const perluBulat = x => !(x.jenis === 'centang' && x.hasil !== 'persen') && x.jenis !== 'ambil' && x.jenis !== 'jika';
    const lengkapInti = x => perluBulat(x) ? bulatkan(x, inti(x)) : inti(x);
    function hasil(h) {
        if (h.k === 'kosong') return rkStr('');
        if (h.k === 'angka') return angka(h.v, 'Isi angka hasilnya');
        if (h.k === 'kolom') return kol(h.i, 'Pilih kolom untuk hasil');
        if (h.k === 'hitung') return lengkapInti(h.m);
        return String(h.v ?? '').trim() === '' ? kurang('Isi teks hasilnya') : rkStr(h.v);
    }
    function satuSyarat(s) {
        const kiri = s.kiri.k === 'kolom' ? kol(s.kiri.i, 'Pilih kolom pada syarat') : lengkapInti(s.kiri.m);
        if (s.op === 'kosong' || s.op === 'tidak_kosong') return rkOp(s.op === 'kosong' ? '=' : '<>', kiri, rkStr(''));
        if (s.nk !== undefined) return rkOp(s.op, kiri, kol(s.nk, 'Pilih kolom pembanding'));
        if (String(s.nilai ?? '').trim() === '') return kurang('Isi nilai pembanding pada syarat');
        if (s.op === 'berisi' || s.op === 'tidak_berisi') { const c = rkFn('ISNUMBER', rkFn('SEARCH', rkStr(s.nilai), kiri)); return s.op === 'berisi' ? c : rkFn('NOT', c); }
        const tipe = s.kiri.k === 'kolom' && kolom[s.kiri.i] ? rkTipe(kolom[s.kiri.i]) : 'number';
        let c;
        if (tipe === 'calendar' && (c = /^(\d{4})-(\d\d)-(\d\d)$/.exec(s.nilai))) return rkOp(s.op, kiri, rkFn('DATE', rkNum(+c[1]), rkNum(+c[2]), rkNum(+c[3])));
        if (tipe === 'time' && (c = /^(\d\d):(\d\d)/.exec(s.nilai))) return rkOp(s.op, kiri, rkFn('TIME', rkNum(+c[1]), rkNum(+c[2]), rkNum(0)));
        if (['<', '>', '<=', '>='].includes(s.op) && rkAngkaTeks(s.nilai) === null) return kurang('Syarat lebih/kurang dari harus dibandingkan dengan angka');
        return rkOp(s.op, kiri, nilaiLiteral(s.nilai));
    }
    function syarat(daftar) {
        const grup = [[]];
        daftar.forEach((s, j) => { if (j && s.hubung === 'atau') grup.push([]); grup[grup.length - 1].push(satuSyarat(s)); });
        const dan = grup.map(g => g.length > 1 ? rkFn('AND', ...g) : g[0]);
        return dan.length > 1 ? rkFn('OR', ...dan) : dan[0];
    }

    let ast = lengkapInti(m);
    if (m.galat) ast = rkFn('IFERROR', ast, rkStr(''));
    if (m.kosong !== 'biarkan' && !masalah.length) {
        // Kotak centang yang belum disentuh memang kosong tetapi disimpan "Tidak", jadi tidak ikut syarat kelengkapan
        const wajib = [...rkKolomDari(ast)].filter(i => rkTipe(kolom[i]) !== 'checkbox').sort((a, b) => a - b).map(i => rkOp('=', rkKol(i), rkStr('')));
        if (wajib.length) ast = rkFn('IF', wajib.length > 1 ? rkFn('OR', ...wajib) : wajib[0], m.kosong === 'nol' ? rkNum(0) : rkStr(''), ast);
    }
    return { ast: masalah.length ? null : ast, masalah };
}

// ---------------------------------------------------------------------
// 4. RUMUS LAMA -> MODEL VISUAL (null bila tidak bisa digambarkan persis)
// ---------------------------------------------------------------------
function rkKenali(teks, kolom) {
    let ast;
    try { ast = rkUrai(teks); } catch (e) { return null; }
    const baku = rkNorm(ast);
    const cocok = m => { if (!m) return null; try { const s = rkSusun(m, kolom); return s.ast && rkNorm(s.ast) === baku ? m : null; } catch (e) { return null; } };
    const fn = (n, nama, banyak) => n.t === 'fn' && n.n === nama && (banyak === undefined || n.args.length === banyak);
    const kosongStr = n => n.t === 'str' && n.v === '';
    const gagal = () => { throw new Error('tidak dikenal'); };
    const coba = f => { try { return f(); } catch (e) { return null; } };
    const jml = (n, s = 1) => n.t === 'op' && (n.op === '+' || n.op === '-') ? [...jml(n.a, s), ...jml(n.b, n.op === '-' ? -s : s)] : [{ s, n }];
    const literal = n => n.t === 'num' ? String(n.v) : n.t === 'str' ? n.v : gagal();
    const rentang = n => n.t === 'kol' || n.t === 'rng' ? [...rkKolomDari(n)] : gagal();
    const kolomJumlah = n => jml(n).map(x => x.s > 0 && x.n.t === 'kol' ? x.n.i : gagal());

    function titikWaktu(daftar) {
        const k = daftar.map(x => x.n.t === 'kol' ? x.n.i : gagal());
        if (k.length > 2) gagal();
        if (k.length === 2 && rkTipe(kolom[k[1]]) === 'calendar' && rkTipe(kolom[k[0]]) !== 'calendar') k.reverse();
        return { i: k[0], j: k[1] ?? '' };
    }
    const P = {
        waktu(n) {
            const f = rkFaktor(n), satuan = Object.keys(RK_SATUAN).find(s => RK_SATUAN[s] === f.k);
            if (!satuan || f.atas.length !== 1 || f.bawah.length) gagal();
            let d = f.atas[0], malam = false;
            if (fn(d, 'MOD', 2) && rkNorm(d.args[1]) === '1') { malam = true; d = d.args[0]; }
            let t = jml(d);
            if (malam) t = t.filter(x => !(x.n.t === 'num' && x.n.v === 1));
            const selesai = titikWaktu(t.filter(x => x.s > 0)), mulai = titikWaktu(t.filter(x => x.s < 0));
            if (selesai.i === undefined || mulai.i === undefined) gagal();
            if (satuan === 'hari' || satuan === 'jam') if (!rkBerwaktu(kolom[selesai.i]) || !rkBerwaktu(kolom[mulai.i])) gagal();
            return { jenis: 'waktu', mulai, selesai, satuan, malam };
        },
        persen(n) {
            const f = rkFaktor(n);
            if (![100, 1000].includes(f.k) || f.atas.length !== 1 || f.bawah.length !== 1) gagal();
            return { jenis: 'persen', atas: kolomJumlah(f.atas[0]), bawah: kolomJumlah(f.bawah[0]), kali: f.k };
        },
        centang(n) {
            const hitung = x => {
                const k = []; let nilai;
                jml(x).forEach(y => { if (y.s < 0 || !fn(y.n, 'COUNTIF', 2)) gagal(); const v = literal(y.n.args[1]); if (nilai !== undefined && v !== nilai) gagal(); nilai = v; k.push(...rentang(y.n.args[0])); });
                return { kolom: k, nilai };
            };
            const bawaan = { jenis: 'centang', hasil: 'jumlah', sebut: 'semua', lawan: 'Tidak', ya: '1', tidak: '0' };
            if (fn(n, 'IF', 3) && fn(n.args[0], 'AND')) {
                let nilai; const k = n.args[0].args.map(a => { if (a.t !== 'op' || a.op !== '=' || a.a.t !== 'kol') gagal(); const v = literal(a.b); if (v === '' || nilai !== undefined && v !== nilai) gagal(); nilai = v; return a.a.i; });
                return { ...bawaan, hasil: 'semua', kolom: k, nilai, ya: literal(n.args[1]), tidak: literal(n.args[2]) };
            }
            const f = rkFaktor(n);
            if (f.atas.length !== 1) gagal();
            const ya = hitung(f.atas[0]);
            if (!f.bawah.length) return f.k === 1 ? { ...bawaan, ...ya } : { ...bawaan, ...ya, hasil: 'persen' };
            const lawan = jml(f.bawah[0]).map(x => fn(x.n, 'COUNTIF', 2) ? literal(x.n.args[1]) : gagal()).find(v => v !== ya.nilai);
            return { ...bawaan, ...ya, hasil: 'persen', sebut: 'terisi', lawan };
        },
        ringkas(n) { return n.t === 'fn' && RK_FUNGSI[n.n] ? { jenis: 'ringkas', fungsi: n.n, kolom: [...new Set(n.args.flatMap(rentang))] } : gagal(); },
        ambil(n) { return n.t === 'kol' ? { jenis: 'ambil', i: n.i } : gagal(); },
        hitung(n) {
            const operand = x => x.t === 'kol' ? { k: 'kolom', i: x.i } : x.t === 'num' ? { k: 'angka', v: String(x.v) } : x.t === 'op' ? { k: 'grup', langkah: urut(x) } : gagal();
            const urut = x => x.t === 'op' ? (RK_HITUNG[x.op] ? [...urut(x.a), { op: x.op, n: operand(x.b) }] : gagal()) : [{ op: '+', n: operand(x) }];
            const l = urut(n); return l.length > 1 ? { jenis: 'hitung', langkah: l } : gagal();
        }
    };
    // Hitungan di dalam syarat / hasil "jika"
    function bersarang(n, hanya = ['waktu', 'persen', 'centang', 'ringkas', 'hitung']) {
        let bulat = null, x = n;
        if (fn(x, 'ROUND', 2) && x.args[1].t === 'num') { bulat = x.args[1].v; x = x.args[0]; }
        for (const j of hanya) { const m = coba(() => P[j](x)); if (m && !(j === 'centang' && m.hasil === 'semua')) return { bulat, kosong: 'biarkan', galat: false, ...m }; }
        return gagal();
    }
    function jika(n) {
        const cabang = [];
        while (fn(n, 'IF', 3)) { cabang.push({ syarat: syarat(n.args[0]), hasil: hasil(n.args[1]) }); n = n.args[2]; }
        return cabang.length ? { jenis: 'jika', cabang, lain: hasil(n) } : gagal();
    }
    function hasil(n) {
        if (n.t === 'str') return n.v === '' ? { k: 'kosong' } : { k: 'teks', v: n.v };
        if (n.t === 'num') return { k: 'angka', v: String(n.v) };
        if (n.t === 'kol') return { k: 'kolom', i: n.i };
        return { k: 'hitung', m: bersarang(n) };
    }
    function syarat(n) {
        const datar = (x, f) => fn(x, f) ? x.args.flatMap(a => datar(a, f)) : [x];
        return datar(n, 'OR').flatMap((g, gi) => datar(g, 'AND').map((s, j) => ({ ...atom(s), hubung: gi && !j ? 'atau' : 'dan' })));
    }
    function atom(n) {
        let op, x = n;
        if (fn(x, 'NOT', 1)) { op = 'tidak_berisi'; x = x.args[0]; } else op = 'berisi';
        if (fn(x, 'ISNUMBER', 1) && fn(x.args[0], 'SEARCH', 2)) return { kiri: { k: 'kolom', i: x.args[0].args[1].t === 'kol' ? x.args[0].args[1].i : gagal() }, op, nilai: literal(x.args[0].args[0]) };
        if (n.t !== 'op' || RK_KUAT[n.op] !== 1) gagal();
        let { a, b } = n, o = n.op;
        if (a.t === 'num' || a.t === 'str') { [a, b] = [b, a]; o = ({ '<': '>', '>': '<', '<=': '>=', '>=': '<=' })[o] || o; }
        const kiri = a.t === 'kol' ? { k: 'kolom', i: a.i } : { k: 'hitung', m: bersarang(a) };
        if (kosongStr(b) && (o === '=' || o === '<>')) return { kiri, op: o === '=' ? 'kosong' : 'tidak_kosong', nilai: '' };
        if (b.t === 'kol') return { kiri, op: o, nilai: '', nk: b.i };
        const dua = v => String(v).padStart(2, '0');
        if (fn(b, 'DATE', 3)) { const [y, m, d] = b.args.map(literal); return { kiri, op: o, nilai: `${y}-${dua(m)}-${dua(d)}` }; }
        if (fn(b, 'TIME', 3)) { const [h, m] = b.args.map(literal); return { kiri, op: o, nilai: `${dua(h)}:${dua(m)}` }; }
        return { kiri, op: o, nilai: literal(b) };
    }
    function calon(n, tambahan) {
        let galat = false, bulat = null, x = n;
        if (fn(x, 'IFERROR', 2) && kosongStr(x.args[1])) { galat = true; x = x.args[0]; }
        if (fn(x, 'ROUND', 2) && x.args[1].t === 'num') { bulat = x.args[1].v; x = x.args[0]; }
        for (const j of ['waktu', 'persen', 'centang', 'ringkas', 'ambil', 'hitung']) {
            const m = coba(() => P[j](x)), h = m && cocok({ bulat, galat, ...m, ...tambahan });
            if (h) return h;
        }
        const m = coba(() => jika(x));
        return m && cocok({ bulat, galat, ...m, ...tambahan });
    }
    // IF(OR([a]="",[b]=""), "" atau 0, ...) = pilihan "bila isian belum lengkap"
    if (fn(ast, 'IF', 3)) {
        const g = ast.args[1], k = kosongStr(g) ? 'kosong' : g.t === 'num' && g.v === 0 ? 'nol' : null;
        const m = k && calon(ast.args[2], { kosong: k });
        if (m) return m;
    }
    return calon(ast, { kosong: 'biarkan' });
}

// Buka rumus lama: model + pembanding supaya rumus yang tidak diubah tetap ditulis persis seperti aslinya
function rkBuka(teks, kolom) {
    const asli = String(teks || '').trim();
    const m = asli ? rkKenali(asli, kolom) : null;
    return { asli, m, dasar: m ? rkCetak(rkSusun(m, kolom).ast) : null };
}

// ---------------------------------------------------------------------
// 5. PENJELASAN DALAM KALIMAT
// ---------------------------------------------------------------------
function rkJelaskan(m, kolom) {
    const K = i => i === '' || i === undefined || !kolom[i] ? '…' : `${kolom[i].judul || 'Kolom ' + i}`;
    const daftar = (d, h) => d.length < 2 ? d.join('') : d.slice(0, -1).join(', ') + ` ${h} ` + d[d.length - 1];
    const titik = w => K(w.i) + (w.j !== '' && w.j !== undefined ? ' ' + K(w.j) : '');
    const q = v => /^\d{4}-\d\d-\d\d$/.test(v) ? v.split('-').reverse().join('/') : /^\d\d:\d\d$/.test(v) ? v : rkAngkaTeks(v) === null ? `"${v}"` : String(v).replace('.', ',');
    const lk = (d, luar) => { const t = d.map((l, j) => (j ? ({ '+': ' + ', '-': ' − ', '*': ' × ', '/': ' ÷ ' })[l.op] : '') + (l.n.k === 'angka' ? q(l.n.v || '…') : l.n.k === 'grup' ? `(${lk(l.n.langkah)})` : K(l.n.i))); // kurung otomatis: hitungan berurutan
        let s = t[0]; for (let j = 1; j < t.length; j++) { if (j > 1 && '*/'.includes(d[j].op) && '+-'.includes(d[j - 1].op)) s = `(${s})`; s += t[j]; } return s; };
    function inti(x) {
        switch (x.jenis) {
            case 'waktu': return `selisih waktu (${x.satuan}) dari ${titik(x.mulai)} sampai ${titik(x.selesai)}${x.malam ? ' (boleh melewati tengah malam)' : ''}`;
            case 'persen': { const g = d => d.length > 1 ? `(${d.map(K).join(' + ')})` : K(d[0]); return `${g(x.atas)} ÷ ${g(x.bawah)} × ${x.kali}`; }
            case 'ringkas': return `${RK_FUNGSI[x.fungsi].toLowerCase()} dari ${daftar(x.kolom.map(K), 'dan') || '…'}`;
            case 'ambil': return `isi kolom ${K(x.i)}`;
            case 'hitung': return lk(x.langkah);
            case 'centang': {
                const d = x.kolom.length > 4 ? `${x.kolom.length} kolom jawaban` : daftar(x.kolom.map(K), 'dan') || '…';
                return x.hasil === 'semua' ? `${q(x.ya)} bila semuanya berisi ${q(x.nilai)} (${d}), selain itu ${q(x.tidak)}`
                    : x.hasil === 'jumlah' ? `banyaknya jawaban ${q(x.nilai)} dari ${d}`
                    : `persentase jawaban ${q(x.nilai)} dari ${d}${x.sebut === 'terisi' ? ` (hanya yang dijawab ${q(x.nilai)} atau ${q(x.lawan)})` : ''}`;
            }
            case 'jika': return x.cabang.map((c, i) => `${i ? 'jika tidak, dan ' : 'jika '}${c.syarat.map((s, j) => (j ? ` ${s.hubung} ` : '') + sy(s)).join('')}, hasilnya ${hs(c.hasil)}`).join('; ') + `; selain itu ${hs(x.lain)}`;
        }
        return '…';
    }
    const hs = h => h.k === 'kosong' ? 'dikosongkan' : h.k === 'kolom' ? K(h.i) : h.k === 'hitung' ? inti(h.m) : q(h.v || '…');
    const sy = s => `${s.kiri.k === 'kolom' ? K(s.kiri.i) : inti(s.kiri.m)} ${RK_OPERATOR[s.op].replace(/ \(.*\)/, '')}${/kosong/.test(s.op) ? '' : ' ' + (s.nk !== undefined ? K(s.nk) : q(s.nilai || '…'))}`;
    const t = inti(m);
    return t.charAt(0).toUpperCase() + t.slice(1) + '.';
}
// Untuk rumus yang hanya bisa diketik: terjemahan per fungsi
function rkJelaskanTeks(teks, kolom) {
    const K = i => kolom[i] ? kolom[i].judul || `[${i}]` : `[${i}]`;
    const B = { '=': 'sama dengan', '<>': 'tidak sama dengan', '<': 'kurang dari', '>': 'lebih dari', '<=': 'paling banyak', '>=': 'paling sedikit', '+': '+', '-': '−', '*': '×', '/': '÷', '&': 'disambung', '^': 'pangkat' };
    const j = (n, dalam) => {
        if (n.t === 'num') return String(n.v).replace('.', ',');
        if (n.t === 'str') return n.v === '' ? 'kosong' : `"${n.v}"`;
        if (n.t === 'kol') return K(n.i);
        if (n.t === 'rng') return `${K(n.a)} s.d. ${K(n.b)}`;
        if (n.t === 'neg') return '−' + j(n.a, 1);
        if (n.t === 'op') { const s = `${j(n.a, 1)} ${B[n.op]} ${j(n.b, 1)}`; return dalam && RK_KUAT[n.op] > 1 ? `(${s})` : s; }
        const a = n.args.map(x => j(x));
        switch (n.n) {
            case 'IF': return `jika ${a[0]} maka ${a[1]}${a[2] !== undefined ? `, selain itu ${a[2]}` : ''}`;
            case 'AND': return n.args.map((x, i) => x.t === 'fn' && x.n === 'OR' ? `(${a[i]})` : a[i]).join(' dan '); case 'OR': return a.join(' atau '); case 'NOT': return `bukan (${a[0]})`;
            case 'LEFT': return `${a[1] || 1} huruf pertama dari ${a[0]}`; case 'RIGHT': return `${a[1] || 1} huruf terakhir dari ${a[0]}`;
            case 'TEXT': return `${a[0]} ditulis dengan format ${a[1]}`; case 'ROUND': return `${a[0]} dibulatkan ${a[1]} desimal`;
            case 'COUNTIF': return `banyaknya ${a[1]} di ${a[0]}`; case 'COUNTA': return `banyaknya isian di ${a.join(', ')}`;
            case 'SUM': return `total ${a.join(', ')}`; case 'AVERAGE': return `rata-rata ${a.join(', ')}`; case 'MAX': return `nilai terbesar ${a.join(', ')}`; case 'MIN': return `nilai terkecil ${a.join(', ')}`;
            case 'IFERROR': return `${a[0]} (bila gagal dihitung: ${a[1]})`;
            default: return `${n.n}(${a.join('; ')})`;
        }
    };
    const s = j(rkUrai(teks)); return s.charAt(0).toUpperCase() + s.slice(1) + '.';
}

// ---------------------------------------------------------------------
// 6. UJI CONTOH: mesin & aturan tampil sama dengan input_mutu.html
// ---------------------------------------------------------------------
const rkHfKonfig = { licenseKey: 'gpl-v3', dateFormats: ['YYYY-MM-DD', 'DD/MM/YYYY', 'YYYY/MM/DD'], timeFormats: ['hh:mm', 'hh:mm:ss', 'hh:mm:ss.sss'], evaluateNullToZero: true, leapYear1900: false, nullDate: { year: 1899, month: 12, day: 30 }, nullYear: 30, precisionEpsilon: 1e-13, precisionRounding: 14, smartRounding: true };
const rkHuruf = i => { let s = ''; for (i++; i; i = Math.floor((i - 1) / 26)) s = String.fromCharCode(65 + (i - 1) % 26) + s; return s; };
function rkTampil(v, f) {
    if (typeof v !== 'number') return String(v);
    const dua = x => String(x).padStart(2, '0');
    if (/^durasi_/.test(f)) { const s = Math.round(Math.abs(v) * 60); return (v < 0 && s ? '-' : '') + `${dua(Math.floor(s / 3600))}:${dua(Math.floor(s % 3600 / 60))}` + (f === 'durasi_hms' ? ':' + dua(s % 60) : ''); }
    if (f) {
        const hari = Math.floor(v), d = new Date(Date.UTC(1899, 11, 30) + (hari * 86400 + Math.round((v - hari) * 86400)) * 1000);
        const jam = `${dua(d.getUTCHours())}:${dua(d.getUTCMinutes())}`, dt = ':' + dua(d.getUTCSeconds()), tgl = `${dua(d.getUTCDate())}/${dua(d.getUTCMonth() + 1)}/${d.getUTCFullYear()}`;
        return f === 'jam_hm' ? jam : f === 'jam_hms' ? jam + dt : f === 'tanggal' ? tgl : `${tgl} ${jam}${dt}`;
    }
    return String(Math.round(v * 1e6) / 1e6).replace('.', ',');
}
// isi: { indeks: nilai mentah } -> { nilai } atau { galat }
function rkHitungContoh(kolom, idx, formula, isi, HF) {
    const baris = kolom.map((k, i) => {
        const f = i === idx ? formula : rkTipe(k) === 'readonly' ? k.formula : '';
        if (f) return '=' + String(f).replace(/\[(\d+)\]/g, (m, n) => rkHuruf(Number(n)) + '1');
        const v = isi[i]; return v === undefined || v === '' ? null : v;
    });
    const hf = HF.buildFromArray([baris], rkHfKonfig);
    const v = hf.getCellValue({ sheet: 0, row: 0, col: idx }); hf.destroy();
    return v && typeof v === 'object' ? { galat: v.value } : { nilai: v === null ? '' : v };
}

// ---------------------------------------------------------------------
// 7. MENJAGA NOMOR KOLOM
// ---------------------------------------------------------------------
// Kolom baru (belum tersimpan) dihapus: nomor kolom di kanannya turun satu, rumus ikut disesuaikan
const rkGeserIndeks = (teks, hapus) => String(teks || '').replace(/\[(\d+)\]/g, (m, n) => Number(n) > hapus ? `[${n - 1}]` : m);
function rkKolomRumusTeks(teks) { try { return rkKolomDari(rkUrai(teks)); } catch (e) { return new Set([...String(teks || '').matchAll(/\[(\d+)\]/g)].map(m => Number(m[1]))); } }
// Kolom yang tidak boleh dipilih karena akan membuat rumus berputar (dirinya sendiri dan yang bergantung padanya)
function rkTerlarang(kolom, idx) {
    const s = new Set([idx]); let n;
    do { n = s.size; kolom.forEach((k, i) => { if (!s.has(i) && rkTipe(k) === 'readonly' && [...rkKolomRumusTeks(k.formula)].some(x => s.has(x))) s.add(i); }); } while (s.size > n);
    return s;
}

// ---------------------------------------------------------------------
// 8. TAMPILAN (dipakai form_builder.html)
// ---------------------------------------------------------------------
// RKB.kolom() -> [{judul,tipe,opsi,formula,format,sembunyi}] dari layar; RKB.berubah() setelah rumus berubah
const RKB = { kolom: () => [], berubah: () => {} };
const rkBaris = el => el.closest('.kolom-row');
const rkIndeks = row => [...row.parentElement.querySelectorAll('.kolom-row')].indexOf(row);

const RK_CSS = `
.rk{--rk:#0e7490;--rk-muda:#ecfeff;--rk-garis:#cbd5e1;border:1px solid var(--rk-garis);border-radius:10px;background:#fff;color:#1f2937}
.rk-ringkas{display:flex;gap:12px;align-items:flex-start;padding:12px 14px;flex-wrap:wrap}
.rk-ringkas>div{flex:1 1 320px;min-width:0}.rk-kalimat{font-weight:600;overflow-wrap:anywhere}
.rk code{color:#475569;overflow-wrap:anywhere}
.rk-panel{border-top:1px solid var(--rk-garis);display:grid;grid-template-columns:minmax(0,1fr) 300px}
.rk-kiri{padding:16px}.rk-kanan{padding:16px;background:#f8fafc;border-left:1px solid var(--rk-garis);border-radius:0 0 10px 0}
.rk-judul{font-weight:700;font-size:.9rem;margin:0 0 8px}
.rk-jenis{display:grid;grid-template-columns:repeat(auto-fill,minmax(165px,1fr));gap:8px;margin-bottom:18px}
.rk-jenis button{border:1px solid var(--rk-garis);background:#fff;border-radius:8px;text-align:left;padding:9px 11px;color:inherit;min-height:62px}
.rk-jenis button:hover{border-color:var(--rk)}.rk-jenis button[aria-pressed=true]{border-color:var(--rk);background:var(--rk-muda);box-shadow:inset 0 0 0 1px var(--rk)}
.rk-jenis b{display:block;font-size:.88rem}.rk-jenis small{color:#64748b;font-size:.78rem;line-height:1.25;display:block}.rk-jenis i{color:var(--rk);width:1.3em}
.rk-kal{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:8px}
.rk-kal>span{font-size:.9rem}.rk-kal .kt{flex:none;min-width:92px;color:#475569}
.rk .form-select-sm,.rk .form-control-sm{width:auto;max-width:100%;border-color:#94a3b8;font-size:.88rem}
.rk .rk-belum{border-color:#d97706;background-color:#fffbeb}
.rk-blok{border:1px solid var(--rk-garis);border-radius:8px;padding:10px 12px;margin-bottom:10px;background:#fff}
.rk-dalam{flex:1 1 100%;border-left:3px solid var(--rk);padding:8px 0 2px 12px;margin:2px 0 4px}
.rk-pil{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px}
.rk-pil button{border:1px solid #94a3b8;background:#fff;border-radius:999px;padding:4px 12px;font-size:.86rem;color:inherit}
.rk-pil button[aria-pressed=true]{background:var(--rk);border-color:var(--rk);color:#fff}
.rk-opsi{border-top:1px solid #e2e8f0;margin-top:14px;padding-top:12px}
.rk-x{border:0;background:none;color:#b91c1c;padding:2px 8px;font-size:1rem;line-height:1}
.rk-hasil{border-radius:8px;padding:10px 12px;background:#fff;border:1px solid var(--rk-garis);margin-top:12px}
.rk-hasil output{display:block;font-size:1.5rem;font-weight:700;line-height:1.2;overflow-wrap:anywhere}
.rk-contoh label{display:block;font-size:.82rem;color:#475569;margin-top:8px}.rk-contoh .form-control-sm,.rk-contoh .form-select-sm{width:100%}
.rk-kaki{grid-column:1/-1;border-top:1px solid var(--rk-garis);padding:10px 16px;display:flex;gap:8px;flex-wrap:wrap;align-items:center}
.rk{container-type:inline-size}@container(max-width:760px){.rk-panel{grid-template-columns:minmax(0,1fr)}.rk-kanan{border-left:0;border-top:1px solid var(--rk-garis);border-radius:0}}
@media(max-width:900px){.rk .form-select-sm,.rk .form-control-sm{min-height:40px}}
`;

// Isi kolom rumus di satu baris kolom Form Builder (menggantikan dua .fb-dep-formula lama).
// .fb-col-formula dan .fb-col-format tetap ada, jadi prosesSimpanSchema membacanya seperti biasa.
function rkHtmlBaris(formula, format) {
    return `<div class="rk"><input type="hidden" class="fb-col-formula" value="${esc(formula || '')}"><input type="hidden" class="fb-col-format" value="${esc(format || '')}">
        <div class="rk-ringkas"></div><div class="rk-panel" hidden></div></div>`;
}
function rkState(row) {
    if (!row.__rk) {
        const f = row.querySelector('.fb-col-formula').value, b = rkBuka(f, RKB.kolom());
        row.__rk = { ...b, format0: row.querySelector('.fb-col-format').value, mode: b.asli && !b.m ? 'teks' : 'visual', masalah: [], isi: {}, lama: {}, semuaKolom: false };
    }
    return row.__rk;
}
// Model -> nilai yang akan disimpan
function rkTulis(row) {
    const st = rkState(row), inp = row.querySelector('.fb-col-formula');
    if (!st.diubah && st.asli) { st.masalah = []; inp.value = st.asli; }      // belum disentuh: jangan pernah ditulis ulang
    else if (st.mode === 'visual') {
        if (!st.m) { st.masalah = ['Pilih dulu apa yang ingin dihitung']; inp.value = ''; }
        else {
            const s = rkSusun(st.m, RKB.kolom()); st.masalah = s.masalah;
            const t = s.ast ? rkCetak(s.ast) : '';
            inp.value = t && t === st.dasar ? st.asli : t;
        }
    } else {
        st.masalah = [];
        if (!inp.value.trim()) st.masalah = ['Rumus belum diisi'];
        else try { rkUrai(inp.value); } catch (e) { st.masalah = [e.message]; }
    }
}
function rkRenderRingkas(row) {
    const st = rkState(row), f = row.querySelector('.fb-col-formula').value, kolom = RKB.kolom();
    let kalimat;
    if (st.mode === 'visual' && st.m) kalimat = esc(rkJelaskan(st.m, kolom));
    else if (f) { try { kalimat = esc(rkJelaskanTeks(f, kolom)); } catch (e) { kalimat = 'Rumus diketik sendiri'; } }
    else kalimat = 'Kolom ini dihitung otomatis. Rumusnya belum diatur.';
    const buka = !row.querySelector('.rk-panel').hidden;
    row.querySelector('.rk-ringkas').innerHTML = `<div><div class="rk-kalimat"><i class="fas fa-magic me-2" style="color:var(--rk)"></i>${kalimat}</div>
        ${st.masalah.length ? `<div class="small mt-1" style="color:#b45309"><i class="fas fa-exclamation-triangle me-1"></i>Belum lengkap: ${st.masalah.map(x => esc(x)).join('; ')}</div>` : `<div class="small mt-1">Tersimpan sebagai <code>${esc(f)}</code></div>`}</div>
        <button type="button" class="btn btn-sm ${buka ? 'btn-outline-secondary' : 'btn-info text-white fw-bold'}" data-rk="buka">${buka ? 'Tutup' : f || st.m ? 'Ubah rumus' : 'Atur rumus'}</button>`;
}

// ----- potongan tampilan -----
function rkOpsi(peta, pilih) { return Object.entries(peta).map(([v, t]) => `<option value="${esc(v)}" ${String(pilih) === v ? 'selected' : ''}>${esc(t)}</option>`).join(''); }
function rkCtx(row) { const kolom = RKB.kolom(), idx = rkIndeks(row); return { st: rkState(row), kolom, idx, larang: rkTerlarang(kolom, idx) }; }
function rkOpsiKolom(c, pilih, cocok, kosong = 'pilih kolom') {
    const o = i => `<option value="${i}" ${String(pilih) === String(i) ? 'selected' : ''}>${esc(c.kolom[i].judul || '(tanpa nama)')}${c.kolom[i].sembunyi ? ' (disembunyikan)' : ''}</option>`;
    const d = c.kolom.map((k, i) => i).filter(i => String(pilih) === String(i) || !c.larang.has(i) && !c.kolom[i].sembunyi);
    const a = d.filter(i => cocok(c.kolom[i])), b = d.filter(i => !cocok(c.kolom[i]));
    return `<option value="">${kosong}</option>` + (a.length ? `<optgroup label="Kolom yang cocok">${a.map(o).join('')}</optgroup>` : '') + (b.length ? `<optgroup label="Kolom lain">${b.map(o).join('')}</optgroup>` : '');
}
const rkPilihKolom = (c, path, v, cocok, label, kosong) => `<select class="form-select form-select-sm ${v === '' && !kosong ? 'rk-belum' : ''}" aria-label="${esc(label)}" data-path="${path}" data-t="kol">${rkOpsiKolom(c, v, cocok, kosong)}</select>`;
const rkSelect = (path, peta, v, label, t = '') => `<select class="form-select form-select-sm" aria-label="${esc(label)}" data-path="${path}" data-t="${t}">${rkOpsi(peta, v)}</select>`;
const rkTeks = (path, v, ph, lebar = 130, tambahan = '') => `<input class="form-control form-control-sm ${String(v ?? '').trim() === '' ? 'rk-belum' : ''}" style="width:${lebar}px" aria-label="${esc(ph)}" placeholder="${esc(ph)}" data-path="${path}" value="${esc(v)}" ${tambahan}>`;
const rkTombol = (aksi, path, isi, kls = 'btn btn-sm btn-link p-0') => `<button type="button" class="${kls}" data-rk="${aksi}" data-p="${path}">${isi}</button>`;
const rkHapus = (path, label) => `<button type="button" class="rk-x" data-rk="hapus" data-p="${path}" title="${label}" aria-label="${label}">&times;</button>`;

function rkPil(c, path, dipilih, cocok) {
    const d = c.kolom.map((k, i) => i).filter(i => dipilih.includes(i) || !c.larang.has(i) && !c.kolom[i].sembunyi && (c.st.semuaKolom || cocok(c.kolom[i])));
    return `<div class="rk-pil">${d.map(i => `<button type="button" aria-pressed="${dipilih.includes(i)}" data-rk="pil" data-p="${path}" data-i="${i}">${dipilih.includes(i) ? '<i class="fas fa-check me-1"></i>' : ''}${esc(c.kolom[i].judul || '(tanpa nama)')}</button>`).join('') || '<span class="small text-muted">Belum ada kolom yang cocok di formulir ini.</span>'}</div>
        <div class="d-flex gap-3 mb-3">${rkTombol('pil-semua', path, 'Pilih semua')}${rkTombol('pil-kosong', path, 'Kosongkan')}${rkTombol('semua-kolom', '', c.st.semuaKolom ? 'Tampilkan kolom yang cocok saja' : 'Tampilkan kolom lain')}</div>`;
}
function rkLangkah(c, path, daftar) {
    return daftar.map((l, j) => {
        const p = `${path}.${j}`, n = l.n;
        return `<div class="rk-kal">${j ? rkSelect(`${p}.op`, RK_HITUNG, l.op, 'Operasi') : '<span class="kt" style="min-width:0">Mulai dari</span>'}
            <select class="form-select form-select-sm ${n.k === 'kolom' && n.i === '' ? 'rk-belum' : ''}" aria-label="Nilai" data-path="${p}.n" data-t="operand">${rkOpsiKolom(c, n.k === 'kolom' ? n.i : '', rkBerangka)}
                <optgroup label="Lainnya"><option value="angka" ${n.k === 'angka' ? 'selected' : ''}>Angka tetap…</option><option value="grup" ${n.k === 'grup' ? 'selected' : ''}>Hitungan lain (dalam kurung)…</option></optgroup></select>
            ${n.k === 'angka' ? rkTeks(`${p}.n.v`, n.v, 'angka', 90, 'inputmode="decimal"') : ''}${daftar.length > 1 && (j || path.includes('.n.')) ? rkHapus(p, 'Hapus langkah') : ''}
            ${n.k === 'grup' ? `<div class="rk-dalam">${rkLangkah(c, `${p}.n.langkah`, n.langkah)}</div>` : ''}</div>`;
    }).join('') + rkTombol('langkah', path, '<i class="fas fa-plus me-1"></i>Tambah langkah');
}
function rkTitik(c, path, w, label) {
    const cocok = k => rkBerwaktu(k);
    const perluJam = rkTipe(c.kolom[w.i]) === 'calendar' || w.j !== '';
    return `<div class="rk-kal"><span class="kt">${label}</span>${rkPilihKolom(c, `${path}.i`, w.i, cocok, label)}
        ${perluJam ? `<span>pukul</span>${rkPilihKolom(c, `${path}.j`, w.j, k => rkTipe(k) === 'time', label + ' (jam)', 'tanpa kolom jam')}` : ''}</div>`;
}
// Editor satu hitungan; path = letak modelnya di dalam st ("m", "m.lain.m", ...)
function rkEditor(c, path, m, dalam) {
    if (m.jenis === 'waktu') {
        const jamSaja = [m.mulai, m.selesai].every(w => w.i === '' || rkTipe(c.kolom[w.i]) === 'time');
        return rkTitik(c, `${path}.mulai`, m.mulai, 'Dari') + rkTitik(c, `${path}.selesai`, m.selesai, 'Sampai')
            + `<div class="rk-kal"><span class="kt">Dalam satuan</span>${rkSelect(`${path}.satuan`, { menit: 'menit', jam: 'jam', hari: 'hari', detik: 'detik' }, m.satuan, 'Satuan')}</div>`
            + (jamSaja || m.malam ? `<label class="form-check small"><input class="form-check-input" type="checkbox" data-path="${path}.malam" data-t="cek" ${m.malam ? 'checked' : ''}> Bisa melewati tengah malam (mis. 23:50 sampai 00:10 dihitung 20 menit)</label>` : '');
    }
    if (m.jenis === 'persen') {
        const sisi = (s, label) => `<div class="rk-kal"><span class="kt">${label}</span>${m[s].map((i, j) => `${j ? '<b>+</b>' : ''}${rkPilihKolom(c, `${path}.${s}.${j}`, i, rkBerangka, label)}${m[s].length > 1 ? rkHapus(`${path}.${s}.${j}`, 'Hapus kolom') : ''}`).join('')}${rkTombol('kolom', `${path}.${s}`, '<i class="fas fa-plus me-1"></i>gabung kolom lain')}</div>`;
        return sisi('atas', 'Bagian') + sisi('bawah', 'Dari total') + `<div class="rk-kal"><span class="kt">Hasil dalam</span>${rkSelect(`${path}.kali`, { 100: 'persen (× 100)', 1000: 'per mil (× 1000)' }, m.kali, 'Pengali', 'num')}</div>`;
    }
    if (m.jenis === 'ringkas') return `<div class="rk-kal">${rkSelect(`${path}.fungsi`, RK_FUNGSI, m.fungsi, 'Jenis ringkasan')}<span>dari kolom:</span></div>` + rkPil(c, `${path}.kolom`, m.kolom, rkBerangka);
    if (m.jenis === 'hitung') return rkLangkah(c, `${path}.langkah`, m.langkah);
    if (m.jenis === 'ambil') return `<div class="rk-kal"><span class="kt">Ambil dari</span>${rkPilihKolom(c, `${path}.i`, m.i, rkBerwaktu, 'Kolom sumber')}</div>`;
    if (m.jenis === 'centang') {
        const hasil = { jumlah: 'banyaknya jawaban', persen: 'persentase (%)', ...(dalam ? {} : { semua: 'nilai bila semuanya sama' }) };
        return `<div class="rk-kal"><span>Jawaban</span>${rkTeks(`${path}.nilai`, m.nilai, 'jawaban', 100)}<span>pada kolom:</span></div>` + rkPil(c, `${path}.kolom`, m.kolom, rkBerpilihan)
            + `<div class="rk-kal"><span class="kt">Tampilkan</span>${rkSelect(`${path}.hasil`, hasil, m.hasil, 'Bentuk hasil')}
            ${m.hasil === 'semua' ? `<span>semua ${esc(m.nilai)}:</span>${rkTeks(`${path}.ya`, m.ya, 'hasil', 80)}<span>selain itu:</span>${rkTeks(`${path}.tidak`, m.tidak, 'hasil', 80)}` : ''}</div>
            ${m.hasil === 'persen' ? `<div class="rk-kal"><span class="kt">Dibagi</span>${rkSelect(`${path}.sebut`, { semua: 'semua kolom yang dipilih', terisi: `hanya yang dijawab ${m.nilai} atau …` }, m.sebut, 'Pembagi')}${m.sebut === 'terisi' ? rkTeks(`${path}.lawan`, m.lawan, 'jawaban', 100) + '<span class="small text-muted">N/A dan yang kosong tidak ikut dibagi</span>' : ''}</div>` : ''}`;
    }
    if (m.jenis === 'jika') return m.cabang.map((cb, i) => `<div class="rk-blok">
        ${cb.syarat.map((s, j) => rkSyarat(c, `${path}.cabang.${i}.syarat.${j}`, s, j, i, cb.syarat.length)).join('')}
        <div class="mb-2">${rkTombol('syarat', `${path}.cabang.${i}.syarat`, '<i class="fas fa-plus me-1"></i>Tambah syarat')}</div>
        ${cb.syarat.some((s, j) => j && s.hubung === 'atau') && cb.syarat.some((s, j) => j && s.hubung !== 'atau') ? '<div class="small text-muted mb-2">Syarat yang dihubungkan "dan" dikerjakan lebih dulu, baru "atau".</div>' : ''}
        ${rkHasil(c, `${path}.cabang.${i}.hasil`, cb.hasil, 'maka hasilnya', m.cabang.length > 1 ? rkHapus(`${path}.cabang.${i}`, 'Hapus kemungkinan ini') : '')}</div>`).join('')
        + `<div class="mb-2">${rkTombol('cabang', `${path}.cabang`, '<i class="fas fa-plus me-1"></i>Tambah kemungkinan lain')}</div><div class="rk-blok">${rkHasil(c, `${path}.lain`, m.lain, 'Selain itu')}</div>`;
    return '';
}
const RK_DALAM = { 'h:waktu': 'Selisih waktu…', 'h:centang': 'Hitung jawaban…', 'h:persen': 'Persentase…', 'h:ringkas': 'Total atau rata-rata…', 'h:hitung': 'Hitungan bebas…' };
const rkOpsiDalam = m => `<optgroup label="Hasil hitungan">${rkOpsi(RK_DALAM, m ? 'h:' + m.jenis : '')}</optgroup>`;
function rkSyarat(c, p, s, j, i, n) {
    const k = s.kiri.k === 'kolom' ? c.kolom[s.kiri.i] : null, tipe = rkTipe(k), tanpa = /kosong/.test(s.op);
    let nilai = '';
    if (!tanpa && s.nk === undefined) {
        const opsi = tipe === 'checkbox' ? ['Ya', 'Tidak'] : tipe === 'dropdown' ? String(k.opsi || '').split(',').map(x => x.trim()).filter(Boolean) : null;
        if (opsi && (s.op === '=' || s.op === '<>') && (s.nilai === '' || opsi.includes(s.nilai))) nilai = `<select class="form-select form-select-sm ${s.nilai === '' ? 'rk-belum' : ''}" aria-label="Nilai" data-path="${p}.nilai" data-t=""><option value="">pilih jawaban</option>${rkOpsi(Object.fromEntries(opsi.map(x => [x, x])), s.nilai)}</select>`;
        else nilai = rkTeks(`${p}.nilai`, s.nilai, 'nilai', tipe === 'calendar' ? 150 : 110, k && tipe === 'calendar' ? 'type="date"' : k && tipe === 'time' ? 'type="time"' : '');
    } else if (!tanpa) nilai = rkPilihKolom(c, `${p}.nk`, s.nk, x => k ? rkTipe(x) === tipe : rkBerangka(x), 'Kolom pembanding');
    return `<div class="rk-kal">${j ? rkSelect(`${p}.hubung`, { dan: 'dan', atau: 'atau' }, s.hubung, 'Penghubung') : `<span class="kt" style="min-width:0">${i ? 'Jika tidak, dan' : 'Jika'}</span>`}
        <select class="form-select form-select-sm ${s.kiri.k === 'kolom' && s.kiri.i === '' ? 'rk-belum' : ''}" aria-label="Yang diperiksa" data-path="${p}.kiri" data-t="kiri">${rkOpsiKolom(c, s.kiri.k === 'kolom' ? s.kiri.i : '', () => true)}${rkOpsiDalam(s.kiri.m)}</select>
        ${s.kiri.m ? `<div class="rk-dalam">${rkEditor(c, `${p}.kiri.m`, s.kiri.m, true)}</div>` : ''}
        ${rkSelect(`${p}.op`, RK_OPERATOR, s.op, 'Perbandingan', 'op')}${nilai}
        ${tanpa || /berisi/.test(s.op) ? '' : rkTombol('banding', p, s.nk === undefined ? 'bandingkan dengan kolom' : 'bandingkan dengan nilai', 'btn btn-sm btn-link p-0 small')}
        ${n > 1 ? rkHapus(p, 'Hapus syarat') : ''}
        ${s.kiri.m && s.kiri.m.jenis === 'waktu' && s.kiri.m.bulat === null && !tanpa ? `<div class="small" style="flex:1 1 100%;color:#b45309"><i class="fas fa-exclamation-triangle me-1"></i>Selisih yang tepat di batas bisa salah dinilai (60 menit terbaca 60,000000007). ${rkTombol('bulatkan', `${p}.kiri.m`, 'Perbaiki dengan pembulatan')}</div>` : ''}</div>`;
}
function rkHasil(c, p, h, label, akhir = '') {
    return `<div class="rk-kal"><b>${label}</b><select class="form-select form-select-sm" aria-label="Bentuk hasil" data-path="${p}" data-t="hasil">${rkOpsi({ teks: 'teks', angka: 'angka', kosong: 'dikosongkan', kolom: 'isi kolom…' }, h.k)}${rkOpsiDalam(h.m)}</select>
        ${h.k === 'teks' ? rkTeks(`${p}.v`, h.v, 'teks hasil', 180) : h.k === 'angka' ? rkTeks(`${p}.v`, h.v, 'angka', 90, 'inputmode="decimal"') : h.k === 'kolom' ? rkPilihKolom(c, `${p}.i`, h.i, () => true, 'Kolom hasil') : ''}${akhir}
        ${h.k === 'hitung' ? `<div class="rk-dalam">${rkEditor(c, `${p}.m`, h.m, true)}</div>` : ''}</div>`;
}
function rkOpsiHasil(row, m) {
    const f = row.querySelector('.fb-col-format').value;
    let boleh = m.jenis === 'waktu' ? (m.satuan === 'menit' ? ['', 'durasi_hm', 'durasi_hms'] : ['']) : m.jenis === 'ambil' ? ['jam_hm', 'jam_hms', 'tanggal', 'tanggal_jam', '']
        : ['persen', 'centang'].includes(m.jenis) ? [''] : Object.keys(RK_FORMAT);
    if (!boleh.includes(f)) boleh = [...boleh, f];
    const bulat = ['waktu', 'persen', 'hitung', 'ringkas'].includes(m.jenis) || m.jenis === 'centang' && m.hasil === 'persen';
    const bagi = m.jenis === 'persen' || m.jenis === 'hitung' || m.jenis === 'centang' && m.sebut === 'terisi' && m.hasil === 'persen';
    const nama = { ...RK_FORMAT, ...(m.jenis === 'waktu' ? { '': `Angka ${m.satuan}` } : {}) };
    return `<div class="rk-opsi">
        ${boleh.length > 1 ? `<div class="rk-kal"><span class="kt">Tampil sebagai</span><select class="form-select form-select-sm" aria-label="Format hasil" data-rk-format>${rkOpsi(Object.fromEntries(boleh.map(x => [x, nama[x]])), f)}</select></div>` : ''}
        ${bulat ? `<div class="rk-kal"><span class="kt">Pembulatan</span>${rkSelect('m.bulat', { '': 'tidak dibulatkan', 0: 'bilangan bulat', 1: '1 desimal', 2: '2 desimal', ...(m.bulat > 2 ? { [m.bulat]: `${m.bulat} desimal` } : {}) }, m.bulat ?? '', 'Pembulatan', 'bulat')}</div>` : ''}
        <div class="rk-kal"><span class="kt">Bila isian belum lengkap</span>${rkSelect('m.kosong', { kosong: 'kosongkan hasil', nol: 'isi angka 0', biarkan: 'tetap hitung' }, m.kosong, 'Bila belum lengkap')}</div>
        ${bagi ? `<label class="form-check small"><input class="form-check-input" type="checkbox" data-path="m.galat" data-t="cek" ${m.galat ? 'checked' : ''}> Kosongkan hasil bila pembaginya 0</label>` : ''}</div>`;
}

// ----- contoh isian -----
function rkKolomContoh(c, formula) {
    const perlu = new Set(), antre = [...rkKolomRumusTeks(formula)];
    while (antre.length) { const i = antre.pop(); if (!c.kolom[i] || perlu.has(i) || i === c.idx) continue; perlu.add(i); if (rkTipe(c.kolom[i]) === 'readonly') antre.push(...rkKolomRumusTeks(c.kolom[i].formula)); }
    return [...perlu].filter(i => rkTipe(c.kolom[i]) !== 'readonly').sort((a, b) => a - b);
}
function rkIsiAwal(c, formula) {
    const jam = m => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
    let menit = 480, angka = 0;
    rkKolomContoh(c, formula).forEach(i => {
        const t = rkTipe(c.kolom[i]), dulu = c.st.isi[i], terpakai = dulu && dulu.t === t;
        let v = t === 'calendar' ? '2027-01-02' : t === 'time' ? jam(menit) : t === 'number' ? String([2, 3, 50, 20][angka++ % 4]) : t === 'checkbox' ? 'Ya' : t === 'dropdown' ? String(c.kolom[i].opsi || '').split(',')[0].trim() : `02/01/2027 ${jam(menit)}:00`;
        if (t === 'time' || t === 'text') menit += 45;
        if (!terpakai) c.st.isi[i] = { t, v };
    });
}
function rkRenderContoh(row) {
    const c = rkCtx(row), f = row.querySelector('.fb-col-formula').value, el = row.querySelector('.rk-contoh');
    if (!el) return;
    if (!f || c.st.masalah.length) { el.innerHTML = '<p class="small text-muted mb-0">Lengkapi rumusnya. Hasil contoh akan langsung muncul di sini.</p>'; row.querySelector('.rk-hasil').hidden = true; return; }
    rkIsiAwal(c, f);
    el.innerHTML = rkKolomContoh(c, f).map(i => {
        const t = rkTipe(c.kolom[i]), v = c.st.isi[i].v, a = `data-contoh="${i}"`;
        const opsi = t === 'checkbox' ? ['Ya', 'Tidak'] : t === 'dropdown' ? String(c.kolom[i].opsi || '').split(',').map(x => x.trim()).filter(Boolean) : null;
        return `<label>${esc(c.kolom[i].judul || `[${i}]`)}${opsi ? `<select class="form-select form-select-sm" ${a}><option value="">(belum diisi)</option>${rkOpsi(Object.fromEntries(opsi.map(x => [x, x])), v)}</select>`
            : `<input class="form-control form-control-sm" ${a} type="${({ calendar: 'date', time: 'time', number: 'number' })[t] || 'text'}" step="any" value="${esc(v)}">`}</label>`;
    }).join('');
    rkHitungTampil(row);
}
function rkHitungTampil(row) {
    const c = rkCtx(row), f = row.querySelector('.fb-col-formula').value, fmt = row.querySelector('.fb-col-format').value, kotak = row.querySelector('.rk-hasil');
    if (!kotak || !f || c.st.masalah.length) return;
    kotak.hidden = false;
    const isi = {};
    Object.entries(c.st.isi).forEach(([i, x]) => { isi[i] = x.v === '' ? null : x.t === 'number' ? parseFloat(x.v) : x.t === 'calendar' ? x.v.split('-').reverse().join('/') : x.t === 'time' && x.v.length === 5 ? x.v + ':00' : x.v; });
    let tampil, ket = '';
    if (typeof HyperFormula === 'undefined') { tampil = '–'; ket = 'Mesin hitung belum termuat. Periksa koneksi internet.'; }
    else try {
        const h = rkHitungContoh(c.kolom, c.idx, f, isi, HyperFormula);
        if (h.galat) { tampil = '(kosong)'; ket = ({ '#DIV/0!': 'Pembaginya 0 atau belum diisi.', '#VALUE!': 'Ada isian yang bukan angka atau tanggal-jam.', '#CYCLE!': 'Rumus saling merujuk (berputar).', '#NAME?': 'Ada nama fungsi yang tidak dikenal.' })[h.galat] || `Rumus tidak bisa dihitung (${h.galat}).`; }
        else if (h.nilai === '') tampil = '(kosong)';
        else {
            tampil = rkTampil(h.nilai, fmt);
            if (fmt.startsWith('durasi_') && typeof h.nilai === 'number') ket = `Disimpan sebagai angka ${rkTampil(h.nilai, '')} menit.`;
            const m = c.st.mode === 'visual' && c.st.m;
            if (m && m.jenis === 'waktu') { if (!fmt) ket = m.satuan; if (h.nilai < 0) ket = 'Hasil negatif: waktu selesai lebih awal dari waktu mulai.'; }
            else if (m && (m.jenis === 'persen' || m.jenis === 'centang' && m.hasil === 'persen')) ket = m.kali === 1000 ? 'per mil' : 'persen';
        }
    } catch (e) { tampil = '–'; ket = 'Rumus tidak bisa dihitung.'; }
    kotak.innerHTML = `<span class="small text-muted">Hasil yang akan tampil</span><output>${esc(tampil)}</output><span class="small text-muted">${esc(ket)}</span>`;
}

// ----- panel utuh -----
function rkRender(row) {
    rkTulis(row);
    const c = rkCtx(row), { st } = c, panel = row.querySelector('.rk-panel');
    if (!panel.hidden) {
        const f = row.querySelector('.fb-col-formula').value, format = row.querySelector('.fb-col-format').value;
        const kiri = st.mode === 'visual' ? `<p class="rk-judul">Apa yang ingin dihitung?</p>
            <div class="rk-jenis">${Object.entries(RK_JENIS).map(([k, j]) => `<button type="button" data-rk="jenis" data-p="${k}" aria-pressed="${!!st.m && st.m.jenis === k}"><b><i class="fas ${j.ikon}"></i> ${j.nama}</b><small>${esc(j.contoh)}</small></button>`).join('')}</div>
            ${st.m ? rkEditor(c, 'm', st.m) + rkOpsiHasil(row, st.m) : ''}`
            : `<p class="rk-judul">Ketik rumus (gaya Excel)</p>
            ${st.asli && !st.m && f === st.asli ? '<p class="small">Rumus ini memakai susunan yang belum bisa ditampilkan sebagai pilihan. Rumusnya tetap berjalan dan tidak diubah.</p>' : ''}
            <textarea class="form-control font-monospace" rows="3" data-rk-teks aria-label="Rumus">${esc(f)}</textarea>
            <p class="small text-muted mt-2">Klik nama kolom untuk menyisipkannya:</p>
            <div class="rk-pil">${c.kolom.map((k, i) => c.larang.has(i) || k.sembunyi ? '' : `<button type="button" data-rk="sisip" data-i="${i}">${esc(k.judul || '(tanpa nama)')} <code>[${i}]</code></button>`).join('')}</div>
            <div class="rk-kal"><span class="kt">Tampil sebagai</span><select class="form-select form-select-sm" data-rk-format aria-label="Format hasil">${rkOpsi(RK_FORMAT, format)}</select></div>`;
        panel.innerHTML = `<div class="rk-kiri">${kiri}</div>
            <div class="rk-kanan"><p class="rk-judul mb-0">Coba dengan contoh isian</p><div class="rk-contoh"></div><div class="rk-hasil" aria-live="polite" hidden></div>
                <p class="small text-muted mt-3 mb-0">Rumus ini menghitung satu baris isian. Butuh data dari formulir lain atau total sebulan (misalnya untuk denominator)? Atur di <b>Profil Indikator</b>, tab pembangun rumus.</p></div>
            <div class="rk-kaki"><button type="button" class="btn btn-sm btn-info text-white fw-bold px-3" data-rk="buka">Selesai</button>
                <button type="button" class="btn btn-sm btn-outline-secondary" data-rk="batal">Kembalikan seperti semula</button>
                <button type="button" class="btn btn-sm btn-link ms-auto" data-rk="mode">${st.mode === 'visual' ? 'Ketik rumus sendiri' : 'Pakai pilihan'}</button></div>`;
        rkRenderContoh(row);
    }
    rkRenderRingkas(row);
}
// Perubahan kecil (mengetik): tanpa menggambar ulang agar kursor tidak hilang
function rkSegarkan(row) { rkTulis(row); rkRenderRingkas(row); rkRenderContoh(row); RKB.berubah(); }

const rkAmbil = (st, path) => path.split('.').reduce((o, k) => o[k], st);
function rkSetel(st, path, v) { const p = path.split('.'), akhir = p.pop(); p.reduce((o, k) => o[k], st)[akhir] = v; }

function rkAksi(row, el) {
    const st = rkState(row), aksi = el.dataset.rk, p = el.dataset.p, c = rkCtx(row);
    const panel = row.querySelector('.rk-panel'), inp = row.querySelector('.fb-col-formula'), fmt = row.querySelector('.fb-col-format');
    if (aksi === 'buka') panel.hidden = !panel.hidden;
    else if (aksi === 'batal') { inp.value = st.asli; fmt.value = st.format0; const isi = st.isi; row.__rk = null; rkState(row).isi = isi; }
    else if (aksi === 'jenis') {
        if (st.m && st.m.jenis === p) return;
        if (st.m) st.lama[st.m.jenis] = { m: st.m, f: fmt.value };
        const l = st.lama[p];
        st.m = l ? l.m : rkModelBaru(p, c.kolom, i => !c.larang.has(i) && !c.kolom[i].sembunyi);
        fmt.value = l ? l.f : p === 'ambil' ? 'jam_hm' : '';
        st.semuaKolom = false;
    }
    else if (aksi === 'mode') {
        if (st.mode === 'visual') st.mode = 'teks';
        else {
            const b = rkBuka(inp.value, c.kolom);
            if (inp.value.trim() && !b.m) return Swal.fire({ icon: 'info', title: 'Belum bisa dijadikan pilihan', text: 'Susunan rumus yang diketik belum bisa ditampilkan sebagai pilihan. Kosongkan kotak rumus bila ingin menyusunnya dari awal.' });
            st.m = b.m; st.mode = 'visual'; st.diubah = inp.value.trim() !== st.asli; st.dasar = st.diubah ? null : b.dasar;
        }
    }
    else if (aksi === 'sisip') { const t = row.querySelector('[data-rk-teks]'), s = `[${el.dataset.i}]`; t.setRangeText(s, t.selectionStart, t.selectionEnd, 'end'); t.focus(); st.diubah = true; inp.value = t.value; rkSegarkan(row); return; }
    else if (aksi === 'pil') { const d = rkAmbil(st, p), i = Number(el.dataset.i), a = d.indexOf(i); if (a < 0) { d.push(i); d.sort((x, y) => x - y); } else d.splice(a, 1); }
    else if (aksi === 'pil-semua') rkSetel(st, p, [...row.querySelectorAll(`[data-rk="pil"][data-p="${p}"]`)].map(b => Number(b.dataset.i)));
    else if (aksi === 'pil-kosong') rkSetel(st, p, []);
    else if (aksi === 'semua-kolom') st.semuaKolom = !st.semuaKolom;
    else if (aksi === 'langkah') rkAmbil(st, p).push({ op: '+', n: { k: 'kolom', i: '' } });
    else if (aksi === 'kolom') rkAmbil(st, p).push('');
    else if (aksi === 'syarat') rkAmbil(st, p).push(rkSyaratBaru());
    else if (aksi === 'cabang') rkAmbil(st, p).push({ syarat: [rkSyaratBaru()], hasil: { k: 'teks', v: '' } });
    else if (aksi === 'bulatkan') rkAmbil(st, p).bulat = 2;
    else if (aksi === 'banding') { const s = rkAmbil(st, p); if (s.nk === undefined) s.nk = ''; else delete s.nk; }
    else if (aksi === 'hapus') { const q = p.split('.'), j = Number(q.pop()); rkAmbil(st, q.join('.')).splice(j, 1); }
    if (!['buka', 'batal', 'mode', 'semua-kolom'].includes(aksi)) rkState(row).diubah = true;
    rkRender(row); RKB.berubah();
}
function rkUbah(row, el) {
    const st = rkState(row), p = el.dataset.path, t = el.dataset.t, v = el.value, c = rkCtx(row);
    st.diubah = true;
    const baru = j => ({ ...rkModelBaru(j, c.kolom, i => !c.larang.has(i) && !c.kolom[i].sembunyi), kosong: 'biarkan', galat: false });
    if (t === 'cek') rkSetel(st, p, el.checked);
    else if (t === 'kol') rkSetel(st, p, v === '' ? '' : Number(v));
    else if (t === 'num') rkSetel(st, p, Number(v));
    else if (t === 'bulat') rkSetel(st, p, v === '' ? null : Number(v));
    else if (t === 'operand') rkSetel(st, p, v === 'angka' ? { k: 'angka', v: '' } : v === 'grup' ? { k: 'grup', langkah: rkModelBaru('hitung').langkah } : { k: 'kolom', i: v === '' ? '' : Number(v) });
    else if (t === 'kiri') {
        rkSetel(st, p, v.startsWith('h:') ? { k: 'hitung', m: baru(v.slice(2)) } : { k: 'kolom', i: v === '' ? '' : Number(v) });
        const s = rkAmbil(st, p.replace(/\.kiri$/, '')); s.nilai = ''; if (s.kiri.m && s.op === '=') s.op = '<=';
    }
    else if (t === 'hasil') rkSetel(st, p, v.startsWith('h:') ? { k: 'hitung', m: baru(v.slice(2)) } : v === 'kolom' ? { k: 'kolom', i: '' } : { k: v, v: '' });
    else if (t === 'op') { rkSetel(st, p, v); if (/berisi|kosong/.test(v)) delete rkAmbil(st, p.replace(/\.op$/, '')).nk; }
    else rkSetel(st, p, v);
    if (p === 'm.satuan' && v !== 'menit') row.querySelector('.fb-col-format').value = '';
    rkRender(row); RKB.berubah();
}

// Dipanggil sekali oleh halaman
function rkPasang(wadah) {
    if (!document.getElementById('rk-css')) document.head.insertAdjacentHTML('beforeend', `<style id="rk-css">${RK_CSS}</style>`);
    wadah.addEventListener('click', e => { const el = e.target.closest('[data-rk]'); if (el) rkAksi(rkBaris(el), el); });
    wadah.addEventListener('change', e => {
        const el = e.target, row = rkBaris(el); if (!row) return;
        // Kotak ketik ditangani di 'input'. Menggambar ulang di sini akan membatalkan klik yang menyebabkan 'change'.
        if (el.matches('.rk select[data-path], .rk input[type=checkbox][data-path]')) {
            // simpan fokus supaya pindah isian dengan Tab tetap mulus
            const p = el.dataset.path; rkUbah(row, el);
            if (el.tagName === 'SELECT') row.querySelector(`[data-path="${p}"]`)?.focus({ preventScroll: true });
        } else if (el.matches('[data-rk-format]')) { row.querySelector('.fb-col-format').value = el.value; rkHitungTampil(row); }
        else if (el.matches('[data-contoh]')) { rkState(row).isi[el.dataset.contoh].v = el.value; rkHitungTampil(row); }
        else if (el.matches('.fb-col-tipe')) rkRenderSemua(row.parentElement);
    });
    wadah.addEventListener('input', e => {
        const el = e.target, row = rkBaris(el); if (!row) return;
        if (el.matches('input[data-path]:not([type=checkbox])')) { rkState(row).diubah = true; rkSetel(rkState(row), el.dataset.path, el.value); el.classList.toggle('rk-belum', !el.value.trim()); rkSegarkan(row); }
        else if (el.matches('[data-rk-teks]')) { rkState(row).diubah = true; row.querySelector('.fb-col-formula').value = el.value.trim().replace(/^=+\s*/, ''); rkSegarkan(row); }
        else if (el.matches('[data-contoh]')) { rkState(row).isi[el.dataset.contoh].v = el.value; rkHitungTampil(row); }
        else if (el.matches('.fb-col-judul, .fb-col-opsi')) rkRenderSemua(wadah);
    });
}
const rkAktif = row => row.querySelector('.fb-col-tipe').value === 'readonly';
function rkRenderSemua(wadah) { wadah.querySelectorAll('.kolom-row').forEach(r => { if (rkAktif(r)) rkRender(r); }); }
// Kolom baru dipilih bertipe READONLY: panel langsung terbuka
function rkTipeDipilih(row) { if (rkAktif(row) && !row.querySelector('.fb-col-formula').value) row.querySelector('.rk-panel').hidden = false; }
// [{indeks, judul, masalah}] kolom READONLY yang rumusnya belum lengkap
function rkBelumLengkap(wadah) {
    return [...wadah.querySelectorAll('.kolom-row')].map((r, i) => { if (!rkAktif(r)) return null; rkTulis(r); return { indeks: i, judul: r.querySelector('.fb-col-judul').value, masalah: rkState(r).masalah }; }).filter(x => x && x.masalah.length);
}
// Sebelum kolom baru dihapus. Mengembalikan judul kolom yang masih memakainya (jangan dihapus), atau [] setelah nomor digeser.
function rkSebelumHapus(row) {
    const wadah = row.parentElement, idx = rkIndeks(row), kolom = RKB.kolom();
    const pakai = kolom.filter((k, i) => i !== idx && rkTipe(k) === 'readonly' && rkKolomRumusTeks(k.formula).has(idx)).map(k => k.judul || '(tanpa nama)');
    if (pakai.length) return pakai;
    wadah.querySelectorAll('.kolom-row').forEach(r => {
        if (r === row || !rkAktif(r)) return;
        const inp = r.querySelector('.fb-col-formula'), st = rkState(r), baru = rkGeserIndeks(inp.value, idx);
        if (baru === inp.value && !st.masalah.length) return;
        // model ikut digeser lewat salinan JSON: semua nomor kolom ada di kunci i/j/nk dan larik kolom/atas/bawah
        const geser = (o, kunci) => Array.isArray(o) ? o.map(x => typeof x === 'number' ? (x > idx ? x - 1 : x) : geser(x)) : o && typeof o === 'object'
            ? Object.fromEntries(Object.entries(o).map(([k, v]) => [k, ['i', 'j', 'nk'].includes(k) && typeof v === 'number' ? (v > idx ? v - 1 : v) : geser(v)])) : o;
        if (st.m) st.m = geser(st.m);
        st.lama = {}; st.isi = {}; st.asli = rkGeserIndeks(st.asli, idx); st.dasar = st.dasar && rkGeserIndeks(st.dasar, idx); inp.value = baru;
    });
    return [];
}

if (typeof module !== 'undefined') module.exports = { rkUrai, rkCetak, rkNorm, rkKenali, rkSusun, rkBuka, rkModelBaru, rkJelaskan, rkJelaskanTeks, rkHitungContoh, rkTampil, rkGeserIndeks, rkTerlarang, rkKolomDari };
