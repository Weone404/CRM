// Unit tests for supabase/functions/_shared/wa.ts (migration 150): the flow engine, webhook parsing, Meta payloads,
// error rules and signature checks. No network: Meta is a fake fetch that records every request.
// Run: node --experimental-strip-types --test supabase/tests/wa/wa.test.ts
import { test } from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import {
  AI_WHEN, aiAnswer, aiParse, aiPrompt, buildMessage, classify, decide, describe, enquiryRef, fill, mergeOut, placeholders, scrub, graph, norm, parseExtra, parseWebhook, pushesFor, renderStep, ruleMatches, sendMessage,
  templatePayload, verifySignature, type Ctx, type Inbound, type Rule, type Step,
} from "../../functions/_shared/wa.ts";

// The starter Aviation flow and rules, as migration 150 seeds them.
const STEPS: Step[] = [
  { key: "welcome", kind: "buttons", is_start: true, body: "Hi {{name}}, welcome to We One Aviation! Student or parent?",
    buttons: [{ id: "student", title: "I'm a student", goto: "pcm" }, { id: "parent", title: "I'm a parent", goto: "pcm" }, { id: "counsellor", title: "Talk to counsellor", action: "handoff" }] },
  { key: "pcm", kind: "buttons", body: "Physics and Maths in 12th?",
    buttons: [{ id: "pcm_yes", title: "Yes", goto: "city" }, { id: "pcm_no", title: "No", goto: "nios" }, { id: "pcm_unsure", title: "Not sure", goto: "city" }] },
  { key: "nios", kind: "text", body: "NIOS route.", auto_next: "city" },
  { key: "city", kind: "text", body: "Which city are you in?", capture: "city", next_key: "brochure" },
  { key: "brochure", kind: "document", body: "Here is our brochure.", auto_next: "counselling" },
  { key: "counselling", kind: "buttons", body: "Free counselling?",
    buttons: [{ id: "book", title: "Book free counselling", action: "book_counselling" }, { id: "later", title: "Call me later", action: "handoff" }, { id: "browse", title: "Just browsing", goto: "end" }] },
  { key: "booked", kind: "text", body: "Great! Call us on {{counsellor_phone}}.", handoff: true },
  { key: "end", kind: "text", body: "No problem, {{name}}." },
];
const RULES: Rule[] = [
  { step_key: null, match_type: "exact", patterns: ["stop", "unsubscribe", "stop messages", "band karo"], priority: 100, action: "optout", reply_text: "Done. Reply START any time." },
  { step_key: null, match_type: "exact", patterns: ["start", "hi", "hello", "menu"], priority: 50, action: "restart" },
  { step_key: null, match_type: "contains", patterns: ["counsellor", "call me", "baat"], priority: 40, action: "handoff", reply_text: "Sure, call {{counsellor_phone}}." },
  { step_key: null, match_type: "contains", patterns: ["fee", "fees", "kitna", "how much"], priority: 30, action: "handoff", reply_text: "Our counsellor will share details." },
  { step_key: null, match_type: "contains", patterns: ["brochure", "pdf"], priority: 20, action: "send_brochure" },
  { step_key: null, match_type: "exact", patterns: ["not interested", "just browsing"], priority: 15, action: "end" },
  { step_key: "welcome", match_type: "synonym", patterns: ["student", "parent", "father", "papa"], priority: 10, action: "goto", goto_key: "pcm" },
  { step_key: "pcm", match_type: "synonym", patterns: ["yes", "haan"], priority: 10, action: "goto", goto_key: "city" },
  { step_key: "pcm", match_type: "synonym", patterns: ["no", "nahi", "commerce"], priority: 10, action: "goto", goto_key: "nios" },
];
const ctx = (conv: Record<string, unknown> = {}, extra: Partial<Ctx> = {}): Ctx => ({
  conversation: { status: "bot", current_step: "welcome", miss_count: 0, ...conv }, contact: { opted_out: false },
  steps: STEPS, rules: RULES, vars: { name: "Riya", counsellor_phone: "9355566991", brand: "We One Aviation" },
  brochure: { url: "https://weoneaviation.in/brochure.pdf", name: "We One Aviation brochure.pdf" }, bot_on: true, ...extra,
});
const msg = (text: string, extra: Partial<Inbound> = {}): Inbound => ({ wamid: "w1", from: "919822222222", kind: "text", text, ...extra });
const tap = (title: string, id = ""): Inbound => ({ wamid: "w2", from: "919822222222", kind: "button", button_title: title, button_id: id });

