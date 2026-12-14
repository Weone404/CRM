// wa-admin: the WhatsApp page's actions that need Meta (signed-in staff only; every action first asks the database
// whether this person may do it, through an api_wa_* function called as them).
//   {action: "checks", steps?: [...]}       Setup "Check now": asks Meta and saves ✓/✗ with the exact fix
//   {action: "subscribe"}                   subscribes the Meta app to the WhatsApp account (webhooks start)
//   {action: "register", pin}               registers the phone number on the Cloud API (6-digit PIN)
//   {action: "templates_submit", names?}    sends draft/rejected templates to Meta for approval
//   {action: "templates_sync"}              reads every template's status from Meta
//   {action: "send", conversation, item}    a message typed in the Inbox (queued, then sent at once)
//   {action: "test_welcome", phone, brand}  Setup's test: the welcome template to a test number
//   {action: "simulate", brand, step, text|button}   the flow's answer, nothing sent or saved
//   {action: "flush"}                       send whatever is due now (Manage only)
//   {action: "connect", code, waba_id, phone_number_id, business_id?, brand, label?, coexistence?, pin?}
//                                           WhatsApp > Accounts > Connect: Meta's Embedded Signup returns a one-time code
//                                           (valid 30 seconds) and the ids; this swaps it for the business token, subscribes
//                                           the app, registers the number if it is not on the WhatsApp Business app, saves it
//                                           as the brand's number, asks for the phone's contacts + history, submits templates
//   {action: "sync_now"}                    ask Meta now for any contacts / history copy still due
// brand on checks / subscribe / register / templates_*: that brand's number (default: the default number).
// The access token never leaves this function; answers never include it.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { asUser, cors, HttpError, json, rpc } from "../_shared/ads_deno.ts";
import { decide, graph, templatePayload, WA_BUILD, type Ctx, type Json } from "../_shared/wa.ts";
import { fetchFn, forgetSecrets, secrets, sendQueue, syncDue, type Secrets } from "../_shared/wa_run.ts";

type Check = { ok: boolean; detail: string; number?: Json };
const OK_NAMES = new Set(["APPROVED", "AVAILABLE_WITHOUT_REVIEW"]);

async function needManage(req: Request) {
  const a = await asUser(req, "api_wa_access") as { can_manage: boolean };
  if (!a?.can_manage) throw new HttpError(403, "You do not have permission to change WhatsApp settings");
}

