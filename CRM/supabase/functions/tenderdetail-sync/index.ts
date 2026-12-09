// tenderdetail-sync (migration 161): pulls the Live tenders of every saved TenderDetail query into Tenders.
//   {action: "auto"}     pg_cron with x-cron-token, 06:07 / 06:17 / 06:27 IST. The first run of the day reads everything; later
//                        ones only fetch notices still missing, and stop before any TenderDetail request when none are missing.
//   {action: "refresh"}  "Refresh now" with the person's sign-in (Admin / Tenders managers, at most once an hour).
// Both answer at once and keep working in the background (EdgeRuntime.waitUntil), inside the 150 s Edge Function limit.
//
// One sign-in per run with the Login ID + password from Supabase Vault (never logged, never returned). Then: the dashboard
// (saved queries), every Live list page (50 tenders each), and the full notice of new tenders only, at most 25 per run with
// 1.5-3 s pauses, like a person clicking through. A notice is asked for right after its own list page (TenderDetail resolves
// the row number against the page the session read last) and its TDR is always checked before saving.
// Safety: 0 tenders read while the last good run had some = parser_error and nothing changes (svc_td_lists_save).
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import * as webpush from "jsr:@negrel/webpush@0.5.0";
import { asUser, cors, cronOk, HttpError, json, rpc } from "../_shared/ads_deno.ts";
import { antiForgery, isLoginPage, isSignedIn, parseDashboard, parseList, parseNotice, type TdRow } from "../_shared/td_parse.ts";

const BUILD = "tenders-2";
const BASE = "https://www.tenderdetail.com";
const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
const MAX_NOTICES = 25;
const MAX_PAGES = 30;                       // 30 x 50 = 1,500 live tenders across all queries
const DEADLINE_MS = 125_000;

class StopRun extends Error { constructor(public status: string, message: string) { super(message); } }
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const pause = () => sleep(1500 + Math.floor(Math.random() * 1500));

// A tiny cookie jar + fetch that follows redirects by hand (to keep every Set-Cookie on the way).
class Session {
  jar = new Map<string, string>();
  constructor(private deadline: number) {}
  private keep(res: Response) {
    for (const c of res.headers.getSetCookie?.() ?? []) {
      const [pair] = c.split(";");
      const i = pair.indexOf("=");
      if (i > 0) this.jar.set(pair.slice(0, i).trim(), pair.slice(i + 1).trim());
    }
  }
  async req(path: string, init: { method?: string; form?: Record<string, string>; ajax?: boolean } = {}): Promise<{ status: number; html: string; url: string }> {
    if (Date.now() > this.deadline) throw new StopRun("partial", "Time limit reached; the rest continues in the next run");
    let url = path.startsWith("http") ? path : BASE + path;
    let method = init.method ?? "GET";
    let body: string | undefined = init.form ? new URLSearchParams(init.form).toString() : undefined;
    for (let hop = 0; hop < 6; hop++) {
      const headers: Record<string, string> = {
        "User-Agent": UA, "Accept": init.ajax ? "*/*" : "text/html,application/xhtml+xml", "Accept-Language": "en-IN,en;q=0.9",
        "Referer": BASE + "/RegisterUser/Dashboard",
      };
      if (this.jar.size) headers["Cookie"] = [...this.jar].map(([k, v]) => `${k}=${v}`).join("; ");
      if (body !== undefined) headers["Content-Type"] = "application/x-www-form-urlencoded";
      if (init.ajax) headers["X-Requested-With"] = "XMLHttpRequest";
      const res = await fetch(url, { method, headers, body, redirect: "manual", signal: AbortSignal.timeout(25_000) });
      this.keep(res);
      const loc = res.headers.get("location");
      if (res.status >= 300 && res.status < 400 && loc) {
        await res.body?.cancel();
        url = new URL(loc, url).toString(); method = "GET"; body = undefined;
        continue;
      }
      const html = await res.text();
      if ((res.status === 403 || res.status === 503 || res.status === 429) && (res.headers.get("cf-ray") || /cf-chl|challenge-platform|Just a moment/i.test(html))) {
        throw new StopRun("blocked", `TenderDetail's firewall (Cloudflare) refused the request (HTTP ${res.status})`);
      }
      if (res.status >= 500) throw new StopRun("error", `TenderDetail answered HTTP ${res.status}`);
      return { status: res.status, html, url };
    }
    throw new StopRun("error", "Too many redirects from TenderDetail");
  }
}