test("E01 template button tap moves to the next step", () => {
  const d = decide(ctx(), tap("I'm a student"));
  assert.equal(d.patch.current_step, "pcm");
  assert.equal(d.out[0].type, "buttons");
});
test("E02 interactive reply matched by id", () => {
  const d = decide(ctx({ current_step: "pcm" }), { wamid: "w", from: "1", kind: "interactive", button_title: "No", button_id: "pcm_no" });
  assert.deepEqual(d.out.map((o) => o.type), ["text", "text"]);        // NIOS info, then "Which city" (auto_next)
  assert.equal(d.patch.current_step, "city");
});
test("E03 typed button title counts as the tap", () => {
  assert.equal(decide(ctx(), msg("i'm a parent")).patch.current_step, "pcm");
});
test("E04 Hinglish synonym on the current step", () => {
  assert.equal(decide(ctx({ current_step: "pcm" }), msg("haan")).patch.current_step, "city");
  assert.equal(decide(ctx({ current_step: "welcome" }), msg("main papa hoon")).patch.current_step, "pcm");
});
test("E05 small typo still matches a synonym", () => {
  assert.equal(decide(ctx({ current_step: "welcome" }), msg("studnt")).patch.current_step, "pcm");
});
test("E06 STOP always wins and opts out", () => {
  const d = decide(ctx({ current_step: "pcm" }), msg("STOP"));
  assert.equal(d.patch.opted_out, true);
  assert.match((d.out[0] as { body: string }).body, /START/);
});
test("E07 opted-out person: silence, START brings them back", () => {
  const off = ctx({}, { contact: { opted_out: true } });
  assert.equal(decide(off, msg("hello?")).out.length, 0);
  const d = decide(off, msg("start"));
  assert.equal(d.patch.opted_in, true);
  assert.equal(d.patch.current_step, "welcome");
});
test("E08 rule priority: button > exact > contains > synonym, step before global", () => {
  // "yes" at pcm: step synonym; "hello" anywhere: global exact restart beats nothing
  assert.equal(decide(ctx({ current_step: "pcm" }), msg("yes")).patch.current_step, "city");
  assert.equal(decide(ctx({ current_step: "pcm" }), msg("hello")).patch.current_step, "welcome");
  // contains (fees) beats a step synonym
  const d = decide(ctx({ current_step: "pcm" }), msg("yes but what is the fees"));
  assert.equal(d.patch.status, "human");
  assert.equal(d.matched?.startsWith("rule:"), true);
});
test("E09 fees question: hand-off, never a number", () => {
  const d = decide(ctx(), msg("kitna fees hai?"));
  assert.equal(d.patch.status, "human");
  assert.ok(!/₹|\d{4,}/.test((d.out[0] as { body: string }).body.replace("9355566991", "")));
  assert.equal(d.events[0].kind, "handoff");
  assert.equal(d.events[0].notify, true);
});
test("E10 city question keeps any answer and moves on (brochure, then counselling)", () => {
  const d = decide(ctx({ current_step: "city" }), msg("Chandigarh"));
  assert.deepEqual(d.patch.answers, { city: "Chandigarh" });
  assert.deepEqual(d.out.map((o) => o.type), ["document", "buttons"]);
  assert.equal(d.patch.current_step, "counselling");
});
test("E11 book counselling: booked message, a person takes over, team alerted", () => {
  const d = decide(ctx({ current_step: "counselling" }), tap("Book free counselling", "book"));
  assert.equal(d.patch.status, "human");
  assert.ok(d.events.some((e) => e.kind === "counselling_requested" && e.notify));
  assert.ok(!d.events.some((e) => e.kind === "handoff"));        // one alert, not two
  assert.match((d.out[0] as { body: string }).body, /9355566991/);
});
test("E12 first miss shows the options again, second miss goes to a person", () => {
  const d1 = decide(ctx({ current_step: "pcm", miss_count: 0 }), msg("what about the medical"));
  assert.equal(d1.patch.miss_count, 1);
  assert.deepEqual(d1.out.map((o) => o.type), ["text", "buttons"]);
  const d2 = decide(ctx({ current_step: "pcm", miss_count: 1 }), msg("what about the medical"));
  assert.equal(d2.patch.status, "human");
  assert.equal(d2.events[0].kind, "handoff");
});
test("E13 question after the flow ended goes straight to a person", () => {
  const d = decide(ctx({ current_step: "end" }), msg("Do you have hostel?"));
  assert.equal(d.patch.status, "human");
  assert.ok(AI_WHEN.has(String(d.matched)), "the AI gets a chance to answer it from the Database first");
  const d2 = decide(ctx({ current_step: "pcm", miss_count: 1 }), msg("what about the medical"));
  assert.ok(AI_WHEN.has(String(d2.matched)));
});
test("E14 a person has taken over: the bot stays quiet and alerts them", () => {
  const d = decide(ctx({ status: "human" }), msg("hello?"));
  assert.equal(d.out.length, 0);
  assert.equal(d.events[0].kind, "inbound_for_person");
});
test("E15 bot off (test mode, not a test number): nothing", () => {
  const d = decide(ctx({}, { bot_on: false }), msg("hi"));
  assert.equal(d.out.length + d.events.length, 0);
});
test("E16 someone who wrote first gets the first step; a global rule still wins", () => {
  assert.equal(decide(ctx({ current_step: null }), msg("hi there")).patch.current_step, "welcome");
  assert.equal(decide(ctx({ current_step: null }), msg("fees kitna hai")).patch.status, "human");
});
test("E17 reactions and unsupported messages are not answered", () => {
  assert.equal(decide(ctx(), { wamid: "r", from: "1", kind: "reaction" }).out.length, 0);
});
test("E18 brochure without a link: text, and a heads-up", () => {
  const d = decide(ctx({ current_step: "city" }, { brochure: { url: null } }), msg("Delhi"));
  assert.equal(d.out[0].type, "text");
  assert.ok(d.events.some((e) => e.kind === "brochure_missing"));
});
test("E19 a goto to a deleted step hands over instead of failing", () => {
  const rules: Rule[] = [{ match_type: "contains", patterns: ["hostel"], action: "goto", goto_key: "gone" }];
  const d = decide(ctx({}, { rules }), msg("hostel?"));
  assert.equal(d.patch.status, "human");
});
test("E20 variables filled, text normalised", () => {
  assert.equal(fill("Hi {{name}}, call {{ counsellor_phone }}", { name: "Riya", counsellor_phone: "1" }), "Hi Riya, call 1");
  assert.equal(norm("  I’m a STUDENT!! "), "im a student");
  assert.equal(norm("हाँ जी"), "हाँ जी");
  assert.equal(ruleMatches({ match_type: "contains", patterns: ["fee"], action: "handoff" }, "coffee please", ""), false);
});

