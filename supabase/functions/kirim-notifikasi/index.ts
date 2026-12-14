// =====================================================================
// Edge Function: kirim-notifikasi
// Mengirim notifikasi SIM-PMKP ke grup WhatsApp (Fonnte) dan email (Gmail lewat
// Apps Script). Pengaturan (saklar, ID grup, penerima, aturan) dibaca dari tabel
// pengaturan_notifikasi; riwayat ditulis ke notifikasi_log.
//
// Pemanggil:
//  1. DATABASE (trigger & pg_cron, lewat pg_net) dengan header x-notifikasi-token.
//     Body: { kejadian: 'insiden_baru' | 'risiko_diajukan' | 'tindak_lanjut_terlambat' | 'belum_lapor', id? }
//  2. ADMIN dari halaman Pengaturan Notifikasi (JWT login, dicek is_admin di server).
//     Body: { aksi: 'status' | 'grup' | 'grup_perbarui' | 'tes' | 'pratinjau' | 'jalankan', ... }
//
// Isi pesan sengaja TANPA nama pasien, No. RM, nama pelapor, dan kronologi:
// grup WhatsApp & email berada di luar aplikasi.
//
// Secrets (Supabase > Edge Functions > Secrets):
//   NOTIFIKASI_TOKEN          sama dengan vault 'notifikasi_token' (lihat migrasi 20261214150000)
//   FONNTE_TOKEN              token perangkat Fonnte
//   EMAIL_APPS_SCRIPT_URL     URL /exec web app alat/apps_script_kirim_email.gs
//   EMAIL_APPS_SCRIPT_TOKEN   token yang sama dengan Script property TOKEN di Apps Script
//   ASAL_DIIZINKAN (opsional) asal browser yang boleh memanggil, dipisah koma
// Deploy: JWT verification harus DIMATIKAN untuk fungsi ini (database memanggil
// tanpa JWT; keamanan ditegakkan oleh token & pemeriksaan admin di bawah).
//   supabase functions deploy kirim-notifikasi --no-verify-jwt
// =====================================================================

import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";

const ASAL = (Deno.env.get("ASAL_DIIZINKAN") ?? "https://muturssa.github.io,http://127.0.0.1:5500,http://localhost:5500")
  .split(",").map((s) => s.trim()).filter(Boolean);
const ZONA = "Asia/Jakarta";
const BULAN = ["Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember"];
const KEJADIAN = ["insiden_baru", "risiko_diajukan", "tindak_lanjut_terlambat", "belum_lapor"] as const;
type Kejadian = typeof KEJADIAN[number];
type Kelompok = "komite" | "pic";
type Pesan = { judul: string; teks: string };   // teks: format WhatsApp (*tebal*)

function corsHeaders(req: Request) {
  const asal = req.headers.get("origin") ?? "";
  return {
    "Access-Control-Allow-Origin": ASAL.includes(asal) ? asal : ASAL[0],
    "Vary": "Origin",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
  };
}
class HttpError extends Error { constructor(public status: number, message: string) { super(message); } }

function samaAman(a: string, b: string) {
  if (!a || !b || a.length !== b.length) return false;
  let beda = 0;
  for (let i = 0; i < a.length; i++) beda |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return beda === 0;
}