async function signIn(s: Session) {
  const sec = await rpc("svc_td_secrets") as { login_id: string | null; password: string | null };
  if (!sec?.login_id || !sec?.password) {
    throw new StopRun("login_failed", "Save the TenderDetail Login ID and password in Setup > Connections & keys");
  }
  const page = await s.req("/Account/LogOn");
  const token = antiForgery(page.html);
  if (!token) throw new StopRun("parser_error", "The TenderDetail sign-in page has changed (no security token found)");
  await s.req("/Account/Logon", { method: "POST", form: { LoginID: sec.login_id, Password: sec.password, __RequestVerificationToken: token } });
  const dash = await s.req("/RegisterUser/Dashboard");
  if (!isSignedIn(dash.html)) {
    throw new StopRun("login_failed", "TenderDetail did not accept the Login ID / password. Update TenderDetail credentials in the vault (Setup > Connections & keys).");
  }
  return dash.html;
}

// deno-lint-ignore no-explicit-any
async function sendPush(push: any) {
  if (!push?.vapid_keys || !push?.subs?.length) return 0;
  let sent = 0;
  try {
    const vapidKeys = await webpush.importVapidKeys(JSON.parse(push.vapid_keys), { extractable: false });
    const server = await webpush.ApplicationServer.new({ contactInformation: "mailto:info@weoneaviation.in", vapidKeys });
    const msg = JSON.stringify({ title: push.title, body: push.body, url: push.url, tag: push.tag });
    for (const sub of push.subs) {
      try { await server.subscribe({ endpoint: sub.endpoint, keys: sub.keys }).pushTextMessage(msg, { ttl: 6 * 3600, urgency: webpush.Urgency.Normal }); sent++; }
      catch { /* one phone failing must not stop the others */ }
    }
  } catch (e) { console.error("tenders push", String(e).slice(0, 200)); }
  return sent;
}

