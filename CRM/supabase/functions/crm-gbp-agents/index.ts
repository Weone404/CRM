// CRM > Business Profile brain: the agents that need the internet (migration 183). Called by crm_private.gbp_orchestrate with the
// cron token, only for agents that are switched on and due. POST {jobs: ["competitor" | "research" | "content"]}.
//   competitor  Google Places API (New) Text Search, a few queries a week, only the fields needed (stays inside the free monthly cap)
//   research    reads Google's official policy and API pages, stores a fingerprint, flags any change
//   content     writes post DRAFTS for searches the profile does not cover (Groq). Nothing is published.
// Deploy: --no-verify-jwt (it checks the cron token or an Admin itself).
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { asUser, cors, cronOk, json, HttpError, rpc } from "../_shared/ads_deno.ts";

type Work = {
  on: Record<string, boolean>; config: Record<string, Record<string, unknown>>;
  places_key: string | null; groq_key: string | null;
  pages: { url: string; title: string; hash: string | null }[];
  profile: { id: string; title: string; category: string; address: string; website: string; description: string } | null;
  gaps: { keyword: string; impressions: number | null; location_id: string }[];
};

async function sha(text: string) {
  const b = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return [...b].map((x) => x.toString(16).padStart(2, "0")).join("");
}
// The readable text of a page, without scripts, markup, numbers (dates, counters) and extra spaces, so only real wording changes count.
function readable(html: string) {
  return html.replace(/<script[\s\S]*?<\/script>/gi, " ").replace(/<style[\s\S]*?<\/style>/gi, " ").replace(/<[^>]+>/g, " ")
    .replace(/&[a-z#0-9]+;/gi, " ").replace(/[0-9]+/g, " ").replace(/\s+/g, " ").trim();
}

async function competitor(w: Work) {
  if (!w.places_key) return { status: "skipped", detail: "No Places API key yet (Business Profile > Setup)." };
  const cfg = w.config.competitor ?? {};
  const queries = (Array.isArray(cfg.queries) ? cfg.queries : []).filter((q): q is string => typeof q === "string").slice(0, 4);
  const size = Math.min(20, Math.max(5, Number(cfg.max_results) || 10));
  let saved = 0;
  for (const q of queries) {
    const res = await fetch("https://places.googleapis.com/v1/places:searchText", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Goog-Api-Key": w.places_key,
        "X-Goog-FieldMask": "places.id,places.displayName,places.formattedAddress,places.rating,places.userRatingCount,places.primaryType,places.websiteUri,places.googleMapsUri" },
      body: JSON.stringify({ textQuery: q, pageSize: size, languageCode: "en", regionCode: "IN" }),
    });
    const out = await res.json().catch(() => ({}));
    if (!res.ok) return { status: "error", detail: `Places API ${res.status}: ${String(out?.error?.message ?? "").slice(0, 200)}` };
    // deno-lint-ignore no-explicit-any
    const rows = (out.places ?? []).map((p: any) => ({ id: p.id, name: p.displayName?.text, address: p.formattedAddress, rating: p.rating ?? null,
      reviews: p.userRatingCount ?? null, type: p.primaryType ?? null, website: p.websiteUri ?? null, maps: p.googleMapsUri ?? null }));
    saved += Number(await rpc("svc_gbp_competitors_save", { p_query: q, p_rows: rows })) || 0;
  }
  return { status: "ok", detail: `${queries.length} search(es), ${saved} rival record(s) updated` };
}

async function research(w: Work) {
  let changed = 0, failed = 0;
  for (const p of w.pages) {
    try {
      const res = await fetch(p.url, { headers: { "Accept-Language": "en", "User-Agent": "Mozilla/5.0 (CRM policy watcher)" } });
      if (!res.ok) { failed++; await rpc("svc_gbp_research_save", { p_url: p.url, p_hash: null, p_size: null, p_status: `HTTP ${res.status}` }); continue; }
      const text = readable(await res.text());
      if (text.length < 500) { failed++; await rpc("svc_gbp_research_save", { p_url: p.url, p_hash: null, p_size: text.length, p_status: "too short to compare" }); continue; }
      if (await rpc("svc_gbp_research_save", { p_url: p.url, p_hash: await sha(text), p_size: text.length, p_status: "ok" })) changed++;
    } catch (e) { failed++; console.error("research", p.url, String(e).slice(0, 120)); }
  }
  return { status: failed && failed === w.pages.length ? "error" : "ok", detail: `${w.pages.length - failed} page(s) read, ${changed} changed${failed ? `, ${failed} unreadable` : ""}` };
}