async function runCheck(step: string, s: Secrets, setup: Json): Promise<Check> {
  const g = (path: string, method = "GET", body?: Json) => graph(fetchFn, s.version, s.token ?? "", path, method, body);
  switch (step) {
    case "app":
      if (!s.app_id) return { ok: false, detail: "Save the App ID (step b)." };
      if (!s.app_secret) return { ok: false, detail: "Paste the App Secret (Meta app > App settings > Basic)." };
      return { ok: true, detail: `App ${s.app_id} and its App Secret are saved.` };
    case "token": {
      if (!s.token) return { ok: false, detail: "Paste the System User access token (step e)." };
      const appTok = s.app_id && s.app_secret ? `${s.app_id}|${s.app_secret}` : s.token;
      const r = await graph(fetchFn, s.version, appTok, `debug_token?input_token=${encodeURIComponent(s.token)}`);
      if (!r.ok) return { ok: false, detail: `Meta could not read the token: ${r.message}` };
      const d = r.data?.data ?? {};
      const scopes: string[] = d.scopes ?? [];
      const missing = ["whatsapp_business_messaging", "whatsapp_business_management"].filter((x) => !scopes.includes(x));
      if (!d.is_valid) return { ok: false, detail: "The token is not valid any more. Generate a new System User token and paste it." };
      if (missing.length) return { ok: false, detail: `The token is missing: ${missing.join(", ")}. Generate it again with both ticked.` };
      if (d.expires_at && d.expires_at !== 0) {
        return { ok: false, detail: `This token expires on ${new Date(d.expires_at * 1000).toDateString()}. Use a System User token with "Never" expiry.` };
      }
      return { ok: true, detail: "Valid, never expires, both WhatsApp permissions present." };
    }
    case "number": case "registered": {
      if (!s.token || !s.phone_number_id) return { ok: false, detail: "Save the token and the Phone Number ID first." };
      const r = await g(`${s.phone_number_id}?fields=display_phone_number,verified_name,name_status,quality_rating,code_verification_status,status`);
      if (!r.ok) return { ok: false, detail: `Meta: ${r.message}` };
      const n = r.data;
      let limit: string | undefined;
      const lim = await g(`${s.phone_number_id}?fields=whatsapp_business_manager_messaging_limit`).catch(() => null);
      if (lim?.ok && lim.data?.whatsapp_business_manager_messaging_limit) limit = String(lim.data.whatsapp_business_manager_messaging_limit);
      const number = { display_phone: n.display_phone_number, verified_name: n.verified_name, name_status: n.name_status,
        quality_rating: n.quality_rating, status: n.status, messaging_limit: limit };
      if (step === "registered") {
        return n.status === "CONNECTED" ? { ok: true, detail: "Connected to the Cloud API.", number }
          : { ok: false, detail: `Status is ${n.status ?? "unknown"}. Press "Register number" with a 6-digit PIN.`, number };
      }
      if (n.code_verification_status && n.code_verification_status !== "VERIFIED") {
        return { ok: false, detail: "Verify the number with the OTP in WhatsApp Manager.", number };
      }
      if (!OK_NAMES.has(String(n.name_status))) {
        return { ok: false, detail: `Display name "${n.verified_name ?? ""}" is ${String(n.name_status ?? "not approved").toLowerCase().replace(/_/g, " ")}. Wait for Meta's approval or change it in WhatsApp Manager.`, number };
      }
      return { ok: true, detail: `${n.display_phone_number} · ${n.verified_name} · quality ${String(n.quality_rating ?? "unknown").toLowerCase()}`, number };
    }
    case "ids": {
      if (!s.token || !s.waba_id || !s.phone_number_id) return { ok: false, detail: "Save the WhatsApp Business Account ID and the Phone Number ID." };
      const r = await g(`${s.waba_id}/phone_numbers?fields=id,display_phone_number`);
      if (!r.ok) return { ok: false, detail: `Meta: ${r.message}` };
      const found = (r.data?.data ?? []).some((p: Json) => String(p.id) === s.phone_number_id);
      return found ? { ok: true, detail: "The phone number belongs to this WhatsApp Business Account." }
        : { ok: false, detail: "This Phone Number ID is not in that WhatsApp Business Account. Copy both from Meta app > WhatsApp > API Setup." };
    }
    case "subscribed": {
      if (!s.token || !s.waba_id) return { ok: false, detail: "Save the token and the WhatsApp Business Account ID first." };
      const r = await g(`${s.waba_id}/subscribed_apps`);
      if (!r.ok) return { ok: false, detail: `Meta: ${r.message}` };
      const apps = (r.data?.data ?? []) as Json[];
      const mine = apps.some((a) => !s.app_id || String(a?.whatsapp_business_api_data?.id ?? a?.id ?? "") === s.app_id);
      return apps.length && mine ? { ok: true, detail: "The app receives this account's messages." }
        : { ok: false, detail: 'Press "Subscribe app" so Meta sends this number\'s messages to the CRM.' };
    }
    case "webhook": {
      if (!setup.webhook_seen_at) return { ok: false, detail: "Paste the Callback URL and Verify token into Meta app > WhatsApp > Configuration, press Verify and save, then subscribe the \"messages\" field." };
      if (!setup.last_inbound_at) return { ok: false, detail: "Meta checked the URL. Now send any WhatsApp message to the business number from your phone, then Check now." };
      return { ok: true, detail: `Messages arrive${setup.gateway_seen_at ? " through the Cloudflare gateway" : ""}. Last one ${new Date(setup.last_inbound_at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })}.` };
    }
    case "templates": {
      const sync = await syncTemplates(s, s.brands?.length === 1 ? s.brands[0] : null);
      if (!sync.ok) return { ok: false, detail: sync.detail };
      const t = await rpc("svc_wa_template_state") as Json;
      return t.welcome_approved ? { ok: true, detail: `Welcome template approved. ${t.approved} approved, ${t.pending} waiting, ${t.rejected} rejected.` }
        : { ok: false, detail: t.welcome_status === "rejected" ? `Meta rejected the welcome template: ${t.welcome_reason ?? "see Templates"}. Edit it as a new name and submit.`
            : t.welcome_status === "draft" ? 'Press "Submit starter templates".' : "Waiting for Meta to approve the welcome template (usually minutes, up to 24 hours)." };
    }
    case "test": {
      const t = await rpc("svc_wa_test_state") as Json;
      if (!t.delivered) return { ok: false, detail: 'Add your number in Settings > Test numbers, then press "Send test welcome".' };
      if (!t.replied) return { ok: false, detail: "Welcome delivered. Now tap a button on it from your phone." };
      if (!t.bot_answered) return { ok: false, detail: "Your reply arrived but the bot has not answered yet. Wait a few seconds and Check now." };
      return { ok: true, detail: "Welcome delivered, you replied, and the bot answered." };
    }
  }
  return { ok: false, detail: "Unknown step" };
}