async function run(kind: "auto" | "manual", by: string | null) {
  const t0 = Date.now();
  const begin = await rpc("svc_td_run_begin", { p_kind: kind, p_by: by }) as { run_id?: number; kind?: string; skip?: boolean; reason?: string };
  if (begin?.skip || !begin?.run_id) return { skipped: true, reason: begin?.reason };
  const runId = begin.run_id;
  const s = new Session(t0 + DEADLINE_MS);
  let status = "ok", error: string | null = null, notices = 0;
  try {
    const dashHtml = await signIn(s);
    const queries = parseDashboard(dashHtml);
    if (!queries.length) throw new StopRun("parser_error", "Could not read the saved queries on the TenderDetail dashboard (layout may have changed)");
    await rpc("svc_td_queries_save", { p_queries: queries });

    // 1) every Live list page
    const rows: (TdRow & { query: number; page: number })[] = [];
    const totals: Record<string, number> = {};
    let pagesRead = 0;
    for (const q of queries) {
      let page = 1, pages = 1;
      do {
        if (pagesRead >= MAX_PAGES) throw new StopRun("partial", `Stopped after ${MAX_PAGES} list pages`);
        const r = await s.req(`/registeruser/indiatenders/${q.id}/2/${page}`);
        if (isLoginPage(r.html)) throw new StopRun("login_failed", "TenderDetail signed the session out while reading the lists");
        const p = parseList(r.html);
        pagesRead++;
        if (page === 1) { pages = Math.max(1, p.pages); totals[String(q.id)] = p.total; }
        for (const row of p.rows) rows.push({ ...row, query: q.id, page });
        page++;
        if (page <= pages) await sleep(800);
      } while (page <= pages);
      await sleep(800);
    }
    const saved = await rpc("svc_td_lists_save", { p_run: runId, p_rows: rows, p_totals: totals }) as { guard?: boolean; pending?: number[] };
    if (saved?.guard) return { run_id: runId, status: "parser_error" };

    // 2) notices for tenders still missing one, page by page (a notice must follow its own list page)
    const pending = new Set((saved?.pending ?? []).map(Number));
    const byPage = new Map<string, (TdRow & { query: number; page: number })[]>();
    for (const r of rows) {
      if (!pending.has(r.tdr)) continue;
      pending.delete(r.tdr);                                      // a tender listed in two queries is fetched once
      const k = `${r.query}/${r.page}`;
      if (!byPage.has(k)) byPage.set(k, []);
      byPage.get(k)!.push(r);
    }
    outer:
    for (const [k, list] of byPage) {
      const [query, page] = k.split("/").map(Number);
      const lp = await s.req(`/registeruser/indiatenders/${query}/2/${page}`);
      if (isLoginPage(lp.html)) throw new StopRun("partial", "TenderDetail signed the session out; the rest continues in the next run");
      const total = parseList(lp.html).total || totals[String(query)] || 0;
      for (const r of list) {
        if (notices >= MAX_NOTICES) break outer;            // the rest come in the next run; the lists are complete, so this is "ok"
        await pause();
        try {
          const n = await s.req("/RegisterUser/IndianTenderNotice", { method: "POST", ajax: true,
            form: { RowNumber: String(r.rownumber), Total: String(total), QueryId: String(query), IsFavouriteList: "false", IsAdvanceSearchNotice: "" } });
          if (isLoginPage(n.html)) throw new StopRun("partial", "TenderDetail signed the session out; the rest continues in the next run");
          const d = parseNotice(n.html);
          if (d && d.tdr === r.tdr) { await rpc("svc_td_detail_save", { p_tdr: r.tdr, p_d: d }); notices++; }
          else await rpc("svc_td_detail_fail", { p_tdr: r.tdr, p_error: d ? `Row moved (got ${d.tdr}); tried again next run` : "Notice could not be read" });
        } catch (e) {
          if (e instanceof StopRun) throw e;
          await rpc("svc_td_detail_fail", { p_tdr: r.tdr, p_error: String((e as Error).message ?? e).slice(0, 200) });
        }
      }
    }
  } catch (e) {
    if (e instanceof StopRun) { status = e.status; error = e.message; }
    else { status = "error"; error = String((e as Error)?.message ?? e).slice(0, 300); console.error("tenderdetail-sync", error); }
  }
  const fin = await rpc("svc_td_run_finish", { p_run: runId, p_status: status, p_stats: { details: notices }, p_error: error }) as { status: string; push: unknown };
  const pushed = fin?.push ? await sendPush(fin.push) : 0;
  return { run_id: runId, status: fin?.status ?? status, notices, pushed, seconds: Math.round((Date.now() - t0) / 1000) };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method === "GET") return json(req, 200, { build: BUILD });
  if (req.method !== "POST") return json(req, 405, { detail: "POST only" });
  try {
    const b = await req.json().catch(() => ({})) as { action?: string; wait?: boolean };
    let kind: "auto" | "manual";
    let by: string | null = null;
    const cron = await cronOk(req);
    if (cron) {
      kind = b.action === "manual" ? "manual" : "auto";
    } else if (b.action === "refresh") {
      const a = await asUser(req, "api_td_refresh_claim") as { ok: boolean; employee_id: string | null };
      kind = "manual"; by = a?.employee_id ?? null;
    } else {
      throw new HttpError(401, "Sign in to refresh Tenders");
    }
    const job = run(kind, by).catch((e) => { console.error("tenderdetail-sync", String(e).slice(0, 300)); return { error: true }; });
    if (cron && b.wait) return json(req, 200, { build: BUILD, ...(await job) });     // tests / manual checks with the cron token
    // deno-lint-ignore no-explicit-any
    (globalThis as any).EdgeRuntime?.waitUntil?.(job);
    return json(req, 202, { build: BUILD, started: true });
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    return json(req, status, { detail: status === 500 ? "Something went wrong" : (e as Error).message });
  }
});
