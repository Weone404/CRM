// crm-blog-publisher: runs every 15 minutes (pg_cron, migration 176).
//   1. svc_blog_tick: timed reviews past their deadline are approved by the timer; due scheduled posts go live
//      (copied to blog_published, which the websites read through the blog_public view).
//   2. For each post that went live: ask its website to refresh the page (if the site has a refresh endpoint),
//      wait until the page answers 200, then tell IndexNow (only if the site serves the IndexNow key file).
//   3. Notify approvers of posts waiting for approval (phone push + email; reminders on day 2 and 5 for manual approval).
// Everything it does is written to the website's agent log (web_run, agent 'publisher').
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import * as webpush from "jsr:@negrel/webpush@0.5.0";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { smtpSend, type SmtpConfig } from "../_shared/smtp.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const CRM = "https://crm.weoneaviation.in";

async function rpc<T = unknown>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await admin.rpc(fn, args);
  if (error) throw new Error(`${fn}: ${error.message}`);
  return data as T;
}
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

type Live = { post_id: string; site_id: string; slug: string; lang: string };
type Tick = { live: Live[]; sites: Record<string, { name: string; url: string; revalidate_url: string | null; blog_path?: string }>; revalidate_secret: string; indexnow_key: string };

// English /<blog_path>/<slug>, Hindi /hi/<blog_path>/<slug> (blog_path is per site: /insights, /guides, /blog).
function pageUrl(site: string, slug: string, lang: string, blogPath = "/blog") {
  return new URL(`${lang === "hi" ? "/hi" : ""}${blogPath}/${slug}`, site).toString();
}

async function check(url: string, tries = 4) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(url, { method: "GET", redirect: "follow", headers: { "user-agent": "WeOneCRM-Publisher/1.0" }, signal: AbortSignal.timeout(15000) });
      await r.body?.cancel();
      if (r.status === 200) return 200;
      if (i === tries - 1) return r.status;
    } catch { if (i === tries - 1) return 0; }
    await sleep(8000);
  }
  return 0;
}

async function publishSite(tick: Tick, siteId: string, posts: Live[]) {
  const site = tick.sites[siteId];
  const steps: string[] = [];
  const urls = posts.map((p) => pageUrl(site.url, p.slug, p.lang, site.blog_path));
  if (site.revalidate_url) {
    try {
      const r = await fetch(site.revalidate_url, { method: "POST", headers: { "content-type": "application/json", "x-revalidate-secret": tick.revalidate_secret },
        body: JSON.stringify({ paths: urls.map((u) => new URL(u).pathname).concat([site.blog_path || "/blog", "/sitemap.xml"], posts.some((p) => p.lang === "hi") ? [`/hi${site.blog_path || "/blog"}`] : []) }), signal: AbortSignal.timeout(20000) });
      steps.push(`asked the website to refresh (${r.status})`);
    } catch (e) { steps.push(`website refresh failed: ${e instanceof Error ? e.message : e}`); }
  } else steps.push("no refresh endpoint set, the page appears within an hour");
  const live: string[] = [];
  for (const u of urls) { const st = await check(u); steps.push(`${new URL(u).pathname} answered ${st || "no response"}`); if (st === 200) live.push(u); }
  if (live.length) {
    const host = new URL(site.url).hostname;
    const keyLocation = `https://${host}/${tick.indexnow_key}.txt`;
    if (await check(keyLocation, 1) === 200) {
      try {
        const r = await fetch("https://api.indexnow.org/indexnow", { method: "POST", headers: { "content-type": "application/json; charset=utf-8" },
          body: JSON.stringify({ host, key: tick.indexnow_key, keyLocation, urlList: live }), signal: AbortSignal.timeout(15000) });
        steps.push(`IndexNow ${r.status}`);
      } catch (e) { steps.push(`IndexNow failed: ${e instanceof Error ? e.message : e}`); }
    } else steps.push("IndexNow skipped: the website does not serve the key file yet");
  }
  await admin.from("web_run").insert({ job: "agent", agent: "publisher", site_id: siteId, status: live.length === urls.length ? "ok" : "error",
    started_at: new Date().toISOString(), finished_at: new Date().toISOString(),
    summary: `Published ${posts.length} post${posts.length > 1 ? "s" : ""}: ${posts.map((p) => p.slug).join(", ")}`, detail: steps.join("; "), details: { steps, urls } });
}

