// CRM > Fleet live positions (migration 156). POST with x-cron-token from pg_cron once a day (05:30 IST), or with the user's sign-in (Refresh button):
//   {job: "sweep"}                   all coverage circles (cron: skipped if a check ran in the last 20 h; Refresh: now, within budget)
//   {job: "area", lat, lon}          one circle of 250 nm around a pickup point ("check this area now")
//   {job: "sweep", retry: true}      06:30 IST job: runs only when the 05:30 check failed
//   {job: "geo", q: "kamla nagar"}   localities in India (OpenStreetMap / Photon), cached 30 days
//   {job: "metar", codes: [ICAO]}    airport weather from aviationweather.gov, cached 30 min in the database
// Source: adsb.lol /v2/point (free, ODbL, keyless limit 500 calls a day per IP). Only VT- aircraft are passed on to the database.
// The source address is a setting, so the office receiver or a proxy with the same /v2 API can replace it without a code change.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { asUser, cors, cronOk, json, HttpError, rpc } from "../_shared/ads_deno.ts";

type Plan = { due: boolean; reason: string | null; circles: [number, number][]; source_url: string; api_key: string | null; budget_left: number };
type Ac = Record<string, unknown> & { r?: string; hex?: string; seen?: number; seen_pos?: number };

const UA = "WeOneCRM-Fleet/1.0 (+https://crm.weoneaviation.in; charter desk, low volume)";
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function point(plan: Plan, lat: number, lon: number): Promise<Ac[]> {
  const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 20000);
  try {
    const headers: Record<string, string> = { "User-Agent": UA, Accept: "application/json" };
    if (plan.api_key) headers["x-api-key"] = plan.api_key;
    const res = await fetch(`${plan.source_url}/v2/point/${lat.toFixed(2)}/${lon.toFixed(2)}/250`, { headers, signal: ctl.signal });
    if (res.status === 429) throw new HttpError(429, "adsb.lol says too many requests today (limit reached); the next sweep will try again");
    if (!res.ok) throw new Error(`adsb.lol answered HTTP ${res.status}`);
    const b = await res.json().catch(() => ({}));
    return Array.isArray(b?.ac) ? b.ac : [];
  } catch (e) {
    if ((e as Error).name === "AbortError") throw new Error("adsb.lol did not answer within 20 s");
    throw e;
  } finally { clearTimeout(t); }
}

async function run(plan: Plan, circles: [number, number][], area: boolean) {
  const t0 = Date.now(); const best = new Map<string, Ac>(); let calls = 0; let error: string | null = null;
  for (const [lat, lon] of circles) {
    try {
      calls++;
      for (const a of await point(plan, lat, lon)) {
        const reg = String(a.r ?? "").toUpperCase();
        if (!reg.startsWith("VT-")) continue;
        const key = String(a.hex ?? reg);
        const age = Number(a.seen_pos ?? a.seen ?? 999);
        const prev = best.get(key);
        if (!prev || age < Number(prev.seen_pos ?? prev.seen ?? 999)) best.set(key, a);
      }
    } catch (e) {
      error = (e as Error).message;
      if (e instanceof HttpError) break;              // rate limited: stop this sweep, keep what was found
    }
    if (circles.length > 1) await sleep(400);          // polite spacing between calls
  }
  const ok = error === null || best.size > 0;
  const r = await rpc("svc_fleet_ingest", { p_ac: [...best.values()], p_calls: calls, p_ok: ok && error === null,
    p_error: error, p_ms: Date.now() - t0, p_area: area });
  return { ...(r as object), calls, error, seconds: Math.round((Date.now() - t0) / 1000) };
}

// Airport weather: cached rows first; the rest in ONE request to aviationweather.gov (limit 100 requests/min; METARs change hourly).
async function metar(codes: unknown) {
  const list = (Array.isArray(codes) ? codes : []).map((c) => String(c).toUpperCase()).filter((c) => /^[A-Z]{4}$/.test(c)).slice(0, 8);
  if (!list.length) return { metar: {} };
  const c = await rpc("svc_fleet_metar_get", { p_codes: list }) as { fresh: Record<string, unknown>; stale: string[] };
  const out: Record<string, unknown> = { ...c.fresh };
  if (c.stale.length) {
    const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 10000);
    try {
      const res = await fetch(`https://aviationweather.gov/api/data/metar?ids=${c.stale.join(",")}&format=json`, { headers: { "User-Agent": UA }, signal: ctl.signal });
      const rows = res.status === 200 ? await res.json().catch(() => []) : [];
      const got: Record<string, unknown> = {};
      for (const r of Array.isArray(rows) ? rows : []) {
        if (!r?.icaoId || got[r.icaoId]) continue;
        got[r.icaoId] = { raw: r.rawOb, obs: r.obsTime, temp: r.temp, wdir: r.wdir, wspd: r.wspd, visib: r.visib, cat: r.fltCat, wx: r.wxString ?? null, cover: r.cover ?? null };
      }
      for (const k of c.stale) out[k] = got[k] ?? null;                 // null = station has no METAR (cached too, so we don't ask again)
      await rpc("svc_fleet_metar_put", { p_codes: c.stale, p_data: got });
    } catch { /* weather is optional: return what we have */ } finally { clearTimeout(t); }
  }
  return { metar: out };
}

