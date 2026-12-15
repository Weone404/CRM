// Deno glue for the WhatsApp Edge Functions (wa-webhook, wa-worker, wa-admin): runs the pure logic in wa.ts against the
// database (svc_wa_* functions, migration 150) and Meta. Every rule about who may get what lives in svc_wa_claim, so
// nothing here can send past Pause all, Test mode, an opt-out, quiet hours, the daily cap or the 24-hour window.
import * as webpush from "jsr:@negrel/webpush@0.5.0";
import { admin, rpc } from "./ads_deno.ts";
import { buildMessage as buildMail, smtpSend } from "./mebaa_mail.ts";
import {
  AI_WHEN, aiParse, aiPrompt, buildMessage, decide, describe, enquiryRef, graph, mergeOut, parseExtra, parseWebhook, pushesFor, scrub, sendMessage,
  type Ctx, type FetchFn, type Inbound, type Json, type Knowledge, type OutItem, type PushEvent, type Tpl,
} from "./wa.ts";

export type Secrets = { token: string | null; app_secret: string | null; verify_token: string | null; version: string;
  phone_number_id: string | null; waba_id: string | null; app_id: string | null; brands?: string[] | null;
  display_phone?: string | null; is_coexistence?: boolean };

export const fetchFn: FetchFn = (url, init) => fetch(url, init);
// Each brand has its own number and token (WhatsApp > Accounts). No brand = the default number, as before.
const cache = new Map<string, { at: number; s: Secrets }>();
export async function secrets(fresh = false, brand?: string | null, phoneNumberId?: string | null): Promise<Secrets> {
  const key = `${brand ?? ""}|${phoneNumberId ?? ""}`;
  const hit = cache.get(key);
  if (!fresh && hit && Date.now() - hit.at < 60_000) return hit.s;
  const s = await rpc("svc_wa_secrets", { p_brand: brand ?? null, p_phone_number_id: phoneNumberId ?? null }) as Secrets;
  cache.set(key, { at: Date.now(), s });
  return s;
}
export function forgetSecrets() { cache.clear(); }

const clip = (e: unknown) => String((e as Error)?.message ?? e).replace(/\d{8,}/g, "#").slice(0, 300);
async function logError(place: string, e: unknown, ctx: Json = {}) {
  try { await rpc("svc_wa_error", { p_place: place, p_detail: clip(e), p_ctx: ctx }); } catch { /* never throws */ }
}

// ------------------------------------------------------------------ sending
// Claims and sends. ids: only these queue rows (replies right after a message came in); otherwise whatever is due.
export async function sendQueue(ids?: number[], limit = 20): Promise<{ sent: number; failed: number }> {
  const claimed = await rpc("svc_wa_claim", { p_ids: ids ?? null, p_limit: limit }) as Json[];
  let sent = 0, failed = 0;
  if (!claimed?.length) return { sent, failed };
  for (const c of claimed) {                          // one by one: replies in a chat keep their order
    const s = await secrets(false, c.brand ? String(c.brand) : null);   // the number of the chat's brand
    const item = c.item as OutItem;
    const tpl = c.template as Tpl | null;
    c.vars = { ...(c.vars ?? {}), ref: enquiryRef(c.conversation_id ? String(c.conversation_id) : null, c.brand ? String(c.brand) : null) };
    let shown: Json = { kind: item.type, body: (item as { body?: string }).body ?? null };
    try {
      if (!s.token || !s.phone_number_id) throw Object.assign(new Error("WhatsApp is not connected yet (WhatsApp > Setup)"), { noRetry: true });
      if (item.type === "template" && (!tpl?.name || tpl.status !== "approved")) {
        throw Object.assign(new Error(tpl?.name ? `Template ${tpl.name} is not approved by Meta yet` : "No template set for this message"), { noRetry: true });
      }
      const d = describe(item, tpl, c.vars ?? {});
      shown = { kind: d.kind, body: d.body, payload: d.payload, template_name: d.template_name ?? null, category: tpl?.category?.toLowerCase() ?? null };
      const r = await sendMessage(fetchFn, s.version, s.token, s.phone_number_id, buildMessage(String(c.to), item, tpl, c.vars ?? {}));
      await rpc("svc_wa_result", { p_id: c.id, p_ok: r.ok, p_wamid: r.wamid ?? null, p_error_code: r.code ?? null,
        p_error_text: r.text ?? null, p_retry: r.retry, p_sent: shown });
      // Meta refused the key itself: one alert with the fix, instead of every chat failing quietly (173).
      if (!r.ok && [10, 190, 200].includes(Number(r.code))) {
        await rpc("svc_wa_key_problem", { p_pid: s.phone_number_id ?? null, p_code: Number(r.code), p_text: r.text ?? null }).catch(() => {});
      }
      if (r.ok) sent++; else failed++;
    } catch (e) {
      failed++;
      await rpc("svc_wa_result", { p_id: c.id, p_ok: false, p_wamid: null, p_error_code: null, p_error_text: clip(e),
        p_retry: !(e as { noRetry?: boolean }).noRetry, p_sent: shown }).catch((x) => logError("send_result", x, { id: c.id }));
    }
  }
  return { sent, failed };
}