test("P01 webhook parsing: text, template button, interactive, media, status with error", () => {
  const body = { entry: [{ changes: [{ field: "messages", value: {
    metadata: { phone_number_id: "123" }, contacts: [{ wa_id: "919822222222", profile: { name: "Riya" } }],
    messages: [
      { id: "m1", from: "919822222222", timestamp: "1795000000", type: "text", text: { body: "hi" } },
      { id: "m2", from: "919822222222", type: "button", button: { text: "I'm a student", payload: "I'm a student" } },
      { id: "m3", from: "919822222222", type: "interactive", interactive: { type: "button_reply", button_reply: { id: "pcm_yes", title: "Yes" } } },
      { id: "m4", from: "919822222222", type: "image", image: { id: "media1", mime_type: "image/jpeg", caption: "marksheet" } },
      { id: "m5", from: "919822222222", type: "text", text: { body: "from ad" }, referral: { source_id: "ad1", ctwa_clid: "c1", headline: "CPL" } },
    ],
    statuses: [{ id: "s1", status: "failed", errors: [{ code: 131026, title: "Undeliverable", error_data: { details: "Message undeliverable" } }] }],
  } }] }] };
  const p = parseWebhook(body);
  assert.equal(p.messages.length, 5);
  assert.equal(p.messages[0].profile_name, "Riya");
  assert.equal(p.messages[1].button_title, "I'm a student");
  assert.equal(p.messages[2].button_id, "pcm_yes");
  assert.equal(p.messages[3].media?.id, "media1");
  assert.equal(p.messages[3].caption, "marksheet");
  assert.equal(p.messages[4].referral?.ctwa_clid, "c1");
  assert.deepEqual(p.statuses[0], { wamid: "s1", status: "failed", error_code: 131026, error_text: "Message undeliverable", category: undefined });
  assert.deepEqual(parseWebhook({ entry: [{ changes: [{ field: "account_update", value: {} }] }] }), { messages: [], statuses: [] });
  assert.deepEqual(parseWebhook("junk"), { messages: [], statuses: [] });
});