// Locality search (Kamla Nagar, Andheri, Sector 29): OpenStreetMap data through Photon (photon.komoot.io, free, fair use).
// Cached 30 days per text, India only, a handful of results. The browser only asks after typing stops.
type GeoHit = { name: string; area: string | null; city: string | null; state: string | null; lat: number; lon: number; type: string | null };
async function geo(q: unknown) {
  const text = String(q ?? "").replace(/\s+/g, " ").trim().slice(0, 60);
  if (text.length < 3) return { places: [] };
  const hit = await rpc("svc_fleet_geo_get", { p_q: text });
  if (Array.isArray(hit)) return { places: hit, cached: true };
  const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 8000);
  try {
    const url = `https://photon.komoot.io/api/?q=${encodeURIComponent(text)}&limit=10&lang=en&bbox=68,6,98,37.5`;
    const res = await fetch(url, { headers: { "User-Agent": UA }, signal: ctl.signal });
    if (res.status !== 200) return { places: [], error: `place search answered ${res.status}` };
    const j = await res.json().catch(() => null) as { features?: { geometry?: { coordinates?: number[] }; properties?: Record<string, string> }[] } | null;
    const seen = new Set<string>(); const places: GeoHit[] = [];
    for (const f of j?.features ?? []) {
      const p = f.properties ?? {}; const c = f.geometry?.coordinates ?? [];
      if (p.countrycode !== "IN" || !p.name || c.length < 2) continue;
      const area = p.district || p.locality || null;
      const key = `${p.name}|${p.city || p.county || ""}`.toLowerCase();
      if (seen.has(key)) continue; seen.add(key);
      places.push({ name: p.name, area: area && area !== p.name ? area : null, city: p.city || p.county || null, state: p.state || null,
        lat: Math.round(c[1] * 1e5) / 1e5, lon: Math.round(c[0] * 1e5) / 1e5, type: p.type || p.osm_value || null });
      if (places.length >= 6) break;
    }
    await rpc("svc_fleet_geo_put", { p_q: text, p_data: places });
    return { places };
  } catch { return { places: [], error: "place search did not answer" } } finally { clearTimeout(t); }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  try {
    const body = await req.json().catch(() => ({})) as { job?: string; lat?: number; lon?: number; retry?: boolean; codes?: string[]; q?: string };
    const job = body.job ?? "sweep";
    if (!["sweep", "area", "metar", "geo"].includes(job)) return json(req, 422, { detail: "job: sweep, area, metar or geo" });
    const cron = await cronOk(req);
    if (!cron) {
      const a = await asUser(req, "api_fleet_access") as { can_view: boolean };
      if (!a?.can_view) throw new HttpError(403, "You do not have access to Fleet");
    }
    if (job === "metar") return json(req, 200, await metar(body.codes));
    if (job === "geo") return json(req, 200, await geo(body.q));
    if (job === "area") {
      const lat = Number(body.lat), lon = Number(body.lon);
      if (!(lat > 5 && lat < 38 && lon > 67 && lon < 98)) return json(req, 422, { detail: "Pick a place in India" });
      const plan = await rpc("svc_fleet_plan", { p_force: true, p_calls: 1 }) as Plan;
      if (!plan.due) return json(req, 200, { skipped: plan.reason });
      return json(req, 200, await run(plan, [[lat, lon]], true));
    }
    const plan = await rpc("svc_fleet_plan", { p_force: !cron, p_retry: cron && body.retry === true }) as Plan;
    if (!plan.due) return json(req, 200, { skipped: plan.reason });
    return json(req, 200, await run(plan, plan.circles, false));
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    return json(req, status, { detail: (e as Error).message });
  }
});