type Sub = { id: number; employee_id: string; endpoint: string; keys: { p256dh: string; auth: string } };
type Item = { id: string; site_id: string; site: string; title: string; lang: string; review_deadline: string | null; reminder: boolean; to: string[]; emails: string[] };
let server: webpush.ApplicationServer | null = null;

async function notify() {
  const c = await rpc<{ items: Item[]; subs: Sub[] }>("svc_blog_notify_claim", { p_token: TOKEN });
  if (!c.items.length) return { notified: 0 };
  const cfg = await rpc<{ smtp: { host: string; port: number; username: string; from_name?: string; enabled: boolean } | null; smtp_password: string | null;
    smtp_ready: boolean; vapid_keys: string | null }>("svc_amz_notify_config");
  let pushed = 0, emailed = 0;
  if (c.subs.length && cfg.vapid_keys) {
    if (!server) server = await webpush.ApplicationServer.new({ contactInformation: "mailto:info@weoneaviation.in",
      vapidKeys: await webpush.importVapidKeys(JSON.parse(cfg.vapid_keys), { extractable: false }) });
    for (const it of c.items) {
      const when = it.review_deadline ? ` Publishes automatically at ${new Date(it.review_deadline).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", hour: "numeric", minute: "2-digit", day: "numeric", month: "short" })} if nobody acts.` : "";
      const msg = { title: `${it.reminder ? "Reminder: " : ""}Blog post to approve · ${it.site}`, body: `${it.title}${it.lang === "hi" ? " (Hindi)" : ""}.${when}`,
        tag: `blog-${it.id}`, url: `/#/website/blogs?site=${it.site_id}` };
      for (const s of c.subs.filter((x) => it.to.includes(x.employee_id))) {
        try { await server.subscribe({ endpoint: s.endpoint, keys: s.keys }).pushTextMessage(JSON.stringify(msg), { ttl: 12 * 3600, urgency: webpush.Urgency.High }); pushed++; }
        catch (e) { console.error("blog push", e instanceof Error ? e.message : String(e)); }
      }
    }
  }
  if (cfg.smtp_ready && cfg.smtp && cfg.smtp_password) {
    const smtp: SmtpConfig = { host: cfg.smtp.host, port: cfg.smtp.port, username: cfg.smtp.username, password: cfg.smtp_password, fromName: cfg.smtp.from_name };
    for (const it of c.items) {
      if (!it.emails.length) continue;
      const deadline = it.review_deadline ? `\n\nIf nobody approves or sends it back, it publishes automatically at ${new Date(it.review_deadline).toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })} IST.` : "\n\nIt will not publish until someone approves it.";
      try {
        const text = `A new blog post is waiting for approval on ${it.site}:\n\n${it.title}${it.lang === "hi" ? " (Hindi)" : ""}${deadline}\n\nOpen it: ${CRM}/#/website/blogs?site=${it.site_id}`;
        const html = text.replace(/[&<>"]/g, (ch) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[ch]!)).replace(/\n/g, "<br>");
        await smtpSend(smtp, { to: it.emails, subject: `${it.reminder ? "Reminder: " : ""}Approve a blog post for ${it.site}`, text, html });
        emailed++;
      } catch (e) { console.error("blog email", e instanceof Error ? e.message : String(e)); }
    }
  }
  return { notified: c.items.length, pushed, emailed };
}

let TOKEN = "";
Deno.serve(async (req) => {
  TOKEN = req.headers.get("x-cron-token") ?? "";
  if (req.method !== "POST" || TOKEN.length < 32) return new Response(JSON.stringify({ detail: "Not allowed" }), { status: 401, headers: { "content-type": "application/json" } });
  try {
    const tick = await rpc<Tick>("svc_blog_tick", { p_token: TOKEN });
    const bySite = new Map<string, Live[]>();
    for (const p of tick.live) bySite.set(p.site_id, [...(bySite.get(p.site_id) || []), p]);
    for (const [siteId, posts] of bySite) await publishSite(tick, siteId, posts);
    const n = await notify();
    return new Response(JSON.stringify({ published: tick.live.length, ...n }), { headers: { "content-type": "application/json" } });
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    console.error("crm-blog-publisher", msg);
    return new Response(JSON.stringify({ detail: msg }), { status: /token/i.test(msg) ? 401 : 500, headers: { "content-type": "application/json" } });
  }
});