Deno.serve(async (req: Request) => {
  const cors = corsHeaders(req);
  const balas = (obj: unknown, status = 200) =>
    new Response(JSON.stringify(obj), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return balas({ error: "Method tidak diizinkan." }, 405);

  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { auth: { persistSession: false, autoRefreshToken: false } });
    const body = await req.json().catch(() => ({}));

    // 1. Panggilan dari database
    const tokenSistem = Deno.env.get("NOTIFIKASI_TOKEN") ?? "";
    if (samaAman(req.headers.get("x-notifikasi-token") ?? "", tokenSistem)) {
      if (!KEJADIAN.includes(body.kejadian)) throw new HttpError(400, "Kejadian tidak dikenal.");
      return balas(await prosesKejadian(db, body.kejadian, body.id ? String(body.id) : null, { uji: false }));
    }

    // 2. Panggilan admin dari halaman Pengaturan Notifikasi
    const nama = await verifikasiAdmin(req, db);
    switch (body.aksi) {
      case "status": return balas(await status(db));
      case "grup": return balas(await fonnte("get-whatsapp-group"));
      case "grup_perbarui":
        await fonnte("fetch-group");
        return balas(await fonnte("get-whatsapp-group"));
      case "tes": return balas(await kirimTes(db, body.saluran, body.kelompok, nama));
      case "pratinjau":
        if (!KEJADIAN.includes(body.kejadian)) throw new HttpError(400, "Kejadian tidak dikenal.");
        return balas(await susunPesan(db, body.kejadian, body.id ? String(body.id) : null));   // { pesan, ref, alasan }
      case "jalankan":
        if (!KEJADIAN.includes(body.kejadian)) throw new HttpError(400, "Kejadian tidak dikenal.");
        return balas(await prosesKejadian(db, body.kejadian, body.id ? String(body.id) : null, { uji: false }));
      default: throw new HttpError(400, "Aksi tidak dikenal.");
    }
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    console.error(e);
    return balas({ error: (e as Error).message ?? String(e) }, status);
  }
});

async function verifikasiAdmin(req: Request, db: SupabaseClient): Promise<string> {
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) throw new HttpError(401, "Tidak terautentikasi.");
  const { data, error } = await db.auth.getUser(jwt);
  if (error || !data.user) throw new HttpError(401, "Sesi tidak valid, silakan login ulang.");
  const { data: profil } = await db.from("profiles").select("nama_lengkap, role, status, wajib_ganti_password").eq("id", data.user.id).maybeSingle();
  if (!profil || profil.status !== "Aktif" || profil.wajib_ganti_password) throw new HttpError(403, "Akun tidak aktif.");
  const { data: rp } = await db.from("role_permissions").select("is_admin").eq("role", profil.role).maybeSingle();
  if (!rp?.is_admin) throw new HttpError(403, "Hanya role administrator.");
  return profil.nama_lengkap || data.user.email || "admin";
}

// ---------------------------------------------------------------------
// Pengaturan, log, saluran
// ---------------------------------------------------------------------
async function pengaturan(db: SupabaseClient) {
  const { data, error } = await db.from("pengaturan_notifikasi").select("*").eq("id", 1).maybeSingle();
  if (error || !data) throw new Error("Pengaturan notifikasi belum ada. Jalankan migrasi 20261214150000_notifikasi.sql.");
  data.url_aplikasi = String(data.url_aplikasi || "").replace(/\/?$/, "/");
  return data;
}

async function catat(db: SupabaseClient, r: { kejadian: string; ref?: string | null; saluran: string; tujuan?: string | null; status: string; keterangan?: string; uji?: boolean }) {
  await db.from("notifikasi_log").insert({ ...r, keterangan: (r.keterangan ?? "").slice(0, 1000) });
}

async function sudahTerkirim(db: SupabaseClient, kejadian: string, ref: string, saluran: string) {
  const { count } = await db.from("notifikasi_log").select("id", { count: "exact", head: true })
    .eq("kejadian", kejadian).eq("ref", ref).eq("saluran", saluran).eq("status", "terkirim").eq("uji", false);
  return (count ?? 0) > 0;
}

async function fonnte(endpoint: string, form?: Record<string, string>) {
  const token = Deno.env.get("FONNTE_TOKEN");
  if (!token) throw new Error("Secret FONNTE_TOKEN belum diisi.");
  const fd = new FormData();
  Object.entries(form ?? {}).forEach(([k, v]) => fd.append(k, v));
  const r = await fetch(`https://api.fonnte.com/${endpoint}`, { method: "POST", headers: { Authorization: token }, body: fd });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j.status === false) throw new Error(`Fonnte: ${j.reason || j.detail || j.message || "HTTP " + r.status}`);
  return j;
}