test("S01 signature check: right secret passes, anything else fails", async () => {
  const hmac = async (k: string, m: string) => createHmac("sha256", k).update(m).digest("hex");
  const raw = JSON.stringify({ entry: [] });
  const sig = `sha256=${await hmac("app-secret", raw)}`;
  assert.equal(await verifySignature("app-secret", raw, sig, hmac), true);
  assert.equal(await verifySignature("other", raw, sig, hmac), false);
  assert.equal(await verifySignature("app-secret", raw + " ", sig, hmac), false);
  assert.equal(await verifySignature("app-secret", raw, null, hmac), false);
  assert.equal(await verifySignature(null, raw, sig, hmac), false);
});

test("M01 Meta payloads: text, buttons (max 3, 20 chars), list, document, template with {{1}}", () => {
  const t = buildMessage("919822222222", { type: "text", body: "hi" });
  assert.equal(t.text.body, "hi");
  const b = buildMessage("9", { type: "buttons", body: "x", buttons: [1, 2, 3, 4].map((i) => ({ id: `b${i}`, title: "A very long button title here" })) });
  assert.equal(b.interactive.action.buttons.length, 3);
  assert.equal(b.interactive.action.buttons[0].reply.title.length, 20);
  const l = buildMessage("9", { type: "list", body: "x", button: "Choose", rows: [{ id: "r", title: "Row" }] });
  assert.equal(l.interactive.type, "list");
  const doc = buildMessage("9", { type: "document", link: "https://x/b.pdf", filename: "b.pdf", caption: "c" });
  assert.equal(doc.document.link, "https://x/b.pdf");
  const tp = buildMessage("9", { type: "template", purpose: "aviation" }, { name: "weone_welcome", language: "en", body: "Hi {{1}}" }, { name: "Riya" });
  assert.deepEqual(tp.template, { name: "weone_welcome", language: { code: "en" }, components: [{ type: "body", parameters: [{ type: "text", text: "Riya" }] }] });
  assert.throws(() => buildMessage("9", { type: "template", purpose: "x" }, null));
  assert.equal(describe({ type: "template" }, { name: "t", body: "Hi {{1}}" }, { name: "Riya" }).body, "Hi Riya");
});

test("M02 rendering a step for WhatsApp", () => {
  const [o] = renderStep(STEPS[0], { name: "Riya" });
  assert.equal(o.type, "buttons");
  assert.match((o as { body: string }).body, /Hi Riya/);
});

test("M03 template for Meta: example for {{1}}, quick replies", () => {
  const p = templatePayload({ name: "weone_welcome", body: "Hi {{1}}", footer: "We One", buttons: ["I'm a student", "I'm a parent"] });
  assert.deepEqual(p.components[0], { type: "BODY", text: "Hi {{1}}", example: { body_text: [["Rahul"]] } });
  assert.equal(p.components[2].buttons[1].type, "QUICK_REPLY");
  assert.equal(p.category, "UTILITY");
});

test("R01 error rules: what is retried", () => {
  assert.equal(classify(400, 131049).retry, false);     // marketing limit: not before 24 h
  assert.equal(classify(400, 131026).retry, false);     // undeliverable
  assert.equal(classify(400, 131047).retry, false);     // window closed
  assert.equal(classify(400, 132001).retry, false);     // template problem
  assert.equal(classify(401, 190).retry, false);        // token
  assert.equal(classify(429, 130429).retry, true);      // rate limit
  assert.equal(classify(400, 131056).retry, true);      // pair rate limit
  assert.equal(classify(503).retry, true);
  assert.equal(classify(0).retry, true);                // network
});

