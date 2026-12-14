// =====================================================================
// PULIHKAN BACKUP HARIAN (Google Drive) KE DATABASE SUPABASE / POSTGRES
// =====================================================================
// Bahan: satu folder backup dari Drive (mis. backup_2026-12-14) yang sudah
// diunduh ke komputer. Isinya <tabel>.001.zip, <tabel>.002.zip, ... (tabel besar
// dibagi per 10.000 baris; boleh juga sudah diekstrak menjadi .json) dan _manifest.json.
//
// Pemakaian (dari folder tests, setelah `npm install`):
//   UJI (tidak mengubah apa pun; semua di-ROLLBACK, cocok untuk latihan rutin):
//     node pulihkan_backup.mjs "D:\Backup\backup_2026-12-14" --uji
//   PULIHKAN SUNGGUHAN ke database kosong (project baru yang skemanya sudah dibuat
//   dari supabase/skema_lengkap.sql):
//     node pulihkan_backup.mjs "D:\Backup\backup_2026-12-14" --ya
//   Pilihan:
//     --tabel=a,b     hanya tabel tertentu
//     --kosongkan     hapus isi tabel tujuan dulu (TRUNCATE ... CASCADE). Tanpa ini,
//                     tabel tujuan yang sudah berisi DILEWATI (tidak ditimpa).
// Koneksi: DATABASE_URL (Supabase > Connect > Session pooler / Direct, user postgres).
//
// Cara kerja: satu transaksi; trigger & foreign key dimatikan sementara
// (session_replication_role = replica) supaya trigger alur/kunci periode/audit
// tidak menolak data lama; data diisi lewat json_populate_recordset (tipe kolom
// mengikuti tabel tujuan); kolom GENERATED dilewati; sequence id disetel ulang.
// CATATAN: akun login (auth.users) tidak ada di backup. Tabel profiles ikut
// dipulihkan, tetapi akun perlu dibuat ulang dengan UUID yang sama (atau
// profiles disesuaikan) sebelum pengguna bisa login.
// =====================================================================
import pg from 'pg';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const argv = process.argv.slice(2);
const folder = argv.find(a => !a.startsWith('--'));
const opsi = new Set(argv.filter(a => a.startsWith('--')).map(a => a.split('=')[0]));
const hanya = (argv.find(a => a.startsWith('--tabel=')) || '').slice(8).split(',').map(s => s.trim()).filter(Boolean);
const UJI = opsi.has('--uji');
if (!folder || !fs.existsSync(folder)) { console.error('Folder backup tidak ditemukan. Contoh: node pulihkan_backup.mjs "D:\\Backup\\backup_2026-12-14" --uji'); process.exit(1); }
if (!process.env.DATABASE_URL) { console.error('Set DATABASE_URL dulu (string koneksi Postgres, user postgres).'); process.exit(1); }
if (!UJI && !opsi.has('--ya')) { console.error('Tambahkan --uji untuk mencoba (rollback), atau --ya untuk memulihkan sungguhan.'); process.exit(1); }

// --- pembaca zip sederhana (berkas dari Apps Script Utilities.zip: stored/deflate) ---
function bacaZip(buf) {
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  if (eocd < 0) throw new Error('bukan berkas zip');
  const jumlah = buf.readUInt16LE(eocd + 10);
  let p = buf.readUInt32LE(eocd + 16);
  const isi = [];
  for (let n = 0; n < jumlah; n++) {
    if (buf.readUInt32LE(p) !== 0x02014b50) throw new Error('direktori zip rusak');
    const metode = buf.readUInt16LE(p + 10), ukuranZip = buf.readUInt32LE(p + 20);
    const pjNama = buf.readUInt16LE(p + 28), pjEkstra = buf.readUInt16LE(p + 30), pjKomen = buf.readUInt16LE(p + 32);
    const lokal = buf.readUInt32LE(p + 42);
    const nama = buf.toString('utf8', p + 46, p + 46 + pjNama);
    const mulai = lokal + 30 + buf.readUInt16LE(lokal + 26) + buf.readUInt16LE(lokal + 28);
    const data = buf.subarray(mulai, mulai + ukuranZip);
    isi.push({ nama, data: metode === 0 ? data : metode === 8 ? zlib.inflateRawSync(data) : (() => { throw new Error('metode kompresi ' + metode); })() });
    p += 46 + pjNama + pjEkstra + pjKomen;
  }
  return isi;
}
function bacaTabel(berkas) {
  const buf = fs.readFileSync(berkas);
  const teks = berkas.endsWith('.zip') ? bacaZip(buf).find(e => e.nama.endsWith('.json')).data.toString('utf8') : buf.toString('utf8');
  return JSON.parse(teks);
}