async function kirimEmail(ke: string[], judul: string, teks: string) {
  const url = Deno.env.get("EMAIL_APPS_SCRIPT_URL"), token = Deno.env.get("EMAIL_APPS_SCRIPT_TOKEN");
  if (!url || !token) throw new Error("Secret EMAIL_APPS_SCRIPT_URL / EMAIL_APPS_SCRIPT_TOKEN belum diisi.");
  const r = await fetch(url, {
    method: "POST", redirect: "follow", headers: { "Content-Type": "text/plain;charset=utf-8" },
    body: JSON.stringify({ token, to: ke, subject: judul, text: teks.replace(/\*/g, ""), html: keHtml(teks) }),
  });
  const t = await r.text();
  let j: any = null;
  try { j = JSON.parse(t); } catch { /* bukan JSON */ }
  if (!j || j.status !== "success") throw new Error(`Email: ${j?.message ?? t.slice(0, 200)}`);
  return j;
}

const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
function keHtml(teks: string) {
  const isi = esc(teks).replace(/\*([^*\n]+)\*/g, "<b>$1</b>").replace(/(https?:\/\/[^\s<]+)/g, '<a href="$1">$1</a>').replace(/\n/g, "<br>");
  return `<div style="font-family:Arial,sans-serif;font-size:14px;line-height:1.5">${isi}` +
    `<hr style="border:none;border-top:1px solid #ddd;margin-top:16px"><div style="color:#888;font-size:12px">Pesan otomatis SIM-PMKP. Jangan dibalas.</div></div>`;
}

const daftarEmail = (set: any, k: Kelompok): string[] =>
  ((set.email_penerima?.[k] ?? []) as string[]).map((x) => String(x).trim()).filter((x) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(x));

// Kirim satu pesan sesuai aturan kejadian -> kelompok, per saluran
async function kirim(db: SupabaseClient, set: any, kejadian: Kejadian, ref: string | null, pesan: Pesan, uji = false) {
  const aturan = set.aturan?.[kejadian] ?? {};
  const hasil: Record<string, string> = {};
  for (const saluran of ["wa", "email"] as const) {
    const kelompok = aturan[saluran] as Kelompok | "" | undefined;
    const tulis = async (status: string, keterangan = "") => {
      hasil[saluran] = status + (keterangan ? `: ${keterangan}` : "");
      await catat(db, { kejadian, ref, saluran, tujuan: kelompok || null, status, keterangan, uji });
    };
    if (!kelompok) continue;
    if (saluran === "wa" && !set.wa_aktif) continue;
    if (saluran === "email" && !set.email_aktif) continue;
    if (ref && !uji && await sudahTerkirim(db, kejadian, ref, saluran)) { hasil[saluran] = "dilewati: sudah pernah dikirim"; continue; }
    try {
      if (saluran === "wa") {
        const id = set.wa_grup?.[kelompok]?.id;
        if (!id) { await tulis("dilewati", `ID grup WA "${kelompok}" belum diisi`); continue; }
        await fonnte("send", { target: id, message: pesan.teks });
      } else {
        const ke = daftarEmail(set, kelompok);
        if (!ke.length) { await tulis("dilewati", `penerima email "${kelompok}" belum diisi`); continue; }
        await kirimEmail(ke, pesan.judul, pesan.teks);
      }
      await tulis("terkirim");
    } catch (e) {
      await tulis("gagal", (e as Error).message);
    }
  }
  return hasil;
}

async function prosesKejadian(db: SupabaseClient, kejadian: Kejadian, id: string | null, o: { uji: boolean }) {
  const set = await pengaturan(db);
  if (!set.wa_aktif && !set.email_aktif) return { ok: true, keterangan: "Notifikasi nonaktif." };
  const p = await susunPesan(db, kejadian, id);
  if (!p.pesan) {
    await catat(db, { kejadian, ref: p.ref, saluran: "-", status: "dilewati", keterangan: p.alasan ?? "" });
    return { ok: true, keterangan: p.alasan };
  }
  return { ok: true, hasil: await kirim(db, set, kejadian, p.ref, p.pesan, o.uji) };
}