test("R02 send: ok returns the id; errors are classified; token never echoed", async () => {
  const calls: { url: string; body?: string }[] = [];
  const ok = async (url: string, init: { body?: string }) => { calls.push({ url, body: init.body }); return { status: 200, text: async () => '{"messages":[{"id":"wamid.X"}]}' }; };
  const r = await sendMessage(ok, "v26.0", "TOKEN", "123", { to: "9" });
  assert.deepEqual(r, { ok: true, wamid: "wamid.X", retry: false });
  assert.equal(calls[0].url, "https://graph.facebook.com/v26.0/123/messages");
  const bad = async () => ({ status: 400, text: async () => '{"error":{"code":131026,"message":"Undeliverable","error_data":{"details":"Message undeliverable"}}}' });
  const r2 = await sendMessage(bad, "v26.0", "TOKEN", "123", {});
  assert.deepEqual(r2, { ok: false, code: 131026, text: "Message undeliverable", retry: false });
  const down = async () => { throw new Error("connect ECONNREFUSED"); };
  assert.equal((await sendMessage(down, "v26.0", "T", "1", {})).retry, true);
  const leak = async () => ({ status: 400, text: async () => '{"error":{"code":100,"message":"bad url ?access_token=SECRET123&x=1"}}' });
  assert.ok(!(await graph(leak, "v26.0", "T", "x")).message!.includes("SECRET123"));
});

test("N01 phone alerts: one per event, grouped when many", () => {
  const one = pushesFor([{ id: 1, kind: "counselling_requested", conversation_id: "c1", name: "Riya" }]);
  assert.equal(one[0].url, "/#/whatsapp/inbox?c=c1");
  assert.match(one[0].title, /Riya asked for free counselling/);
  assert.equal(pushesFor([1, 2, 3, 4, 5].map((i) => ({ id: i, kind: "handoff", name: `P${i}` }))).length, 1);
});

// ------------------------------------------------------------------ coexistence webhooks (migration 166)
// Payload shapes from Meta's coexistence onboarding docs (history, smb_app_state_sync, smb_message_echoes, account_update).
const wrap = (field: string, value: unknown) => ({ object: "whatsapp_business_account", entry: [{ id: "555000", changes: [{ field, value }] }] });
const meta = { display_phone_number: "919355611996", phone_number_id: "777000111222" };

test("phone-app echoes become outbound messages", () => {
  const x = parseExtra(wrap("smb_message_echoes", { messaging_product: "whatsapp", metadata: meta, message_echoes: [
    { from: "919355611996", to: "919700000002", id: "wamid.E1", timestamp: "1796000000", type: "text", text: { body: "Hello from the phone" } },
    { from: "919355611996", to: "919700000002", id: "wamid.E2", timestamp: "1796000001", type: "image", image: { id: "m1", caption: "Fees chart" } },
    { from: "919355611996", id: "wamid.bad" }] }));
  assert.equal(x.echoes.length, 2);
  assert.deepEqual([x.echoes[0].to, x.echoes[0].text, x.echoes[0].phone_number_id], ["919700000002", "Hello from the phone", "777000111222"]);
  assert.equal(x.echoes[1].text, "Fees chart");
  assert.equal(parseWebhook(wrap("smb_message_echoes", { metadata: meta, message_echoes: [{ id: "x", to: "1" }] })).messages.length, 0);
});

test("history chunks: threads, direction source, progress and the declined error", () => {
  const x = parseExtra(wrap("history", { messaging_product: "whatsapp", metadata: meta, history: [{
    metadata: { phase: 0, chunk_order: 1, progress: 55 },
    threads: [{ id: "919700000003", context: { wa_id: "919700000003" }, messages: [
      { from: "919700000003", id: "wamid.H1", timestamp: "1790000000", type: "text", text: { body: "Is CPL available?" }, history_context: { status: "READ" } },
      { from: "919355611996", id: "wamid.H2", timestamp: "1790000100", type: "media_placeholder", history_context: { status: "DELIVERED" } }] }] }] }));
  assert.equal(x.history.length, 1);
  const h = x.history[0];
  assert.deepEqual([h.progress, h.business_phone, h.threads[0].wa_id, h.threads[0].messages.length], [55, "919355611996", "919700000003", 2]);
  assert.deepEqual([h.threads[0].messages[0].status, h.threads[0].messages[1].kind], ["read", "media_placeholder"]);
  const d = parseExtra(wrap("history", { metadata: meta, history: [{ errors: [{ code: 2593109, title: "History sharing declined" }] }] }));
  assert.match(d.history[0].error ?? "", /2593109/);
});