// ------------------------------------------------------------------ webhook processing
// One stored delivery: receipts first, then each message through the flow. Safe to run twice (wamid is unique).
export async function processRaw(id: number, body: unknown): Promise<{ messages: number; statuses: number }> {
  try {
    const { messages, statuses } = parseWebhook(body);
    const x = parseExtra(body);
    if (statuses.length) {
      await rpc("svc_wa_status", { p_items: statuses });
      const priced = statuses.filter((x) => x.billable !== undefined || x.price_type);
      if (priced.length) await rpc("svc_wa_pricing", { p_items: priced }).catch((e) => logError("pricing", e));
    }
    // Phone-app side first, so a chat the business already answered on the phone is not picked up by the bot.
    for (const a of x.accounts) { await rpc("svc_wa_account_event", { p: a }); forgetSecrets(); }
    for (const c of x.contacts) await rpc("svc_wa_contacts_sync", { p: c });
    if (x.echoes.length) await rpc("svc_wa_echo", { p: { items: x.echoes } });
    for (const h of x.history) await rpc("svc_wa_history", { p: h });
    for (const m of messages) await handleInbound(m);
    await rpc("svc_wa_raw_done", { p_id: id, p_error: null });
    return { messages: messages.length, statuses: statuses.length };
  } catch (e) {
    await rpc("svc_wa_raw_done", { p_id: id, p_error: clip(e) }).catch(() => {});
    throw e;
  }
}

async function handleInbound(m: Inbound) {
  const ctx = await rpc("svc_wa_inbound", { p: m }) as Json;
  if (!ctx || ctx.duplicate || ctx.skip) return;
  const conv = String(ctx.conversation_id);
  let d = decide(ctx as unknown as Ctx, m);
  // Not understood by the flow: an answer from your approved knowledge, if AI replies are on (never for fees: rules catch those first).
  // Not answerable: the flow's own fallback stays (options again, or a counsellor takes over) and the question goes on
  // the Unanswered list, so the team can teach the bot.
  if (m.kind === "text" && m.text && AI_WHEN.has(String(d.matched)) && ctx.bot_on) {
    const brand = String(ctx.conversation?.brand ?? "aviation");
    const ai = await aiReply(brand, m.text).catch((e) => { logError("ai", e); return null; });
    if (ai?.text) {
      d = { patch: { miss_count: 0 }, out: [{ type: "text", body: ai.text }], matched: "ai",
        events: [{ kind: "ai_reply", notify: false, detail: { provider: ai.provider, used: ai.used.map((k) => k.title) } }] };
      const ids = ai.used.map((k) => k.id).filter(Boolean);
      if (ids.length) await rpc("svc_wa_knowledge_used", { p_ids: ids }).catch(() => {});
    } else {
      await rpc("svc_wa_unanswered", { p_brand: brand, p_text: m.text, p_conv: conv }).catch((e) => logError("unanswered", e));
    }
  }
  d.out = mergeOut(d.out);
  const ids = await rpc("svc_wa_apply", { p_conv: conv, p_patch: d.patch, p_out: d.out, p_events: d.events, p_ref: m.wamid }) as number[];
  if (ids?.length) await sendQueue(ids, ids.length).catch((e) => logError("reply_send", e, { conversation: conv }));
  if (m.media?.id) await saveMedia(m, conv).catch((e) => logError("media", e, { wamid: m.wamid }));
}

