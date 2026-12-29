// =====================================================================
// Edge Function: ambil-inm-kemenkes
// Mengambil tabel INM satu rumah sakit untuk satu tahun dari halaman publik
// Ditjen Kesehatan Lanjutan Kemenkes (https://keslan.kemkes.go.id/inm).
// Browser tidak bisa mengambilnya langsung (beda domain), jadi lewat server.
//
// Hanya administrator. Alamat situs tetap (bukan proxy umum): pemanggil hanya
// mengirim id RS dari tabel rs_pembanding dan tahun. Fungsi mengembalikan
// potongan tabel HTML; penguraian & penyimpanan dilakukan di pembanding_inm.js.
//
// Body: { id_rs: uuid, tahun: 2026 }  ->  { html, alamat }
// Deploy:  supabase functions deploy ambil-inm-kemenkes
// =====================================================================

import { createClient } from "jsr:@supabase/supabase-js@2";

const ASAL = (Deno.env.get("ASAL_DIIZINKAN") ?? "https://muturssa.github.io,http://127.0.0.1:5500,http://localhost:5500")
  .split(",").map((s) => s.trim()).filter(Boolean);
const SITUS = "https://keslan.kemkes.go.id/inm";
const BATAS_WAKTU_MS = 30_000;

class HttpError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

function balas(req: Request, body: unknown, status = 200) {
  const asal = req.headers.get("origin") ?? "";
  return new Response(body === null ? "ok" : JSON.stringify(body), {
    status,
    headers: {
      "Access-Control-Allow-Origin": ASAL.includes(asal) ? asal : ASAL[0],
      "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Vary": "Origin",
      "Content-Type": "application/json",
    },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return balas(req, null);
  try {
    if (req.method !== "POST") throw new HttpError(405, "Method tidak diizinkan.");
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { auth: { persistSession: false, autoRefreshToken: false } });

    // Pemanggil harus administrator aktif (dicek di server)
    const jwt = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
    const { data: u, error: eu } = await admin.auth.getUser(jwt);
    if (eu || !u.user) throw new HttpError(401, "Sesi tidak valid, silakan login ulang.");
    const { data: profil } = await admin.from("profiles").select("role, status, wajib_ganti_password").eq("id", u.user.id).single();
    if (!profil || profil.status !== "Aktif" || profil.wajib_ganti_password) throw new HttpError(403, "Akun Anda tidak aktif.");
    const { data: rp } = await admin.from("role_permissions").select("is_admin").eq("role", profil.role).maybeSingle();
    if (!rp?.is_admin) throw new HttpError(403, "Hanya Komite Mutu yang dapat mengambil data pembanding.");

    const body = await req.json().catch(() => ({}));
    const tahun = Number(body.tahun);
    if (!Number.isInteger(tahun) || tahun < 2020 || tahun > 2100) throw new HttpError(400, "Tahun tidak valid.");
    const { data: rs } = await admin.from("rs_pembanding").select("kata_kunci").eq("id", String(body.id_rs ?? "")).maybeSingle();
    if (!rs) throw new HttpError(400, "RS pembanding tidak ditemukan.");

    const alamat = `${SITUS}?${new URLSearchParams({ tahun: String(tahun), search: rs.kata_kunci })}`;
    let res: Response;
    try {
      res = await fetch(alamat, {
        redirect: "error",
        signal: AbortSignal.timeout(BATAS_WAKTU_MS),
        headers: { "User-Agent": "SIM-PMKP-RSUD-Saras-Adyatma/1.0 (pembanding INM)", "Accept": "text/html" },
      });
    } catch (e) {
      console.error(e);
      throw new HttpError(502, "Situs Kemenkes tidak dapat dihubungi dari server.");
    }
    if (!res.ok) throw new HttpError(502, `Situs Kemenkes menolak permintaan (kode ${res.status}).`);
    const teks = await res.text();
    const awal = teks.search(/<table/i), akhir = teks.toLowerCase().lastIndexOf("</table>");
    if (awal < 0 || akhir < awal) throw new HttpError(502, "Tabel INM tidak ditemukan di situs Kemenkes.");
    return balas(req, { html: teks.slice(awal, akhir + 8), alamat });
  } catch (err) {
    if (err instanceof HttpError) return balas(req, { error: err.message }, err.status);
    console.error(err);
    return balas(req, { error: "Terjadi kesalahan internal server." }, 500);
  }
});