test("phone contacts and partner removed", () => {
  const c = parseExtra(wrap("smb_app_state_sync", { metadata: meta, state_sync: [
    { type: "contact", contact: { full_name: "Mr Sharma", first_name: "Sharma", phone_number: "919700000001" }, action: "add", metadata: { timestamp: "1" } },
    { type: "other" }] }));
  assert.deepEqual(c.contacts[0].items, [{ phone: "919700000001", name: "Mr Sharma", user_id: undefined, action: "add" }]);
  const a = parseExtra(wrap("account_update", { event: "PARTNER_REMOVED", waba_info: { waba_id: "555000" },
    disconnection_info: { reason: "ACCOUNT_DISCONNECTED", initiated_by: "USER" } }));
  assert.deepEqual(a.accounts[0], { event: "PARTNER_REMOVED", waba_id: "555000", reason: "ACCOUNT_DISCONNECTED", initiated_by: "USER" });
  const none = parseExtra(wrap("messages", { metadata: meta, messages: [{ id: "w", from: "1", type: "text", text: { body: "hi" } }] }));
  assert.deepEqual([none.echoes.length, none.history.length, none.contacts.length, none.accounts.length], [0, 0, 0, 0]);
});

test("number alerts open Accounts", () => {
  const p = pushesFor([{ id: 9, kind: "number_disconnected" }]);
  assert.equal(p[0].url, "/#/whatsapp");
  assert.match(pushesFor([{ id: 8, kind: "number_connected", detail: { phone: "+91 93556 11996" } }])[0].title, /93556 11996 connected/);
});

// ------------------------------------------------------------------ templates v2 (migration 167)
const V2_RULES: Rule[] = [...RULES,
  { step_key: null, match_type: "button", patterns: ["chat here", "continue here"], priority: 35, action: "goto", goto_key: "welcome" },
  { step_key: null, match_type: "button", patterns: ["i have a question"], priority: 35, action: "handoff", reply_text: "Of course. Please type your question here." }];

test("v2: name and enquiry Ref fill {{1}} and {{2}}", () => {
  const ref = enquiryRef("4f2k9a00-1111-2222-3333-444455556666", "aviation");
  assert.equal(ref, "WOA-4F29A0");                                     // only hex characters are kept
  assert.equal(enquiryRef("a1b2c3d4-0000", "aviation"), "WOA-A1B2C3");
  assert.equal(enquiryRef("a1b2c3d4-0000", "charter"), "BMC-A1B2C3");
  assert.equal(enquiryRef(null), "");
  const tpl = { name: "weone_followup_a", language: "en", body: "Hi {{1}}, your enquiry (Ref {{2}}) is still open.", status: "approved" };
  assert.equal(placeholders(tpl.body), 2);
  const m = buildMessage("919822222222", { type: "template", purpose: "followup_1" } as never, tpl, { name: "Riya", ref: "WOA-A1B2C3" });
  assert.deepEqual(m.template.components[0].parameters.map((p: { text: string }) => p.text), ["Riya", "WOA-A1B2C3"]);
  assert.equal(describe({ type: "template", purpose: "followup_1" } as never, tpl, { name: "Riya", ref: "WOA-A1B2C3" }).body,
    "Hi Riya, your enquiry (Ref WOA-A1B2C3) is still open.");
  const welcome = buildMessage("1", { type: "template", purpose: "aviation" } as never, { name: "w", body: "Hi {{1}}, thanks." }, { name: "Riya", ref: "X" });
  assert.equal(welcome.template.components[0].parameters.length, 1);   // one placeholder, one parameter
  const p = templatePayload({ name: "weone_followup_a", body: tpl.body, category: "UTILITY", buttons: ["Continue here", "Call me"] });
  assert.deepEqual(p.components[0].example, { body_text: [["Rahul", "WOA-4F2K9A"]] });
});

test("v2: new buttons route correctly", () => {
  const c = ctx({}, { rules: V2_RULES });
  assert.equal(decide(c, tap("I'm a student")).patch.current_step, "pcm");
  assert.equal(decide(c, tap("Chat here")).patch.current_step, "welcome");
  assert.equal(decide(c, tap("Continue here")).patch.current_step, "welcome");
  assert.equal(decide(c, tap("I have a question")).patch.status, "human");
  assert.equal(decide(c, tap("Call me")).patch.status, "human");
});

// ------------------------------------------------------------------ cost control and AI (migration 168)
test("168: Meta pricing is read from status webhooks", () => {
  const p = parseWebhook({ entry: [{ changes: [{ field: "messages", value: { statuses: [
    { id: "wamid.P1", status: "delivered", pricing: { billable: false, pricing_model: "PMP", type: "free_customer_service", category: "service" } },
    { id: "wamid.P2", status: "sent", pricing: { billable: true, type: "regular", category: "utility" } }] } }] }] });
  assert.deepEqual(p.statuses.map((x) => [x.billable, x.price_type, x.category]), [[false, "free_customer_service", "service"], [true, "regular", "utility"]]);
});

