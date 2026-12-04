// CRM > Fleet live positions (migration 156). POST with x-cron-token from pg_cron once a day (05:30 IST), or with the user's sign-in (Refresh button):
//   {job: "sweep"}                   all coverage circles (cron: skipped if a check ran in the last 20 h; Refresh: now, within budget)
//   {job: "area", lat, lon}          one circle of 250 nm around a pickup point ("check this area now")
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

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  try {
    const body = await req.json().catch(() => ({})) as { job?: string; lat?: number; lon?: number };
    const job = body.job ?? "sweep";
    if (!["sweep", "area"].includes(job)) return json(req, 422, { detail: "job: sweep or area" });
    const cron = await cronOk(req);
    if (!cron) {
      const a = await asUser(req, "api_fleet_access") as { can_view: boolean };
      if (!a?.can_view) throw new HttpError(403, "You do not have access to Fleet");
    }
    if (job === "area") {
      const lat = Number(body.lat), lon = Number(body.lon);
      if (!(lat > 5 && lat < 38 && lon > 67 && lon < 98)) return json(req, 422, { detail: "Pick a place in India" });
      const plan = await rpc("svc_fleet_plan", { p_force: true, p_calls: 1 }) as Plan;
      if (!plan.due) return json(req, 200, { skipped: plan.reason });
      return json(req, 200, await run(plan, [[lat, lon]], true));
    }
    const plan = await rpc("svc_fleet_plan", { p_force: !cron }) as Plan;
    if (!plan.due) return json(req, 200, { skipped: plan.reason });
    return json(req, 200, await run(plan, plan.circles, false));
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    return json(req, status, { detail: (e as Error).message });
  }
});
