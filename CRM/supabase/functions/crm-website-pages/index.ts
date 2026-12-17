// crm-website-pages (migration 174): Website > Pages & content. POST {site, jobs} with x-cron-token (pg_cron) or a
// signed-in Admin/approver. Self-contained so it deploys as one file.
//   content  reads <site>/content-index.json (the page list the website publishes) and saves it for Pages & content
//   index    URL Inspection for every sitemap page, oldest check first, up to 120 a run (Google allows 2,000 a day per site)
//   form     GETs the website's form check address; it tests the CRM hand-off without creating a lead
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const admin = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { autoRefreshToken: false, persistSession: false } });
const ALLOWED = new Set(["https://crm.weoneaviation.in", "https://crm-pi-self.vercel.app", "http://localhost:5173"]);
const PREVIEW = /^https:\/\/crm-[a-z0-9-]+-weone404\.vercel\.app$/;
const cors = (req: Request) => {
  const o = req.headers.get("Origin") ?? "";
  return { "Access-Control-Allow-Origin": ALLOWED.has(o) || PREVIEW.test(o) ? o : "https://crm.weoneaviation.in",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-token", "Access-Control-Allow-Methods": "POST, OPTIONS", "Vary": "Origin" };
};
const json = (req: Request, status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { ...cors(req), "Content-Type": "application/json" } });
const UA = "Mozilla/5.0 (compatible; WeOneCRM-SiteCheck/1.0)";

async function rpc(fn: string, args: Record<string, unknown> = {}) {
  const { data, error } = await admin.rpc(fn, args);
  if (error) throw new Error(`${fn}: ${error.message}`);
  return data;
}
async function allowed(req: Request) {
  const t = req.headers.get("x-cron-token");
  if (t) { const { data } = await admin.rpc("svc_cron_token_ok", { token: t }); if (data === true) return true; }
  const auth = req.headers.get("Authorization") ?? "";
  if (!/^Bearer\s+\S+/.test(auth)) return false;
  const user = createClient(URL_, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } }, auth: { autoRefreshToken: false, persistSession: false } });
  const { data } = await user.rpc("api_web_access");
  return Boolean((data as { can_run?: boolean } | null)?.can_run);
}
async function timed(url: string, init: RequestInit = {}, ms = 20000) {
  const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), ms); const s = performance.now();
  try { const res = await fetch(url, { redirect: "follow", ...init, signal: ctl.signal }); return { res, ms: Math.round(performance.now() - s) }; }
  finally { clearTimeout(t); }
}
const gscSite = (v: string) => {
  const s = String(v ?? "").trim();
  if (/^sc-domain:[a-z0-9.-]+\.[a-z]{2,}$/i.test(s)) return s.toLowerCase();
  if (/^https?:\/\/[a-z0-9.-]+\.[a-z]{2,}(\/.*)?$/i.test(s)) return s.endsWith("/") ? s : `${s}/`;
  return null;
};

type Work = { site_id: string; site_url: string | null; key_pages: string[]; gsc_url: string | null; client_id: string | null; client_secret: string | null; refresh_token: string | null };

async function content(w: Work) {
  const { res } = await timed(new URL("/content-index.json", w.site_url!).toString(), { headers: { "User-Agent": UA } });
  if (res.status === 404) return "No content-index.json on this website (optional)";
  if (!res.ok) throw new Error(`content-index.json answered ${res.status}`);
  const b = await res.json().catch(() => null) as { pages?: any[] } | null;
  if (!b || !Array.isArray(b.pages)) throw new Error("content-index.json is not in the expected format");
  const s = (v: unknown, n: number) => (v == null ? null : String(v).slice(0, n));
  const pages = b.pages.filter((p) => p && typeof p.path === "string" && /^\/[A-Za-z0-9/_-]*$/.test(p.path)).slice(0, 2000)
    .map((p) => ({ path: p.path, title: s(p.title, 200), area: s(p.area, 80), type: s(p.type, 30), updated: s(p.updated, 10), advocate: s(p.advocate, 60),
      hi_path: typeof p.hi_path === "string" && /^\/[A-Za-z0-9/_-]*$/.test(p.hi_path) ? p.hi_path : null }));
  await rpc("svc_web_check_save", { p_key: "content_index", p_data: { pages }, p_site: w.site_id });
  return `${pages.length} pages listed`;
}

