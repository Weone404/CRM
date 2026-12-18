// CRM > Business Profile brain: the agents that need the internet (migration 183). Called by crm_private.gbp_orchestrate with the
// cron token, only for agents that are switched on and due. POST {jobs: ["competitor" | "research" | "content"]}.
//   competitor  Google Places API (New) Text Search, a few queries a week, only the fields needed (stays inside the free monthly cap)
//   research    reads Google's official policy and API pages, stores a fingerprint, flags any change
//   content     writes post DRAFTS for searches the profile does not cover (Groq). Nothing is published.
//   editor      safe profile edits applied on Google (migration 188); "editor_check" = the same, checked by Google but not applied
//   undo        {action}: puts an applied edit back (Admin)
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

// llama-3.3-70b-versatile was retired by Groq (404); gpt-oss-120b is the model the rest of the CRM uses.
const GROQ_MODEL = "openai/gpt-oss-120b";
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
      body: JSON.stringify({ model: GROQ_MODEL, temperature: 0.5, max_tokens: 3000, reasoning_effort: "low", response_format: { type: "json_object" },
        messages: [{ role: "system", content: RULES }, { role: "user", content: `${facts}\nSearch phrase people used: "${g.keyword}".` }] }),
    });
    const out = await res.json().catch(() => ({}));
    if (!res.ok) return { status: "error", detail: `Groq ${res.status}: ${String(out?.error?.message ?? "").slice(0, 160)}` };
    let d: { text?: string; cta?: string } = {};
    try { d = JSON.parse(out.choices?.[0]?.message?.content ?? "{}"); } catch { /* ignored */ }
    const text = String(d.text ?? "").trim().slice(0, 1500);
    if (text.length < 80) continue;
    await rpc("svc_gbp_post_draft", { p_location: g.location_id, p_keyword: g.keyword, p_text: text, p_cta: d.cta === "CALL" ? "CALL" : "LEARN_MORE", p_model: `groq/${GROQ_MODEL}` });
    made++;
  }
  return { status: "ok", detail: `${made} draft(s) written` };
}


// ---------------------------------------------------------------- Profile editor (migration 188)
// Safe edits only: description, removing additional categories that are not this business, opening hours from Business facts.
// Never name, address, phone or primary category. Every applied edit records the value before (one-tap undo).
const BI = "https://mybusinessbusinessinformation.googleapis.com/v1";
const DAYS = ["MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"];
const SHORT: Record<string, number> = { mon: 0, tue: 1, wed: 2, thu: 3, fri: 4, sat: 5, sun: 6 };
type EditorWork = { on: boolean; config: Record<string, unknown>; groq_key: string | null; facts: Record<string, string>; facts_all: { label: string; value: string }[];
  locations: { id: string; name: string; connection_id: string; title: string; category: string; gaps: string[]; recent: Record<string, string> }[] };