async function kirimTes(db: SupabaseClient, saluran: string, kelompok: string, nama: string) {
  const set = await pengaturan(db);
  if (!["wa", "email"].includes(saluran) || !["komite", "pic"].includes(kelompok)) throw new HttpError(400, "Saluran/kelompok tidak valid.");
  const pesan: Pesan = {
    judul: "[SIM-PMKP] Tes notifikasi",
    teks: `✅ *Tes notifikasi SIM-PMKP*\nDikirim oleh ${nama}, ${waktuSekarang()}.\nKelompok: ${kelompok === "komite" ? "Komite Mutu" : "PIC data mutu"}.\n\n${set.url_aplikasi}`,
  };
  // Tes boleh dikirim walau saklar saluran mati, untuk mencoba sebelum diaktifkan
  const s = { ...set, wa_aktif: true, email_aktif: true, aturan: { tes: { [saluran]: kelompok } } };
  return { hasil: await kirim(db, s, "tes" as Kejadian, null, pesan, true) };
}

async function status(db: SupabaseClient) {
  const set = await pengaturan(db);
  const out: Record<string, unknown> = {
    token_sistem: !!Deno.env.get("NOTIFIKASI_TOKEN"),
    email_terpasang: !!(Deno.env.get("EMAIL_APPS_SCRIPT_URL") && Deno.env.get("EMAIL_APPS_SCRIPT_TOKEN")),
    fonnte_terpasang: !!Deno.env.get("FONNTE_TOKEN"),
    url_fungsi: set.url_fungsi,
  };
  if (out.fonnte_terpasang) {
    try {
      const d = await fonnte("device");
      out.fonnte = { status: d.device_status, nomor: d.device, nama: d.name, paket: d.package, kuota: d.quota, kedaluwarsa: d.expired };
    } catch (e) { out.fonnte = { error: (e as Error).message }; }
  }
  return out;
}