async function index(w: Work, deadline: number) {
  const site = gscSite(w.gsc_url ?? "");
  if (!site) return "Search Console is not connected (skipped)";
  if (!w.client_id || !w.client_secret || !w.refresh_token) throw new Error("Google sign-in is not saved yet (Connections & keys > Google)");
  const tr = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "refresh_token", client_id: w.client_id, client_secret: w.client_secret, refresh_token: w.refresh_token }).toString() });
  const tb = await tr.json().catch(() => ({}));
  if (!tr.ok || !tb.access_token) throw new Error(`Google sign-in failed: ${tb.error ?? tr.status}`);
  const urls = (await rpc("svc_web_inspect_queue", { p_site: w.site_id, p_limit: 120 }) as string[]) ?? [];
  let ok = 0, quota = false, firstErr = "", next = 0;
  // 5 at a time: Google allows 600 inspections a minute per site, so a 100-page site finishes in one run
  const worker = async () => {
    while (next < urls.length && !quota && Date.now() < deadline) {
      const u = urls[next++];
      const r = await fetch("https://searchconsole.googleapis.com/v1/urlInspection/index:inspect", { method: "POST",
        headers: { Authorization: `Bearer ${tb.access_token}`, "Content-Type": "application/json" }, body: JSON.stringify({ inspectionUrl: u, siteUrl: site, languageCode: "en-IN" }) });
      const b = await r.json().catch(() => ({}));
      if (r.status === 429) { quota = true; break; }
      if (!r.ok) { firstErr ||= `Search Console ${r.status}: ${String(b?.error?.message ?? "").slice(0, 200)}`; continue; }
      const i = b?.inspectionResult?.indexStatusResult ?? {}; const rich = b?.inspectionResult?.richResultsResult;
      await rpc("svc_web_check_save", { p_site: w.site_id, p_key: `inspect:${u}`, p_data: {
        verdict: i.verdict ?? null, coverage: i.coverageState ?? null, robots: i.robotsTxtState ?? null, indexing: i.indexingState ?? null, fetch: i.pageFetchState ?? null,
        last_crawl: i.lastCrawlTime ?? null, google_canonical: i.googleCanonical ?? null, user_canonical: i.userCanonical ?? null, crawled_as: i.crawledAs ?? null,
        rich: rich ? { verdict: rich.verdict ?? null, types: (rich.detectedItems ?? []).map((d: any) => String(d.richResultType)) } : null,
        link: b?.inspectionResult?.inspectionResultLink ?? null } });
      ok++;
    }
  };
  await Promise.all(Array.from({ length: 5 }, worker));
  if (!ok && firstErr) throw new Error(firstErr);
  const keep = (await rpc("svc_web_inspect_keep", { p_site: w.site_id }) as string[]) ?? [];
  await rpc("svc_web_checks_prune", { p_prefix: "inspect:", p_keep: [...keep, ...w.key_pages.map((u) => `inspect:${u}`)], p_site: w.site_id });
  return `${ok} of ${urls.length} pages inspected${quota ? " (Google's daily limit reached; the rest continue tomorrow)" : ""}`;
}

async function form(w: Work) {
  const url = await rpc("svc_web_form_url", { p_site: w.site_id }) as string | null;
  if (!url) return "No form check address set (optional)";
  let data: Record<string, unknown>;
  try {
    const { res, ms } = await timed(url, { headers: { "User-Agent": UA, "Cache-Control": "no-cache" } }, 30000);
    const b = await res.json().catch(() => ({})) as Record<string, unknown>;
    data = { ok: res.ok && b.ok === true, status: res.status, ms, crm: b.crm ?? null, email: b.email ?? null, detail: String(b.detail ?? b.error ?? "").slice(0, 300) };
  } catch (e) { data = { ok: false, status: 0, crm: null, email: null, detail: `Did not answer: ${(e as Error).message}`.slice(0, 300) }; }
  await rpc("svc_web_check_save", { p_key: "form_check", p_data: data, p_site: w.site_id });
  if (!data.ok) throw new Error(`Enquiry form check failed: ${data.detail || `answered ${data.status}`}`);
  return `Enquiry form works (CRM ${data.crm}, email ${data.email})`;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, 405, { detail: "POST only" });
  const t0 = Date.now();
  try {
    if (!(await allowed(req))) return json(req, 403, { detail: "Only Admin or approvers can run website checks" });
    const body = await req.json().catch(() => ({})) as { site?: string; jobs?: string[] };
    const site = typeof body.site === "string" && /^[0-9a-f-]{36}$/i.test(body.site) ? body.site : null;
    const jobs = (body.jobs ?? ["content", "index", "form"]).filter((j) => ["content", "index", "form"].includes(j));
    const w = await rpc("svc_web_work", { p_site: site }) as Work;
    if (!w.site_url) return json(req, 422, { detail: "Add the web address first" });
    const results: Record<string, { status: string; detail: string }> = {};
    for (const j of jobs) {
      const id = await rpc("svc_web_run_begin", { p_job: j, p_site: w.site_id });
      try {
        const detail = j === "content" ? await content(w) : j === "index" ? await index(w, t0 + 120000) : await form(w);
        results[j] = { status: "ok", detail };
        await rpc("svc_web_run_end", { p_id: id, p_status: "ok", p_detail: detail });
      } catch (e) {
        const detail = (e as Error).message.slice(0, 500);
        results[j] = { status: "error", detail };
        await rpc("svc_web_run_end", { p_id: id, p_status: "error", p_detail: detail });
      }
    }
    return json(req, 200, { results, seconds: Math.round((Date.now() - t0) / 1000) });
  } catch (e) {
    return json(req, 500, { detail: (e as Error).message });
  }
});