// <tabel>.<nnn>.zip|json (bagian), juga format lama <tabel>.zip|json. Bila ada zip & json
// untuk bagian yang sama, json (hasil ekstrak) yang dipakai.
const berkas = new Map();   // tabel -> Map(nomorBagian -> path)
for (const f of fs.readdirSync(folder)) {
  const m = /^(?!_)(.+?)(?:\.(\d{3}))?\.(zip|json)$/.exec(f);
  if (!m) continue;
  if (!berkas.has(m[1])) berkas.set(m[1], new Map());
  const bag = berkas.get(m[1]), no = m[2] || '000';
  if (!bag.has(no) || m[3] === 'json') bag.set(no, path.join(folder, f));
}
const bacaSemuaBagian = bag => [...bag.keys()].sort().flatMap(no => bacaTabel(bag.get(no)));
const manifest = fs.existsSync(path.join(folder, '_manifest.json')) ? JSON.parse(fs.readFileSync(path.join(folder, '_manifest.json'), 'utf8')) : null;
const harap = new Map((manifest?.tabel || []).map(t => [t.tabel, t.baris]));
if (!manifest) console.warn('Peringatan: _manifest.json tidak ada; jumlah baris tidak bisa dicocokkan.');

const q = (s) => '"' + String(s).replace(/"/g, '""') + '"';
const client = new pg.Client({ connectionString: process.env.DATABASE_URL, ssl: /localhost|127\.0\.0\.1/.test(process.env.DATABASE_URL) ? false : { rejectUnauthorized: false } });
await client.connect();
const host = new URL(process.env.DATABASE_URL).hostname;
console.log(`${UJI ? 'UJI (rollback)' : 'PULIHKAN'} ke ${host}; backup ${manifest?.tanggal || path.basename(folder)}, ${berkas.size} tabel.`);

let masalah = 0;
try {
  await client.query('begin');
  await client.query('set local statement_timeout = 0');
  try { await client.query("set local session_replication_role = 'replica'"); }
  catch (e) {
    throw new Error(`tidak bisa mematikan trigger/foreign key sementara (${e.message}). Jalankan dengan user postgres ` +
      `(string koneksi Session pooler / Direct dari Supabase > Connect), bukan user lain.`);
  }
  const { rows: kolomDb } = await client.query(`select table_name, column_name, is_generated, column_default, is_identity
      from information_schema.columns where table_schema = 'public' order by table_name, ordinal_position`);
  const kolomTabel = new Map();
  kolomDb.forEach(c => { if (!kolomTabel.has(c.table_name)) kolomTabel.set(c.table_name, []); kolomTabel.get(c.table_name).push(c); });
  if (opsi.has('--kosongkan')) {
    const target = [...berkas.keys()].filter(t => kolomTabel.has(t) && (!hanya.length || hanya.includes(t)));
    if (target.length) await client.query(`truncate ${target.map(t => 'public.' + q(t)).join(', ')} cascade`);
  }
  for (const [tabel, f] of [...berkas].sort()) {
    if (hanya.length && !hanya.includes(tabel)) continue;
    const kolom = kolomTabel.get(tabel);
    if (!kolom) { console.warn(`  ! ${tabel}: tabel tidak ada di database tujuan, dilewati`); masalah++; continue; }
    const baris = bacaSemuaBagian(f);
    if (harap.has(tabel) && harap.get(tabel) !== baris.length) { console.warn(`  ! ${tabel}: ${baris.length} baris, manifest ${harap.get(tabel)}`); masalah++; }
    const { rows: [{ n }] } = await client.query(`select count(*)::int n from public.${q(tabel)}`);
    if (n > 0) { console.warn(`  - ${tabel}: tujuan sudah berisi ${n} baris, dilewati (pakai --kosongkan untuk menimpa)`); continue; }
    if (!baris.length) { console.log(`  ✓ ${tabel}: 0 baris`); continue; }
    const kunciJson = new Set(Object.keys(baris[0]));
    const isi = kolom.filter(c => c.is_generated === 'NEVER' && kunciJson.has(c.column_name)).map(c => q(c.column_name));
    const hilang = [...kunciJson].filter(k => !kolom.some(c => c.column_name === k));
    if (hilang.length) console.warn(`  ! ${tabel}: kolom di backup tapi tidak ada di tujuan: ${hilang.join(', ')}`);
    for (let i = 0; i < baris.length; i += 2000) {
      await client.query(`insert into public.${q(tabel)} (${isi.join(', ')}) overriding system value
          select ${isi.join(', ')} from json_populate_recordset(null::public.${q(tabel)}, $1::json)`, [JSON.stringify(baris.slice(i, i + 2000))]);
    }
    // sequence (serial / identity) disetel ke id terbesar
    for (const c of kolom.filter(c => (c.column_default || '').startsWith('nextval(') || c.is_identity === 'YES')) {
      await client.query(`select setval(pg_get_serial_sequence($1, $2), coalesce(max(${q(c.column_name)})::bigint, 1), max(${q(c.column_name)}) is not null) from public.${q(tabel)}`,
        ['public.' + q(tabel), c.column_name]);
    }
    console.log(`  ✓ ${tabel}: ${baris.length} baris`);
  }
  await client.query(UJI ? 'rollback' : 'commit');
  console.log(UJI ? `\nUji selesai, semua di-ROLLBACK. Masalah: ${masalah}.` : `\nPemulihan selesai. Masalah: ${masalah}.`);
} catch (e) {
  await client.query('rollback').catch(() => {});
  console.error('\nGAGAL, tidak ada yang diubah:', e.message);
  process.exitCode = 1;
} finally {
  await client.end();
}
