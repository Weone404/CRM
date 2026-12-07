// crm-mebaa: the MEBAA page's actions that need the mail server (signed-in staff only; every action first asks the
// database whether this person may do it, through api_mebaa_access called as them).
//   {action: "status"}                         is the mailbox set up? (view)
//   {action: "check"}                          "Check now": IMAP login + Sent folder + SMTP login, nothing sent (manage)
//   {action: "test", to}                       a short test email to an address typed in Settings (manage)
//   {action: "send", company_id, kind}         one email: first | followup1 | followup2 | manual (manage)
//   {action: "check_replies", offset}          looks for replies from 20 companies, read-only (view)
// One email per call: the page loops for bulk sending, so no call runs long. The password never leaves this function.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { admin, asUser, cors, HttpError, json } from "../_shared/ads_deno.ts";
import { buildMessage, Imap, looksLikeNo, MailError, smtpLogin, smtpSend, type Mailbox } from "../_shared/mebaa_mail.ts";

type Json = Record<string, any>;
type Access = { can_view: boolean; can_manage: boolean; employee_id: string | null };
const BUILD = "mebaa-1";
const EMAIL = /^[a-z0-9._%+'-]+@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$/i;

async function access(req: Request, manage: boolean): Promise<Access> {
  const a = await asUser(req, "api_mebaa_access") as Access;
  if (!a?.can_view) throw new HttpError(403, "You do not have access to MEBAA");
  if (manage && !a.can_manage) throw new HttpError(403, "You do not have permission to send MEBAA emails");
  return a;
}

// svc_* call that keeps the PT### status and the database's sentence for the screen.
async function svc(fn: string, args: Json = {}) {
  const { data, error } = await admin.rpc(fn, args);
  if (error) {
    const m = /^PT(\d{3})$/.exec(error.code ?? "");
    throw new HttpError(m ? Number(m[1]) : 500, m ? error.message : `${fn}: ${error.message}`);
  }
  return data;
}

async function mailbox(): Promise<{ box: Mailbox; sentFolder: string; appendToSent: boolean }> {
  const s = await svc("svc_mebaa_secrets") as Json;
  const snd = s?.sender ?? {};
  if (!snd.username || !snd.host) throw new HttpError(422, "Set up the MEBAA mailbox first (MEBAA > Settings)");
  if (!s.password) throw new HttpError(422, "Save the MEBAA mailbox password first (MEBAA > Settings)");
  return {
    box: { host: snd.host, username: snd.username, password: s.password, fromName: snd.from_name, replyTo: snd.reply_to || null },
    sentFolder: snd.sent_folder || "",
    appendToSent: s.append_to_sent !== false,
  };
}

// Copy a sent email into the Sent folder. Never fails the send: returns a warning instead.
async function copyToSent(box: Mailbox, folder: string, raw: string): Promise<string | null> {
  let imap: Imap | null = null;
  try {
    imap = await Imap.open(box);
    let f = folder;
    if (!f) { f = await imap.sentFolder(); if (f) await svc("svc_mebaa_sent_folder_save", { p_folder: f }); }
    if (!f) return "Sent, but no Sent folder was found to keep a copy";
    return (await imap.append(f, raw)) ? null : `Sent, but the copy to "${f}" was refused`;
  } catch (e) {
    return `Sent, but not copied to the Sent folder (${String((e as Error).message ?? e).slice(0, 120)})`;
  } finally { await imap?.logout(); }
}

const fail = (e: unknown) => String((e as Error)?.message ?? e).slice(0, 300);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method === "GET") return json(req, 200, { build: BUILD });
  if (req.method !== "POST") return json(req, 405, { detail: "POST only" });
  try {
    const b = await req.json().catch(() => ({})) as Json;
    switch (b.action) {
      case "status": {
        await access(req, false);
        const s = await svc("svc_mebaa_secrets") as Json;
        return json(req, 200, { build: BUILD, mailbox: s?.sender?.username || null, password_saved: !!s?.password, sent_folder: s?.sender?.sent_folder || null });
      }
      case "check": {
        await access(req, true);
        const { box } = await mailbox();
        let folder = "";
        try {
          const imap = await Imap.open(box);
          try { folder = await imap.sentFolder(); } finally { await imap.logout(); }
        } catch (e) {
          return json(req, 200, { ok: false, step: "imap", detail: e instanceof MailError && e.auth
            ? "The mail server refused the address or password (IMAP 993). Retype the password and save."
            : `Reading mail failed: ${fail(e)}` });
        }
        await svc("svc_mebaa_sent_folder_save", { p_folder: folder });
        // SMTP login only: connect, EHLO, AUTH, QUIT. Nothing is sent.
        try { await smtpLogin(box); } catch (e) {
          return json(req, 200, { ok: false, step: "smtp", detail: e instanceof MailError && e.auth
            ? "Replies can be read, but the server refused the login for sending (SMTP 465)."
            : `Replies can be read, but sending could not be checked: ${fail(e)}` });
        }
        return json(req, 200, { ok: true, sent_folder: folder || null,
          detail: `Connected: ${box.username} can send and read replies.${folder ? ` Sent copies go to "${folder}".` : " No Sent folder found: sent emails will not be copied."}` });
      }
      case "test": {
        await access(req, true);
        const to = String(b.to ?? "").trim().toLowerCase();
        if (!EMAIL.test(to)) throw new HttpError(422, "Type a valid email address for the test");
        const { box, sentFolder, appendToSent } = await mailbox();
        const { raw } = buildMessage(box, { to, subject: "MEBAA test from the CRM",
          text: "This is a test from the CRM's MEBAA section. If you can read this, sending works.\n\nWe One Aviation CRM" });
        try { await smtpSend(box, raw, to); } catch (e) {
          throw new HttpError(e instanceof MailError && e.auth ? 401 : 502, fail(e));
        }
        const warning = appendToSent ? await copyToSent(box, sentFolder, raw) : null;
        return json(req, 200, { ok: true, warning });
      }
      case "send": {
        const a = await access(req, true);
        const id = Number(b.company_id);
        const kind = String(b.kind ?? "");
        if (!Number.isFinite(id) || !["first", "followup1", "followup2", "manual"].includes(kind)) throw new HttpError(422, "Unknown company or email kind");
        const { box, sentFolder, appendToSent } = await mailbox();          // before claiming: no claim without a mailbox
        const c = await svc("svc_mebaa_claim", { p_company: id, p_kind: kind, p_by: a.employee_id }) as Json;
        const { raw, messageId } = buildMessage(box, { to: c.to, subject: c.subject, text: c.body, inReplyTo: c.in_reply_to });
        try {
          await smtpSend(box, raw, c.to);
        } catch (e) {
          const row = await svc("svc_mebaa_finish", { p_log: c.log_id, p_ok: false, p_error: fail(e) });
          return json(req, 200, { ok: false, auth: e instanceof MailError && e.auth, detail: fail(e), company: row });
        }
        const warning = appendToSent ? await copyToSent(box, sentFolder, raw) : null;
        const row = await svc("svc_mebaa_finish", { p_log: c.log_id, p_ok: true, p_message_id: messageId, p_warning: warning });
        return json(req, 200, { ok: true, warning, company: row });
      }
      case "check_replies": {
        await access(req, false);
        const offset = Math.max(0, Number(b.offset) || 0);
        const t = await svc("svc_mebaa_reply_targets", { p_offset: offset, p_limit: 20 }) as Json;
        const items = (t?.items ?? []) as Json[];
        if (!items.length) return json(req, 200, { done: true, total: t?.total ?? 0, next: null, found: 0 });
        const { box } = await mailbox();
        const found: Json[] = [];
        let imap: Imap;
        try { imap = await Imap.open(box); } catch (e) { throw new HttpError(e instanceof MailError && e.auth ? 401 : 502, fail(e)); }
        try {
          await imap.examineInbox();
          for (const it of items) {
            const after = new Date(it.seen && new Date(it.seen) > new Date(it.after) ? it.seen : it.after);
            const r = await imap.lastFrom(it.email, after);
            if (r) found.push({ id: it.id, at: r.at.toISOString(), no: looksLikeNo(r.text) });
          }
        } finally { await imap.logout(); }
        const n = found.length ? await svc("svc_mebaa_reply_found", { p_items: found }) : 0;
        const next = offset + items.length < (t.total ?? 0) ? offset + items.length : null;
        return json(req, 200, { done: next === null, total: t.total, next, found: n });
      }
      default:
        return json(req, 400, { detail: "Unknown action" });
    }
  } catch (e) {
    if (e instanceof HttpError) return json(req, e.status, { detail: e.message });
    console.error("crm-mebaa", e);
    return json(req, 500, { detail: "Something went wrong. Try again." });
  }
});