const EXT: Record<string, string> = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "audio/ogg": "ogg", "audio/mpeg": "mp3",
  "audio/mp4": "m4a", "audio/aac": "aac", "video/mp4": "mp4", "application/pdf": "pdf" };
async function saveMedia(m: Inbound, conv: string) {
  const s = await secrets(false, null, m.phone_number_id ?? null);   // the token of the number that received it
  if (!s.token || !m.media?.id) return;
  const meta = await graph(fetchFn, s.version, s.token, m.media.id);
  if (!meta.ok || !meta.data?.url) throw new Error(meta.message ?? "No media URL from Meta");
  if (Number(meta.data.file_size ?? 0) > 16_000_000) throw new Error("Media larger than 16 MB, not stored");
  const r = await fetch(String(meta.data.url), { headers: { Authorization: `Bearer ${s.token}` } });
  if (!r.ok) throw new Error(`Media download ${r.status}`);
  const bytes = new Uint8Array(await r.arrayBuffer());
  const type = String(meta.data.mime_type ?? m.media.mime_type ?? "application/octet-stream").split(";")[0];
  const path = `${conv}/${m.wamid.replace(/[^A-Za-z0-9._-]/g, "_")}.${EXT[type] ?? (m.media.filename?.split(".").pop() || "bin")}`;
  const up = await admin.storage.from("wa-media").upload(path, bytes, { contentType: type, upsert: true });
  if (up.error) throw new Error(up.error.message);
  await rpc("svc_wa_media_saved", { p_wamid: m.wamid, p_path: path });
}

// ------------------------------------------------------------------ AI replies (Groq first; Gemini only if you add it)
type AiLink = { slot: string; provider: string; model: string; key: string };
type AiCfg = { enabled: boolean; providers: string[]; models: Record<string, string>; keys: Record<string, string | null>; chain?: AiLink[];
  counsellor_phone: string; brand_name?: string; database?: string; knowledge: Knowledge[] };
export type AiResult = { text: string | null; provider?: string; model?: string; used: Knowledge[]; tried?: number;
  why?: "off" | "no_knowledge" | "no_key" | "no_answer" | "error" };