const RULES = `Write one Google Business Profile "Update" post for a pilot-training institute in Delhi.
Rules (Google's posts policy and our own):
- 400 to 700 characters, plain Indian English, warm and specific, first person plural ("we").
- Use the search phrase naturally once; do not stuff keywords.
- Only facts given below. No prices, fees, results, rankings, guarantees, "best", "No.1", or job promises.
- No phone numbers, no links, no hashtags, no emojis.
- End with one gentle next step that fits a button (e.g. ask us about it, visit the academy).
Return JSON: {"text": "...", "cta": "LEARN_MORE" or "CALL"}.`;

async function content(w: Work) {
  if (!w.groq_key) return { status: "skipped", detail: "No Groq key in the CRM." };
  if (!w.profile) return { status: "skipped", detail: "No linked profile." };
  const n = Math.min(5, Math.max(1, Number(w.config.content?.drafts_per_week) || 2));
  let made = 0;
  for (const g of w.gaps.slice(0, n)) {
    const facts = `Business: ${w.profile.title}. Category: ${w.profile.category}. Area: ${w.profile.address}. What the profile says: ${(w.profile.description ?? "").slice(0, 700)}`;
    const res = await fetch("https://api.groq.com/openai/v1/chat/completions", {
      method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${w.groq_key}` },
      body: JSON.stringify({ model: "llama-3.3-70b-versatile", temperature: 0.5, max_tokens: 500, response_format: { type: "json_object" },
        messages: [{ role: "system", content: RULES }, { role: "user", content: `${facts}\nSearch phrase people used: "${g.keyword}".` }] }),
    });
    const out = await res.json().catch(() => ({}));
    if (!res.ok) return { status: "error", detail: `Groq ${res.status}: ${String(out?.error?.message ?? "").slice(0, 160)}` };
    let d: { text?: string; cta?: string } = {};
    try { d = JSON.parse(out.choices?.[0]?.message?.content ?? "{}"); } catch { /* ignored */ }
    const text = String(d.text ?? "").trim().slice(0, 1500);
    if (text.length < 80) continue;
    await rpc("svc_gbp_post_draft", { p_location: g.location_id, p_keyword: g.keyword, p_text: text, p_cta: d.cta === "CALL" ? "CALL" : "LEARN_MORE", p_model: "groq/llama-3.3-70b-versatile" });
    made++;
  }
  return { status: "ok", detail: `${made} draft(s) written` };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, 405, { detail: "POST only" });
  try {
    if (!(await cronOk(req))) {
      const a = await asUser(req, "api_gbp_access") as { is_admin: boolean };
      if (!a?.is_admin) throw new HttpError(403, "Only Admin can run the agents");
    }
    // deno-lint-ignore no-explicit-any
    let body: any = {};
    try { body = await req.json(); } catch { /* empty */ }
    const jobs = ["competitor", "research", "content"].filter((j) => (Array.isArray(body?.jobs) ? body.jobs : []).includes(j));
    const w = await rpc("svc_gbp_agents_work") as Work;
    const results: Record<string, { status: string; detail: string }> = {};
    for (const j of jobs) {
      if (!w.on?.[j]) { results[j] = { status: "skipped", detail: "Switched off" }; continue; }
      try { results[j] = j === "competitor" ? await competitor(w) : j === "research" ? await research(w) : await content(w); }
      catch (e) { results[j] = { status: "error", detail: String((e as Error).message ?? e).slice(0, 200) }; }
      await rpc("svc_gbp_agent_mark", { p_key: j, p_status: results[j].status, p_summary: results[j].detail });
    }
    return json(req, 200, { results });
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    if (status === 500) console.error("crm-gbp-agents", String(e).slice(0, 300));
    return json(req, status, { detail: status === 500 ? "Something went wrong" : (e as Error).message });
  }
});