test("168: one message instead of several", () => {
  const out = mergeOut([{ type: "text", body: "NIOS info." }, { type: "text", body: "Which city?" },
    { type: "text", body: "Tap one:" }, { type: "buttons", body: "Student or parent?", buttons: [{ id: "s", title: "Student" }] }] as never);
  assert.equal(out.length, 1);
  assert.equal((out[0] as { type: string }).type, "buttons");
  assert.match((out[0] as { body: string }).body, /^NIOS info\.\n\nWhich city\?\n\nTap one:\n\nStudent or parent\?$/);
  const doc = mergeOut([{ type: "text", body: "Here:" }, { type: "document", link: "https://x/y.pdf", filename: "b.pdf" }] as never);
  assert.equal(doc.length, 2);                                        // documents stay separate
});

test("168: AI gets no personal data and says when it can't answer", () => {
  assert.equal(scrub("I am Riya, 98111 22222, riya@gmail.com"), "I am Riya, [number], [email]");
  const sys = aiPrompt([{ title: "CPL eligibility", content: "Class 12 with Physics and Maths." }], "9355566991");
  assert.match(sys, /ONLY the facts/);
  assert.match(sys, /same language/);
  assert.match(sys, /Class 12 with Physics and Maths/);
  assert.equal(aiAnswer("NO_ANSWER"), null);
  assert.equal(aiAnswer("<think>hmm</think> Haan, CPL ke liye 12th mein Physics aur Maths zaroori hai."), "Haan, CPL ke liye 12th mein Physics aur Maths zaroori hai.");
  assert.equal(aiAnswer(""), null);
});

test("171: the AI says which answers it used; the prompt names the profile and numbers each answer", () => {
  const kb = [{ id: "a", title: "Location", content: "Delhi office.", category: "Location" },
    { id: "b", title: "CPL eligibility", content: "12th with Physics and Maths.", category: "Eligibility", questions: ["Who can do CPL?"] }];
  const sys = aiPrompt(kb, "9355566991", "Book My Charter");
  assert.match(sys, /for Book My Charter/);
  assert.match(sys, /\[K2\] Eligibility: CPL eligibility\nAsked as: Who can do CPL\?/);
  assert.match(sys, /USED:/);
  const r = aiParse("12th mein Physics aur Maths chahiye.\nUSED: K2", kb);
  assert.equal(r.text, "12th mein Physics aur Maths chahiye.");
  assert.deepEqual(r.used.map((k) => k.id), ["b"]);
  assert.deepEqual(aiParse("Our office is in Delhi.\n**USED:** K1, K9, k1", kb).used.map((k) => k.id), ["a"]);   // unknown and repeated ignored
  assert.equal(aiParse("NO_ANSWER\nUSED:", kb).text, null);
  assert.equal(aiParse("Plain answer without a used line.", kb).text, "Plain answer without a used line.");
  assert.equal(aiAnswer("Hi there.\nUSED: K1"), "Hi there.");
});

test("172: the Database is read first; no USED line asked when there are no separate answers", () => {
  const sys = aiPrompt([], "9355566991", "We One Aviation", "Ground classes are online and in Dwarka.");
  assert.match(sys, /DATABASE:\nGround classes are online and in Dwarka\./);
  assert.doesNotMatch(sys, /USED:/);
  assert.doesNotMatch(sys, /KNOWLEDGE:/);
  assert.match(sys, /no fake urgency/);
  assert.ok(sys.indexOf("DATABASE:") > sys.indexOf("ONLY the facts"));
  assert.equal(aiParse("Haan, online batch bhi hai.", []).text, "Haan, online batch bhi hai.");
});

test("173: a refused Meta key is not retried and raises one clear alert", () => {
  assert.equal(classify(400, 10).retry, false);
  assert.equal(classify(400, 200).retry, false);
  const [p] = pushesFor([{ id: 1, kind: "meta_key_problem", conversation_id: null, name: null, detail: { code: 10 } } as never]);
  assert.match(p.title, /renew the Meta key/);
  assert.match(p.body, /Generate token/);
});