const aiCache = new Map<string, { at: number; c: AiCfg }>();
// Tries each saved key in order (172): every Groq key on the main model, then on the lighter model, then Gemini.
// A busy or out-of-quota key moves on to the next; "not in your Database" stops at once (a counsellor takes it).
// opts.test: the Bot page's test chat (works while AI replies are off, may include drafts, never cached).
export async function aiReply(brand: string, text: string, opts: { test?: boolean; drafts?: boolean } = {}): Promise<AiResult> {
  const ck = `${brand}|${opts.drafts ? 1 : 0}`;
  let c = opts.test ? null : aiCache.get(ck)?.c;
  if (!c || Date.now() - (aiCache.get(ck)?.at ?? 0) > 60_000) {
    c = await rpc("svc_wa_ai_config", { p_brand: brand, p_drafts: !!opts.drafts }) as AiCfg;
    if (!opts.test) aiCache.set(ck, { at: Date.now(), c });
  }
  if (!c?.enabled && !opts.test) return { text: null, used: [], why: "off" };
  if (!c?.knowledge?.length && !String(c?.database ?? "").trim()) return { text: null, used: [], why: "no_knowledge" };
  const system = aiPrompt(c.knowledge ?? [], c.counsellor_phone, c.brand_name || "We One Aviation", c.database ?? ""), user = scrub(text);
  // Older settings (before 172) have no chain: build it from the two keys.
  const chain: AiLink[] = c.chain?.length ? c.chain : [
    ...(c.keys?.groq ? [{ slot: "groq_key", provider: "groq", model: c.models?.groq ?? "openai/gpt-oss-120b", key: c.keys.groq }] : []),
    ...(c.keys?.gemini ? [{ slot: "gemini_key", provider: "gemini", model: c.models?.gemini ?? "gemini-flash-latest", key: c.keys.gemini }] : [])];
  let tried = 0;
  for (const l of chain) {
    tried++;
    try {
      const raw = l.provider === "groq" ? await groq(l.key, l.model, system, user)
        : l.provider === "gemini" ? await gemini(l.key, l.model, system, user) : null;
      if (raw === null) continue;
      const a = aiParse(raw, c.knowledge ?? []);
      return a.text ? { text: a.text, provider: l.provider, model: l.model, used: a.used, tried }
        : { text: null, provider: l.provider, model: l.model, used: [], tried, why: "no_answer" };
    } catch (e) { await logError(`ai_${l.provider}`, e, { slot: l.slot, model: l.model }); }   // busy, limit or down: next one
  }
  return { text: null, used: [], tried, why: tried ? "error" : "no_key" };
}
const timed = (ms: number) => AbortSignal.timeout(ms);
async function groq(key: string, model: string, system: string, user: string): Promise<string | null> {
  const r = await fetch("https://api.groq.com/openai/v1/chat/completions", { method: "POST", signal: timed(9000),
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    // gpt-oss models think before answering and that counts against the token cap: keep the thinking short.
    body: JSON.stringify({ model, temperature: 0.2, max_tokens: 700, ...(/gpt-oss/.test(model) ? { reasoning_effort: "low" } : {}),
      messages: [{ role: "system", content: system }, { role: "user", content: user }] }) });
  if (!r.ok) throw new Error(`Groq ${r.status}: ${(await r.text()).slice(0, 160)}`);
  const j = await r.json();
  return j?.choices?.[0]?.message?.content ?? null;
}
async function gemini(key: string, model: string, system: string, user: string): Promise<string | null> {
  const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`, {
    method: "POST", signal: timed(9000), headers: { "x-goog-api-key": key, "Content-Type": "application/json" },
    body: JSON.stringify({ systemInstruction: { parts: [{ text: system }] }, contents: [{ role: "user", parts: [{ text: user }] }],
      generationConfig: { temperature: 0.2, maxOutputTokens: 700 } }) });
  if (!r.ok) throw new Error(`Gemini ${r.status}: ${(await r.text()).slice(0, 160)}`);
  const j = await r.json();
  return j?.candidates?.[0]?.content?.parts?.map((x: { text?: string }) => x.text ?? "").join("") ?? null;
}

// ------------------------------------------------------------------ free nudges and email invites (wa-worker)
export async function nudgesDue(): Promise<number> { return await rpc("svc_wa_nudges_due") as number; }

export async function invitesDue(): Promise<number> {
  const w = await rpc("svc_wa_invites_due") as { items: { id: number; email: string; name: string }[]; number?: string; chat_text?: string;
    mailbox?: { host?: string; username?: string; from_name?: string }; password?: string | null };
  if (!w?.items?.length) return 0;
  if (!w.number || !w.mailbox?.host || !w.mailbox?.username || !w.password) {
    await logError("invite", "Invite email is on, but the mailbox or the WhatsApp number is missing (WhatsApp > Settings)");
    return 0;
  }
  const box = { host: w.mailbox.host, username: w.mailbox.username, password: w.password, fromName: w.mailbox.from_name || "We One Aviation" };
  const link = `https://wa.me/${w.number}?text=${encodeURIComponent(w.chat_text ?? "")}`;
  let n = 0;
  for (const it of w.items) {
    const text = [`Hi ${it.name},`, "",
      "Thank you for your pilot training enquiry with We One Aviation. The quickest way to get your answers is on WhatsApp:", "",
      link, "", "Tap the link and press send. Our team will reply there.", "", "Warm regards,", "We One Aviation"].join("\n");
    try {
      const { raw } = buildMail(box, { to: it.email, subject: "Your pilot training enquiry: chat with us on WhatsApp", text });
      await smtpSend(box, raw, it.email);
      await rpc("svc_wa_invite_done", { p_id: it.id, p_ok: true, p_error: null });
      n++;
    } catch (e) {
      await rpc("svc_wa_invite_done", { p_id: it.id, p_ok: false, p_error: clip(e) }).catch(() => {});
    }
  }
  return n;
}