// ---------------------------------------------------------------------
// Penyusun pesan
// ---------------------------------------------------------------------
function waktuSekarang() {
  return new Intl.DateTimeFormat("id-ID", { timeZone: ZONA, dateStyle: "medium", timeStyle: "short" }).format(new Date());
}
function hariIniWIB() {
  return new Intl.DateTimeFormat("en-CA", { timeZone: ZONA, year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
}
// timestamptz (ada zona) -> WIB; timestamp tanpa zona dianggap sudah WIB
function fmtWaktu(s: string | null, jam = true) {
  if (!s) return "-";
  const t = String(s);
  const adaZona = /(Z|[+-]\d\d:?\d\d)$/.test(t);
  const d = adaZona ? new Date(t) : new Date(t.replace(" ", "T") + "Z");
  if (isNaN(d.getTime())) return t;
  return new Intl.DateTimeFormat("id-ID", { timeZone: adaZona ? ZONA : "UTC", day: "2-digit", month: "short", year: "numeric",
    ...(jam && /\d\d:\d\d/.test(t) ? { hour: "2-digit", minute: "2-digit" } : {}) }).format(d);
}
const potong = (s: string | null | undefined, n: number) => { const t = String(s ?? "").replace(/\s+/g, " ").trim(); return t.length > n ? t.slice(0, n - 1) + "…" : t; };
const unitInsiden = (r: any) => r?.detail_spesifik?.unit_penyebab || r?.detail_spesifik?.unit_terkait || r?.unit_pelapor || "-";

async function susunPesan(db: SupabaseClient, kejadian: Kejadian, id: string | null): Promise<{ pesan: Pesan | null; ref: string | null; alasan?: string }> {
  const set = await pengaturan(db);
  const url = set.url_aplikasi;

  if (kejadian === "insiden_baru") {
    if (!id) return { pesan: null, ref: null, alasan: "id insiden kosong" };
    const { data: r } = await db.from("data_insiden")
      .select("id_insiden, jenis_insiden, grading_risiko, unit_pelapor, lokasi_kejadian, waktu_insiden, waktu_lapor, detail_spesifik")
      .eq("id_insiden", id).maybeSingle();
    if (!r) return { pesan: null, ref: id, alasan: "insiden tidak ditemukan" };
    const lapor = r.waktu_lapor ? new Date(/(Z|[+-]\d\d:?\d\d)$/.test(r.waktu_lapor) ? r.waktu_lapor : r.waktu_lapor.replace(" ", "T") + "+07:00") : new Date();
    if (Date.now() - lapor.getTime() > 3 * 864e5) return { pesan: null, ref: id, alasan: "laporan lama (impor), tidak dikirim" };
    const kpc = r.jenis_insiden === "KPC", sentinel = r.jenis_insiden === "Sentinel";
    const ikon = kpc ? "⚠️" : sentinel ? "🚨" : ({ Merah: "🔴", Kuning: "🟡", Hijau: "🟢", Biru: "🔵" } as Record<string, string>)[r.grading_risiko] ?? "📝";
    const wIns = r.waktu_insiden ? new Date(String(r.waktu_insiden).replace(" ", "T") + (/(Z|[+-]\d\d:?\d\d)$/.test(r.waktu_insiden) ? "" : "+07:00")) : null;
    const telat = wIns && !isNaN(wIns.getTime()) && (lapor.getTime() - wIns.getTime()) > 48 * 36e5;
    const baris = [
      `${ikon} *${kpc ? "Laporan KPC baru" : `Laporan IKP baru – ${r.jenis_insiden || "-"}`}*`,
      kpc ? null : `Grading (menurut pelapor, belum diverifikasi): *${r.grading_risiko || "-"}*`,
      `Unit pelapor: ${r.unit_pelapor || "-"}`,
      `Lokasi: ${r.lokasi_kejadian || "-"}`,
      `Waktu kejadian: ${fmtWaktu(r.waktu_insiden)}`,
      `Dilaporkan: ${fmtWaktu(r.waktu_lapor)}${telat ? " ⏱ (lebih dari 2×24 jam)" : ""}`,
      sentinel ? "\n❗ *Sentinel:* wajib RCA (maks. 45 hari) dan lapor KNKP." : null,
      !kpc && !sentinel && ["Merah", "Kuning"].includes(r.grading_risiko) ? "\nPerlu segera diverifikasi; grading ini mewajibkan RCA." : null,
      `\nKode laporan: ${String(r.id_insiden).slice(0, 8)}`,
      `Verifikasi di Daftar Insiden: ${url}daftar_insiden.html`,
    ].filter((x) => x !== null).join("\n");
    return { pesan: { judul: `[SIM-PMKP] ${kpc ? "KPC baru" : `IKP baru ${r.jenis_insiden} (${r.grading_risiko})`} – ${r.unit_pelapor || ""}`, teks: baris }, ref: id };
  }

  if (kejadian === "risiko_diajukan") {
    if (!id) return { pesan: null, ref: null, alasan: "id risiko kosong" };
    const { data: r } = await db.from("data_risiko")
      .select("id_risiko, unit_kerja, kategori_risiko, risiko_teridentifikasi, tingkat_risiko, skor_risiko, status").eq("id_risiko", id).maybeSingle();
    if (!r) return { pesan: null, ref: id, alasan: "risiko tidak ditemukan" };
    if (r.status !== "diajukan") return { pesan: null, ref: id, alasan: `status risiko sekarang ${r.status}` };
    const teks = [
      "📋 *Risiko diajukan untuk verifikasi*",
      `Unit: ${r.unit_kerja || "-"}`,
      `Kategori: ${r.kategori_risiko || "-"}`,
      `Risiko: ${potong(r.risiko_teridentifikasi, 220)}`,
      `Tingkat: *${r.tingkat_risiko || "-"}*${r.skor_risiko ? ` (skor ${r.skor_risiko})` : ""}`,
      `\nVerifikasi di Dasbor & Verifikasi Risiko: ${url}dasbor_risiko.html`,
    ].join("\n");
    return { pesan: { judul: `[SIM-PMKP] Risiko diajukan – ${r.unit_kerja} (${r.tingkat_risiko || "-"})`, teks }, ref: `${id}@${hariIniWIB()}` };
  }

  if (kejadian === "tindak_lanjut_terlambat") {
    const hari = hariIniWIB();
    const { data: tl, error } = await db.from("insiden_tindak_lanjut").select("id, id_insiden, tindakan, pic, tenggat")
      .in("status", ["rencana", "berjalan"]).lt("tenggat", hari).order("tenggat").limit(1000);
    if (error) throw error;
    if (!tl?.length) return { pesan: null, ref: hari, alasan: "tidak ada tindak lanjut yang lewat tenggat" };
    const ids = [...new Set(tl.map((t) => t.id_insiden))];
    const ins = new Map<string, any>();
    for (let i = 0; i < ids.length; i += 100) {
      const { data } = await db.from("data_insiden").select("id_insiden, jenis_insiden, unit_pelapor, detail_spesifik").in("id_insiden", ids.slice(i, i + 100));
      (data ?? []).forEach((r) => ins.set(r.id_insiden, r));
    }
    const MAKS = 20;
    const baris = tl.slice(0, MAKS).map((t, i) => {
      const r = ins.get(t.id_insiden);
      const lewat = Math.round((Date.parse(hari) - Date.parse(t.tenggat)) / 864e5);
      return `${i + 1}. [${r?.jenis_insiden || "-"} · ${unitInsiden(r)}] ${potong(t.tindakan, 90)}\n    PIC: ${t.pic || "-"} — tenggat ${fmtWaktu(t.tenggat, false)} (lewat ${lewat} hari)`;
    });
    const teks = [`⏰ *Tindak lanjut insiden lewat tenggat: ${tl.length}*`, `Per ${fmtWaktu(hari, false)}`, "", ...baris,
      tl.length > MAKS ? `…dan ${tl.length - MAKS} lainnya.` : null,
      `\nPerbarui status atau tenggat di Daftar Insiden: ${url}daftar_insiden.html`].filter((x) => x !== null).join("\n");
    return { pesan: { judul: `[SIM-PMKP] ${tl.length} tindak lanjut insiden lewat tenggat`, teks }, ref: hari };
  }

  // belum_lapor: data mutu BULAN LALU (dikirim tanggal 5)
  const [th, bl] = hariIniWIB().split("-").map(Number);
  const tahun = bl === 1 ? th - 1 : th, bulan = bl === 1 ? 12 : bl - 1;
  const ref = `${tahun}-${String(bulan).padStart(2, "0")}`;
  const { data: unit, error: e1 } = await db.from("master_unit").select("nama_unit, daftar_form").order("nama_unit");
  if (e1) throw e1;
  const terisi = new Set<string>();
  for (let dari = 0; ; dari += 1000) {
    const { data, error } = await db.rpc("kepatuhan_pelaporan_mutu", { p_tahun: tahun })
      .order("unit_kerja").order("id_form").order("bulan").range(dari, dari + 999);
    if (error) throw error;
    (data ?? []).filter((x: any) => x.bulan === bulan && Number(x.jumlah) > 0)
      .forEach((x: any) => terisi.add(`${String(x.unit_kerja).trim().toLowerCase()}|${x.id_form}`));
    if (!data || data.length < 1000) break;
  }
  const wajib = (unit ?? []).map((u) => ({ unit: u.nama_unit, form: String(u.daftar_form || "").split(",").map((s) => s.trim()).filter(Boolean) }))
    .filter((u) => u.form.length);
  if (!wajib.length) return { pesan: null, ref, alasan: "belum ada unit dengan daftar formulir" };
  const kurang = wajib.map((u) => ({ unit: u.unit, belum: u.form.filter((f) => !terisi.has(`${u.unit.trim().toLowerCase()}|${f}`)), total: u.form.length }))
    .filter((u) => u.belum.length);
  const namaBulan = `${BULAN[bulan - 1]} ${tahun}`;
  const nmForm = (f: string) => f.replace(/_/g, " ");
  const teks = kurang.length
    ? [`📊 *Pengingat pelaporan data mutu – ${namaBulan}*`,
       `${kurang.length} dari ${wajib.length} unit belum lengkap:`, "",
       ...kurang.map((u) => `• *${u.unit}* (${u.total - u.belum.length}/${u.total}): ${u.belum.map(nmForm).join(", ")}`),
       `\nMohon segera dilengkapi di menu Input Mutu: ${url}input_mutu.html`,
       `Rekap: ${url}kepatuhan_pelaporan.html`].join("\n")
    : [`✅ *Pelaporan data mutu ${namaBulan} lengkap*`, `Seluruh ${wajib.length} unit sudah mengisi semua formulir wajib. Terima kasih.`,
       `\nRekap: ${url}kepatuhan_pelaporan.html`].join("\n");
  return { pesan: { judul: `[SIM-PMKP] ${kurang.length ? `${kurang.length} unit belum lengkap` : "Semua unit lengkap"} – data mutu ${namaBulan}`, teks }, ref };
}