// A profile key (migration 169: any number of profiles; the database checks that it exists).
const brandOf = (x: unknown) => typeof x === "string" && /^[a-z][a-z0-9_]{1,30}$/.test(x) ? x : null;

// Each profile's templates go to (and are read from) the WhatsApp account of that profile's number.
// All profiles on one account: one call for everything, as before.
async function templateGroups(brand: string | null): Promise<[Secrets, string | null][]> {
  if (brand) return [[await secrets(true, brand), brand]];
  const keys = await rpc("svc_wa_profile_keys") as string[];
  const all: [Secrets, string][] = [];
  for (const k of keys) all.push([await secrets(true, k), k]);
  const wabas = new Set(all.map(([s]) => s.waba_id).filter(Boolean));
  return wabas.size <= 1 ? [[await secrets(true), null]] : all.filter(([s]) => s.waba_id);
}

// Templates live in one WhatsApp account. One account for both brands: as before. Separate accounts: each brand's own.
async function syncAll(brand: string | null): Promise<{ ok: boolean; detail: string; count?: number }> {
  const res = [];
  for (const [sec, br] of await templateGroups(brand)) res.push(await syncTemplates(sec, br));
  return { ok: res.every((r) => r.ok), detail: res.map((r) => r.detail).join(" "), count: res.reduce((n, r) => n + (r.count ?? 0), 0) };
}

async function submitTemplates(s: Secrets, list: Json[], brand: string | null, names: Set<string>): Promise<Json[]> {
  const todo = list.filter((t) => (names.size ? names.has(t.name) : true) && ["draft", "rejected"].includes(t.meta_status)
    && (!brand || t.brand === brand));
  const results: Json[] = [];
  for (const t of todo) {
    const r = await graph(fetchFn, s.version, s.token ?? "", `${s.waba_id}/message_templates`, "POST",
      templatePayload({ name: t.name, language: t.language, category: t.category, body: t.body, footer: t.footer, buttons: t.buttons }));
    results.push(r.ok ? { name: t.name, language: t.language, id: r.data.id, status: r.data.status ?? "PENDING", category: r.data.category, waba_id: s.waba_id }
      // already in this account (e.g. made earlier in WhatsApp Manager): read its real status on the next sync
      : r.code === 100 && /already exists|same name/i.test(r.message ?? "") ? { name: t.name, language: t.language, status: "PENDING", waba_id: s.waba_id }
      : { name: t.name, language: t.language, status: "REJECTED", rejected_reason: r.message });
  }
  if (results.length) await rpc("svc_wa_templates_meta", { p_items: results, p_brand: brand });
  return results;
}