// ------------------------------------------------------------------ one-time copy of the phone's contacts and chat history
// Coexistence numbers: Meta allows each request once, within 24 hours of connecting (svc_wa_sync_due decides who is due).
export async function syncDue(): Promise<number> {
  const due = await rpc("svc_wa_sync_due") as { phone_number_id: string; contacts: boolean; history: boolean }[];
  let n = 0;
  for (const d of due ?? []) {
    await rpc("svc_wa_number_update", { p_pid: d.phone_number_id, p: { sync_tried: true } });
    const s = await secrets(true, null, d.phone_number_id);
    if (!s.token) continue;
    for (const type of (["contacts", "history"] as const).filter((t) => d[t])) {
      const r = await graph(fetchFn, s.version, s.token, `${d.phone_number_id}/smb_app_data`, "POST",
        { messaging_product: "whatsapp", sync_type: type === "contacts" ? "smb_app_state_sync" : "history" });
      if (r.ok) {
        n++;
        await rpc("svc_wa_number_update", { p_pid: d.phone_number_id, p: {
          [`${type}_sync_id`]: String(r.data?.request_id ?? "requested"), sync_error: "", steps: { [`${type}_requested`]: new Date().toISOString() } } });
      } else {
        await rpc("svc_wa_number_update", { p_pid: d.phone_number_id, p: { sync_error: `${type}: ${r.message ?? "Meta refused"}` } });
        await logError("smb_app_data", r.message ?? "refused", { type });
      }
    }
  }
  return n;
}

// ------------------------------------------------------------------ phone notifications (the CRM's existing push setup)
let server: webpush.ApplicationServer | null = null;
export async function pushAlerts(): Promise<number> {
  const w = await rpc("svc_wa_push_work") as { events: PushEvent[]; subs: { id: number; endpoint: string; keys: { p256dh: string; auth: string } }[]; vapid_keys?: string | null };
  if (!w?.events?.length) return 0;
  const ids = w.events.map((e) => e.id);
  if (w.subs?.length && w.vapid_keys) {
    if (!server) {
      const keys = await webpush.importVapidKeys(JSON.parse(w.vapid_keys), { extractable: false });
      server = await webpush.ApplicationServer.new({ contactInformation: "mailto:info@weoneaviation.in", vapidKeys: keys });
    }
    const msgs = pushesFor(w.events);
    await Promise.all(w.subs.map(async (sub) => {
      const target = server!.subscribe({ endpoint: sub.endpoint, keys: sub.keys });
      for (const p of msgs) {
        try { await target.pushTextMessage(JSON.stringify(p), { ttl: 6 * 3600, urgency: webpush.Urgency.High }); }
        catch (e) {
          const st = e instanceof webpush.PushMessageError ? e.response.status : 0;
          if (st === 404 || st === 410) break;        // phone unsubscribed: the Amazon/ADS cleanup removes it
          console.error("wa push", st);
        }
      }
    }));
  }
  await rpc("svc_wa_push_done", { p_ids: ids });
  return ids.length;
}

export { logError };