// An access token for the Google login that manages the profile (refresh token from Vault, never leaves this function).
async function tokenFor(connection: string) {
  const w = await rpc("svc_gbp_work", { p_connection: connection }) as { client_id: string | null; client_secret: string | null; connections: { refresh_token: string | null }[] };
  const c = w.connections?.[0];
  if (!c?.refresh_token || !w.client_id || !w.client_secret) throw new Error("The Google login for this profile needs to sign in again");
  const res = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "refresh_token", client_id: w.client_id, client_secret: w.client_secret, refresh_token: c.refresh_token }).toString() });
  const b = await res.json().catch(() => ({}));
  if (!res.ok || !b.access_token) throw new Error(`Google sign-in failed (${String(b?.error ?? res.status)})`);
  return b.access_token as string;
}
async function gcall(token: string, method: string, url: string, body?: unknown) {
  const res = await fetch(url, { method, headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" }, body: body ? JSON.stringify(body) : undefined });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`Google ${res.status}: ${String(out?.error?.message ?? "").slice(0, 200)}`);
  return out;
}

// "Mon-Sat 10:00-18:00; Sun closed" (also 10am-6pm, 24h / open 24 hours) -> one entry per day, or null if it can't be read.
function toMin(t: string): number | null {
  const m = t.trim().toLowerCase().match(/^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/);
  if (!m) return null;
  let h = Number(m[1]); const mi = Number(m[2] ?? 0);
  if (m[3] === "pm" && h < 12) h += 12; if (m[3] === "am" && h === 12) h = 0;
  return h > 24 || mi > 59 ? null : h * 60 + mi;
}
// Days the text does not mention come back as undefined (the editor keeps Google's current hours for them).
export function parseHours(text: string): (string | null | undefined)[] | null {
  const out: (string | null | undefined)[] = Array(7).fill(undefined);
  // Split on ";" / new lines, and on "," that follows a time, "closed" or "24 hours" (so "Mon, Tue 10-6" stays one part).
  const segs = text.split(/[;\n]+/).flatMap((x) => x.split(/(?<=(?:\d|closed|hours|24h))\s*,\s*/i));
  for (const seg of segs.map((x) => x.trim()).filter(Boolean)) {
    const m = seg.toLowerCase().match(/^([a-z,\s-]+?)\s+(closed|24\s*h(?:ours)?|open 24 hours|[\d:apm\s]+-[\d:apm\s]+)$/);
    if (!m) return null;
    const days: number[] = [];
    for (const part of m[1].split(",").map((x) => x.trim()).filter(Boolean)) {
      const r = part.split("-").map((x) => SHORT[x.trim().slice(0, 3)]);
      if (r.some((x) => x === undefined)) return null;
      if (r.length === 1) days.push(r[0]); else { for (let d = r[0]; ; d = (d + 1) % 7) { days.push(d); if (d === r[1]) break; } }
    }
    let v: string | null;
    if (m[2] === "closed") v = null;
    else if (/24/.test(m[2])) v = "00:00-24:00";
    else {
      const [a, b] = m[2].split("-").map(toMin);
      if (a == null || b == null || b <= a) return null;
      const f = (x: number) => `${String(Math.floor(x / 60)).padStart(2, "0")}:${String(x % 60).padStart(2, "0")}`;
      v = `${f(a)}-${f(b)}`;
    }
    for (const d of days) out[d] = v;
  }
  return out.every((x) => x === undefined) ? null : out;
}
// deno-lint-ignore no-explicit-any
function liveHours(rh: any): (string | null)[] {
  const out: (string | null)[] = Array(7).fill(null);
  const f = (t: { hours?: number; minutes?: number } | undefined) => `${String(t?.hours ?? 0).padStart(2, "0")}:${String(t?.minutes ?? 0).padStart(2, "0")}`;
  for (const p of rh?.periods ?? []) { const d = DAYS.indexOf(p.openDay); if (d >= 0) out[d] = `${f(p.openTime)}-${p.closeTime?.hours === 24 ? "24:00" : f(p.closeTime)}`; }
  return out;
}
function periods(h: (string | null | undefined)[]) {
  return h.flatMap((v, d) => {
    if (!v) return [];
    const [o, c] = v.split("-"); const [oh, om] = o.split(":").map(Number); const [ch, cm] = c.split(":").map(Number);
    return [{ openDay: DAYS[d], openTime: { hours: oh, minutes: om }, closeDay: DAYS[d], closeTime: ch === 24 ? { hours: 24 } : { hours: ch, minutes: cm } }];
  });
}
// The same rules as crm_private.gbp_policy('edit_description').
function descriptionOk(t: string) {
  const x = t.toLowerCase();
  return t.length >= 250 && t.length <= 750 && !/(\+?91[\s-]?)?[6-9][0-9]{4}[\s-]?[0-9]{5}/.test(x) && !/(https?:\/\/|www\.)/.test(x)
    && !/(guarantee|100\s?%|assured job|job guarantee|best in (india|delhi)|number\s?1|no\.?\s?1|#1)/.test(x) && !/(₹|rs\.?\s?[0-9]|inr|discount|offer|% off|sale)/.test(x);
}
async function groqJson(key: string, system: string, user: string) {
  const res = await fetch("https://api.groq.com/openai/v1/chat/completions", { method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
    body: JSON.stringify({ model: GROQ_MODEL, temperature: 0.2, max_tokens: 3000, reasoning_effort: "low", response_format: { type: "json_object" },
      messages: [{ role: "system", content: system }, { role: "user", content: user }] }) });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`Groq ${res.status}`);
  try { return JSON.parse(out.choices?.[0]?.message?.content ?? "{}"); } catch { return {}; }
}

async function editor(dry: boolean) {
  const w = await rpc("svc_gbp_editor_work") as EditorWork;
  if (!w.on && !dry) return { status: "skipped", detail: "Switched off" };
  const auto = w.config?.auto !== false && !dry;
  const gap = Number(w.config?.edit_gap_days) || 14;
  const recentOk = (r: Record<string, string>, k: string) => !r[k] || Date.now() - new Date(r[k]).getTime() > gap * 86400000;
  const done: string[] = [];
  for (const L of w.locations) {
    const token = await tokenFor(L.connection_id);
    const url = `${BI}/${L.name}`;
    const live = await gcall(token, "GET", `${url}?readMask=name,title,categories,profile,regularHours`);
    const apply = async (kind: string, mask: string, body: unknown, before: unknown, after: unknown, title: string, detail: string) => {
      await gcall(token, "PATCH", `${url}?updateMask=${mask}${auto ? "" : "&validateOnly=true"}`, body);
      if (dry) { done.push(`${title} (checked by Google, not applied): ${detail.slice(0, 300)}`); return; }
      await rpc("svc_gbp_edit_record", { p_location: L.id, p_kind: kind, p_title: title, p_detail: detail,
        p_payload: { mask, before, after, location_name: L.name, ...(kind === "edit_description" ? { text: (after as string) } : {}) },
        p_applied: auto, p_result: auto ? "Applied on Google" : "Checked by Google (not applied: dry run)" });
      done.push(`${title}${auto ? "" : " (waiting for approval)"}`);
    };
    // 1. Opening hours from Business facts.
    const want = w.facts.opening_hours ? parseHours(w.facts.opening_hours) : null;
    if (want && recentOk(L.recent, "edit_hours")) {
      const have = liveHours(live.regularHours);
      const full = want.map((v, i) => (v === undefined ? have[i] : v));
      if (full.some((v, i) => v !== have[i])) {
        await apply("edit_hours", "regularHours", { regularHours: { periods: periods(full) } }, { regularHours: live.regularHours ?? null }, { regularHours: { periods: periods(full) } },
          "Opening hours set from Business facts", `Before: ${have.map((v, i) => `${DAYS[i].slice(0, 3)} ${v ?? "closed"}`).join(", ")}. Now: ${w.facts.opening_hours}.`);
      }
    }
    if (!w.groq_key) continue;
    const facts = w.facts_all.map((f) => `${f.label}: ${f.value}`).join("\n");
    const desc = String(live.profile?.description ?? "");
    // 2. Additional categories that are not this business (never the primary one; keep at least 2).
    const extra = (live.categories?.additionalCategories ?? []) as { name: string; displayName: string }[];
    if (extra.length > 2 && recentOk(L.recent, "edit_categories")) {
      const j = await groqJson(w.groq_key, `You check Google Business Profile categories for accuracy. Google's rule: use as few categories as possible, each must describe what the business IS, never a keyword.
Return JSON {"remove": ["exact displayName", ...], "why": "..."} listing ONLY additional categories that are clearly a different kind of business (for example a flight-training institute listed as an "Airline"). Remove at most 2. If unsure, keep it.`,
        `Business: ${live.title}. Primary category: ${live.categories?.primaryCategory?.displayName}. Description: ${desc}\nOwner facts:\n${facts}\nAdditional categories: ${extra.map((c) => c.displayName).join(", ")}`);
      const remove = (Array.isArray(j.remove) ? j.remove : []).filter((x: unknown) => typeof x === "string" && extra.some((c) => c.displayName === x)).slice(0, 2) as string[];
      const keep = extra.filter((c) => !remove.includes(c.displayName));
      if (remove.length && keep.length >= 2) {
        const body = { categories: { primaryCategory: { name: live.categories.primaryCategory.name }, additionalCategories: keep.map((c) => ({ name: c.name })) } };
        await apply("edit_categories", "categories", body, { categories: { primaryCategory: { name: live.categories.primaryCategory.name }, additionalCategories: extra.map((c) => ({ name: c.name })) } }, body,
          `Removed categor${remove.length > 1 ? "ies" : "y"}: ${remove.join(", ")}`, String(j.why ?? "").slice(0, 400));
      }
    }
    // 3. Description: only when it is short or real searches are not covered; facts from the current description and the owner only.
    if ((desc.length < 250 || L.gaps.length > 0) && recentOk(L.recent, "edit_description")) {
      const j = await groqJson(w.groq_key, `Rewrite a Google Business Profile description. Rules (Google's guidelines): 600-750 characters, plain Indian English, what the business is, for whom and where.
Only facts from the current description and the owner facts; never invent courses, results, numbers or awards. No links, no phone numbers, no prices, offers, "best", "No.1" or guarantees. No keyword lists: mention each searched phrase naturally, only if the business really offers it.
Return JSON {"text": "..."}.`,
        `Business: ${live.title}\nCurrent description: ${desc}\nOwner facts:\n${facts}\nSearches people used that the profile does not mention yet: ${L.gaps.join("; ") || "none"}`);
      const text = String(j.text ?? "").trim();
      if (text && text !== desc && descriptionOk(text)) {
        await apply("edit_description", "profile.description", { profile: { description: text } }, { profile: { description: desc } }, text,
          "Description updated", `Covers: ${L.gaps.join(", ") || "a fuller description"}. Before: ${desc.slice(0, 300)}${desc.length > 300 ? "…" : ""}`);
      }
    }
  }
  return { status: "ok", detail: done.length ? done.join("; ") : "Nothing to change" };
}

async function undo(id: number) {
  const a = await rpc("svc_gbp_edit_get", { p_id: id }) as { kind: string; status: string; payload: { mask: string; before: unknown; undone_at?: string }; location_name: string; connection_id: string; location_id: string } | null;
  if (!a || !a.kind?.startsWith("edit_") || a.status !== "done" || a.payload?.undone_at) throw new HttpError(422, "Only an applied edit can be undone, once");
  const token = await tokenFor(a.connection_id);
  await gcall(token, "PATCH", `${BI}/${a.location_name}?updateMask=${a.payload.mask}`, a.payload.before);
  await rpc("svc_gbp_edit_undone", { p_id: id, p_result: new Date().toISOString().slice(0, 16).replace("T", " ") });
  return { status: "ok", detail: "Put back as it was" };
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
    if (Array.isArray(body?.jobs) && body.jobs.includes("undo")) return json(req, 200, { results: { undo: await undo(Number(body.action)) } });
    if (Array.isArray(body?.jobs) && body.jobs.includes("editor_check")) return json(req, 200, { results: { editor_check: await editor(true) } });
    const jobs = ["competitor", "research", "content", "editor"].filter((j) => (Array.isArray(body?.jobs) ? body.jobs : []).includes(j));
    const w = await rpc("svc_gbp_agents_work") as Work;
    const results: Record<string, { status: string; detail: string }> = {};
    for (const j of jobs) {
      if (!w.on?.[j]) { results[j] = { status: "skipped", detail: "Switched off" }; continue; }
      try { results[j] = j === "competitor" ? await competitor(w) : j === "research" ? await research(w) : j === "editor" ? await editor(false) : await content(w); }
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