async function syncTemplates(s: Secrets, brand: string | null = null): Promise<{ ok: boolean; detail: string; count?: number }> {
  if (!s.token || !s.waba_id) return { ok: false, detail: "Save the token and the WhatsApp Business Account ID first." };
  const items: Json[] = [];
  let path = `${s.waba_id}/message_templates?fields=name,language,status,category,rejected_reason,id&limit=200`;
  for (let i = 0; i < 5 && path; i++) {
    const r = await graph(fetchFn, s.version, s.token, path);
    if (!r.ok) return { ok: false, detail: `Meta: ${r.message}` };
    items.push(...(r.data?.data ?? []));
    const next = String(r.data?.paging?.next ?? "");
    path = next.startsWith("https://graph.facebook.com/") ? next.replace(/^https:\/\/graph\.facebook\.com\/v[0-9.]+\//, "") : "";
  }
  const n = await rpc("svc_wa_templates_meta", { p_items: items.map((t) => ({ ...t, waba_id: s.waba_id })), p_brand: brand }) as number;
  return { ok: true, detail: `${n} templates updated from Meta.`, count: n };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method === "GET") return json(req, 200, { build: WA_BUILD });
  if (req.method !== "POST") return json(req, 405, { detail: "POST only" });
  try {
    const b = await req.json().catch(() => ({})) as Json;
    switch (b.action) {
      case "checks": {
        await needManage(req);
        const setup = await asUser(req, "api_wa_setup") as Json;
        const s = await secrets(true, brandOf(b.brand));
        const all = ["app", "token", "number", "ids", "subscribed", "registered", "webhook", "templates", "test"];
        const steps = (Array.isArray(b.steps) && b.steps.length ? b.steps : all).filter((x: string) => all.includes(x));
        const results: Record<string, Check> = {};
        for (const step of steps) {
          let c: Check;
          try { c = await runCheck(step, s, setup); } catch (e) { c = { ok: false, detail: `Could not check: ${String((e as Error).message ?? e).slice(0, 200)}` }; }
          results[step] = { ok: c.ok, detail: c.detail };
          await rpc("svc_wa_setup_save", { p_step: step, p_ok: c.ok, p_detail: c.detail, p_number: c.number ?? null, p_by: null });
        }
        return json(req, 200, { results });
      }
      case "subscribe": {
        await needManage(req);
        const s = await secrets(true, brandOf(b.brand));
        if (!s.token || !s.waba_id) throw new HttpError(422, "Save the token and the WhatsApp Business Account ID first");
        const r = await graph(fetchFn, s.version, s.token, `${s.waba_id}/subscribed_apps`, "POST");
        if (!r.ok) throw new HttpError(422, `Meta: ${r.message}`);
        return json(req, 200, { ok: true });
      }
      case "register": {
        await needManage(req);
        const pin = String(b.pin ?? "");
        if (!/^\d{6}$/.test(pin)) throw new HttpError(422, "The PIN is 6 digits (it becomes the number's two-step verification PIN; keep it safe)");
        const s = await secrets(true, brandOf(b.brand));
        if (!s.token || !s.phone_number_id) throw new HttpError(422, "Save the token and the Phone Number ID first");
        const r = await graph(fetchFn, s.version, s.token, `${s.phone_number_id}/register`, "POST", { messaging_product: "whatsapp", pin });
        if (!r.ok) throw new HttpError(422, `Meta: ${r.message}`);
        return json(req, 200, { ok: true });
      }
      case "templates_submit": {
        await needManage(req);
        const list = (await asUser(req, "api_wa_templates") as Json).templates as Json[];
        const want = new Set<string>(Array.isArray(b.names) ? b.names : []);
        const results: Json[] = [];
        for (const [s, br] of await templateGroups(brandOf(b.brand))) {
          if (!s.token || !s.waba_id) throw new HttpError(422, "Save the token and the WhatsApp Business Account ID first");
          results.push(...await submitTemplates(s, list, br, want));
        }
        return json(req, 200, { submitted: results.length, results: results.map((x) => ({ name: x.name, status: x.status, reason: x.rejected_reason ?? null })) });
      }
      case "templates_sync": {
        await asUser(req, "api_wa_templates");
        const r = await syncAll(brandOf(b.brand));
        if (!r.ok) throw new HttpError(422, r.detail);
        return json(req, 200, r);
      }
      case "send": {
        const id = await asUser(req, "api_wa_send", { p_conv: b.conversation, p_item: b.item }) as number;
        const r = await sendQueue([id], 1);
        return json(req, 200, { queued: id, ...r });
      }
      case "test_welcome": {
        const id = await asUser(req, "api_wa_test_welcome", { p_phone: b.phone, p_brand: brandOf(b.brand) ?? "aviation" }) as number;
        const r = await sendQueue([id], 1);
        if (r.failed) {
          const t = await rpc("svc_wa_queue_error", { p_id: id }) as string | null;
          throw new HttpError(422, t || "The test message failed: see Inbox for the reason");
        }
        return json(req, 200, { queued: id, ...r });
      }
      case "simulate": {
        const flow = await asUser(req, "api_wa_flow", { p_brand: brandOf(b.brand) ?? "aviation" }) as Json;
        const ctx: Ctx = { conversation: { status: "bot", current_step: b.step ?? null, miss_count: Number(b.miss ?? 0) },
          contact: { opted_out: !!b.opted_out }, steps: flow.steps, rules: flow.rules, vars: flow.vars, brochure: flow.brochure, bot_on: true };
        const d = decide(ctx, { wamid: "sim", from: "0", kind: b.button ? "button" : "text", text: b.text ?? undefined, button_title: b.button ?? undefined });
        return json(req, 200, d);
      }
      case "flush": {
        await needManage(req);
        return json(req, 200, await sendQueue(undefined, 20));
      }
      case "connect": {
        await needManage(req);
        const me = await asUser(req, "api_wa_accounts") as Json;
        const brand = brandOf(b.brand);
        if (!brand) throw new HttpError(422, "Choose which company this number is for");
        const code = String(b.code ?? ""), waba = String(b.waba_id ?? "").replace(/\D/g, ""), pid = String(b.phone_number_id ?? "").replace(/\D/g, "");
        if (!code) throw new HttpError(422, "Meta did not send a sign-up code. Press Connect WhatsApp again.");
        if (!waba || !pid) throw new HttpError(422, "Meta did not send the account and number ids. Press Connect WhatsApp again and finish every screen.");
        const base = await secrets(true);
        if (!base.app_id || !base.app_secret) throw new HttpError(422, "Save the App ID and App Secret in WhatsApp > Setup first");
        const steps: Json[] = [];
        const step = (key: string, ok: boolean, detail: string) => { steps.push({ key, ok, detail }); return ok; };
        // 1. the one-time code -> the business token (must happen within 30 seconds of the code being issued)
        const tok = await graph(fetchFn, base.version, `${base.app_id}|${base.app_secret}`,
          `oauth/access_token?client_id=${encodeURIComponent(base.app_id)}&client_secret=${encodeURIComponent(base.app_secret)}&code=${encodeURIComponent(code)}`);
        const token = String(tok.data?.access_token ?? "");
        if (!tok.ok || !token) {
          step("token", false, `Meta did not accept the sign-up code: ${tok.message ?? "no token"}. Codes last 30 seconds; press Connect WhatsApp again.`);
          return json(req, 200, { ok: false, steps });
        }
        step("token", true, "Business token received and stored in the Vault.");
        const g = (path: string, method = "GET", body?: Json) => graph(fetchFn, base.version, token, path, method, body);
        // 2. the number
        const num = await g(`${pid}?fields=display_phone_number,verified_name,quality_rating,status,name_status,platform_type,is_on_biz_app`);
        const n = num.ok ? num.data : {};
        const coex = b.coexistence === true || n.is_on_biz_app === true;
        step("number", num.ok, num.ok ? `${n.display_phone_number ?? pid} · ${n.verified_name ?? ""}${coex ? " · stays on the WhatsApp Business app" : ""}`
          : `Could not read the number: ${num.message}`);
        // 3. save (token in the Vault, number becomes this brand's)
        await rpc("svc_wa_connect_save", { p: { phone_number_id: pid, waba_id: waba, business_id: b.business_id ?? null, brand, token,
          label: b.label ?? null, app_id: base.app_id, is_coexistence: coex, display_phone: n.display_phone_number ?? null,
          verified_name: n.verified_name ?? null, quality_rating: n.quality_rating ?? null, status: n.status ?? null, by: me?.me ?? null } });
        forgetSecrets();
        // 4. webhooks for this account
        const sub = await g(`${waba}/subscribed_apps`, "POST");
        step("subscribed", sub.ok, sub.ok ? "Messages from this number now come to the CRM." : `Subscribe failed: ${sub.message}`);
        // 5. register: only numbers that are not on the WhatsApp Business app (Meta: coexistence numbers are already registered)
        let needPin = false;
        if (coex) step("registered", true, "No registration needed: the number keeps working on the phone.");
        else if (n.status === "CONNECTED") step("registered", true, "Already registered on the Cloud API.");
        else if (/^\d{6}$/.test(String(b.pin ?? ""))) {
          const r = await g(`${pid}/register`, "POST", { messaging_product: "whatsapp", pin: String(b.pin) });
          step("registered", r.ok, r.ok ? "Registered on the Cloud API." : `Register failed: ${r.message}`);
        } else { needPin = true; step("registered", false, "Choose a 6-digit PIN to finish (it becomes the number's two-step PIN)."); }
        // 6. phone contacts + chat history (coexistence; Meta allows it once, within 24 hours)
        if (coex) {
          const k = await syncDue().catch(() => 0);
          step("sync", k > 0, k > 0 ? "Asked the phone for its contacts and chat history (the phone shows a prompt to share history)."
            : "The contacts / history request will be retried automatically every few minutes.");
        }
        // 7. this brand's starter templates in this account
        const s2 = await secrets(true, brand);
        const list = (await asUser(req, "api_wa_templates") as Json).templates as Json[];
        const sent = await submitTemplates(s2, list, brand, new Set()).catch((e) => { step("templates", false, String(e)); return null; });
        if (sent) {
          await syncTemplates(s2, brand).catch(() => null);
          const bad = sent.filter((x) => x.status === "REJECTED");
          step("templates", !bad.length, sent.length ? `${sent.length - bad.length} template(s) sent to Meta for approval${bad.length ? `; ${bad.length} refused: ${bad[0].rejected_reason}` : ""}.`
            : "Templates already in this account.");
        }
        await rpc("svc_wa_number_update", { p_pid: pid, p: { steps: Object.fromEntries(steps.map((x) => [x.key, x.ok])) } });
        return json(req, 200, { ok: steps.every((x) => x.ok || x.key === "sync"), need_pin: needPin, steps,
          number: { display_phone: n.display_phone_number ?? null, verified_name: n.verified_name ?? null, coexistence: coex } });
      }
      case "sync_now": {
        await needManage(req);
        return json(req, 200, { requested: await syncDue() });
      }
      default:
        throw new HttpError(400, "Unknown action");
    }
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    return json(req, status, { detail: String((e as Error).message ?? e).slice(0, 400) });
  }
});
