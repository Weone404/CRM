// MEBAA mail: send through the MEBAA HIOX mailbox (SMTP, implicit TLS 465), copy the email into its Sent folder (IMAP
// APPEND, 993) and look for replies (IMAP SEARCH + BODY.PEEK, so nothing is ever marked as read).
// Own file on purpose: _shared/smtp.ts (Amazon alerts) stays untouched. Same safe encoding: RFC 2047 subject, base64 UTF-8
// parts, CR/LF removed from every header value. Supabase Edge Functions may not open ports 25 and 587.

export type Conn = { read(p: Uint8Array): Promise<number | null>; write(p: Uint8Array): Promise<number>; close(): void };
export type Connect = (host: string, port: number) => Promise<Conn>;
export interface Mailbox { host: string; username: string; password: string; fromName?: string | null; replyTo?: string | null }
export interface Outgoing { to: string; subject: string; text: string; inReplyTo?: string | null }

const enc = new TextEncoder();
const dec = new TextDecoder();
const tls: Connect = (hostname, port) => Deno.connectTls({ hostname, port });

export const b64 = (s: string) => {
  const bytes = enc.encode(s);
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin);
};
const wrap76 = (s: string) => s.replace(/.{1,76}/g, "$&\r\n");
const noCrLf = (s: string) => s.replace(/[\r\n]+/g, " ").trim();
export const encWord = (s: string) => /^[\x20-\x7e]*$/.test(s) ? s : `=?UTF-8?B?${b64(s)}?=`;
const addr = (s: string) => noCrLf(s).replace(/[<>"\s]/g, "");
const msgId = (s: string) => { const v = addr(s); return v ? (v.startsWith("<") ? v : `<${v}>`) : ""; };
export const escapeHtml = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

export class MailError extends Error {
  constructor(message: string, public auth = false) { super(message); }
}

// The whole message, plus the Message-ID it carries (stored, so follow-ups can thread under it).
export function buildMessage(box: Mailbox, out: Outgoing, now = new Date(), id = crypto.randomUUID()) {
  const from = addr(box.username);
  const domain = from.split("@")[1] || "localhost";
  const messageId = `<${id}@${domain}>`;
  const name = noCrLf(box.fromName ?? "").replace(/["<>]/g, "");
  const boundary = `b_${id.replace(/-/g, "")}`;
  const html = `<div style="font-family:Arial,Helvetica,sans-serif;font-size:14px;line-height:1.5;color:#111">${
    escapeHtml(out.text).replace(/\r?\n/g, "<br>")}</div>`;
  const reply = box.replyTo ? addr(box.replyTo) : "";
  const parent = out.inReplyTo ? msgId(out.inReplyTo) : "";
  const lines = [
    `From: ${name ? `"${encWord(name)}" ` : ""}<${from}>`,
    `To: <${addr(out.to)}>`,
    ...(reply ? [`Reply-To: <${reply}>`] : []),
    `Subject: ${encWord(noCrLf(out.subject))}`,
    `Date: ${now.toUTCString().replace("GMT", "+0000")}`,
    `Message-ID: ${messageId}`,
    ...(parent ? [`In-Reply-To: ${parent}`, `References: ${parent}`] : []),
    "MIME-Version: 1.0",
    `Content-Type: multipart/alternative; boundary="${boundary}"`,
    "",
    `--${boundary}`,
    "Content-Type: text/plain; charset=UTF-8",
    "Content-Transfer-Encoding: base64",
    "",
    wrap76(b64(out.text)),
    `--${boundary}`,
    "Content-Type: text/html; charset=UTF-8",
    "Content-Transfer-Encoding: base64",
    "",
    wrap76(b64(html)),
    `--${boundary}--`,
    "",
  ];
  return { raw: lines.join("\r\n"), messageId };
}

// A line-based reader with a timeout, shared by SMTP and IMAP.
class Wire {
  private buf = "";
  private chunk = new Uint8Array(16384);
  constructor(private conn: Conn, private ms = 20000) {}
  async until(test: (b: string) => number): Promise<string> {
    const end = Date.now() + this.ms;
    for (;;) {
      const cut = test(this.buf);
      if (cut >= 0) { const out = this.buf.slice(0, cut); this.buf = this.buf.slice(cut); return out; }
      const left = end - Date.now();
      if (left <= 0) throw new MailError("The mail server did not answer in time");
      let timer: ReturnType<typeof setTimeout> | undefined;
      const n = await Promise.race([this.conn.read(this.chunk),
        new Promise<never>((_, no) => { timer = setTimeout(() => no(new MailError("The mail server did not answer in time")), left); })])
        .finally(() => clearTimeout(timer));
      if (n === null) throw new MailError("The mail server closed the connection");
      this.buf += dec.decode(this.chunk.subarray(0, n), { stream: true });
    }
  }
  write(s: string) { return this.conn.write(enc.encode(s)); }
  close() { try { this.conn.close(); } catch { /* closed */ } }
}

// ------------------------------------------------------------------------------------------------------------- SMTP
async function smtpReply(w: Wire): Promise<{ code: number; text: string }> {
  const text = await w.until((b) => {
    const m = /(^|\r\n)\d{3}( [^\r\n]*)?\r\n/.exec(b);
    return m ? m.index + m[0].length : -1;
  });
  const last = text.trimEnd().split("\r\n").pop() ?? "";
  return { code: Number(last.slice(0, 3)), text: text.trim() };
}

async function smtpOpen(box: Mailbox, connect: Connect) {
  let conn: Conn;
  try { conn = await connect(box.host, 465); } catch (e) {
    throw new MailError(`Could not reach ${box.host}:465 (${(e as Error).name || "error"}). Check the server name.`);
  }
  const w = new Wire(conn);
  const step = async (line: string | null, ok: number[], what: string, auth = false) => {
    if (line !== null) await w.write(line + "\r\n");
    const r = await smtpReply(w);
    if (!ok.includes(r.code)) throw new MailError(`Mail server refused ${what}: ${r.code} ${r.text.split("\r\n").pop()?.slice(4, 160) ?? ""}`, auth);
    return r;
  };
  try {
    await step(null, [220], "the connection");
    await step(`EHLO ${addr(box.username).split("@")[1] || "localhost"}`, [250], "EHLO");
    await step(`AUTH PLAIN ${b64(`\0${box.username}\0${box.password}`)}`, [235], "the mailbox login (wrong address or password?)", true);
  } catch (e) { w.close(); throw e; }
  return { w, step };
}

// Login only (Settings "Check now"): nothing is sent.
export async function smtpLogin(box: Mailbox, connect: Connect = tls): Promise<void> {
  const { w } = await smtpOpen(box, connect);
  await w.write("QUIT\r\n").catch(() => 0);
  w.close();
}

export async function smtpSend(box: Mailbox, raw: string, to: string, connect: Connect = tls): Promise<void> {
  const { w, step } = await smtpOpen(box, connect);
  try {
    await step(`MAIL FROM:<${addr(box.username)}>`, [250], "the sender");
    await step(`RCPT TO:<${addr(to)}>`, [250, 251], `the address ${addr(to)}`);
    await step("DATA", [354], "DATA");
    const body = raw.split("\r\n").map((l) => (l.startsWith(".") ? "." + l : l)).join("\r\n");
    await step(`${body.endsWith("\r\n") ? body : body + "\r\n"}.`, [250], "the message");
    await w.write("QUIT\r\n").catch(() => 0);
  } finally { w.close(); }
}

// ------------------------------------------------------------------------------------------------------------- IMAP
const quote = (s: string) => `"${s.replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`;

export class Imap {
  private n = 0;
  private constructor(private w: Wire) {}
  static async open(box: Mailbox, connect: Connect = tls): Promise<Imap> {
    let conn: Conn;
    try { conn = await connect(box.host, 993); } catch (e) {
      throw new MailError(`Could not reach ${box.host}:993 (${(e as Error).name || "error"}). Check the server name.`);
    }
    const i = new Imap(new Wire(conn));
    try {
      await i.w.until((b) => { const k = b.indexOf("\r\n"); return k >= 0 ? k + 2 : -1; });
      const r = await i.cmd(`LOGIN ${quote(box.username)} ${quote(box.password)}`, true);
      if (!r.ok) throw new MailError("The mail server refused the mailbox address or password", true);
    } catch (e) { i.close(); throw e; }
    return i;
  }
  // One tagged command; returns everything the server said and whether it ended OK.
  async cmd(line: string, hide = false, literal?: string): Promise<{ ok: boolean; text: string }> {
    const tag = `m${++this.n}`;
    if (literal !== undefined) {
      const size = enc.encode(literal).length;
      await this.w.write(`${tag} ${line} {${size}}\r\n`);
      const cont = await this.w.until((b) => {
        const m = new RegExp(`(^|\\r\\n)(\\+[^\\r\\n]*|${tag} (NO|BAD)[^\\r\\n]*)\\r\\n`).exec(b);
        return m ? m.index + m[0].length : -1;
      });
      if (!/(^|\r\n)\+/.test(cont)) return { ok: false, text: cont };
      await this.w.write(literal + "\r\n");
    } else {
      await this.w.write(`${tag} ${line}\r\n`);
    }
    const text = await this.w.until((b) => {
      const m = new RegExp(`(^|\\r\\n)${tag} (OK|NO|BAD)[^\\r\\n]*\\r\\n`).exec(b);
      return m ? m.index + m[0].length : -1;
    });
    const ok = new RegExp(`(^|\\r\\n)${tag} OK`).test(text);
    if (!ok && !hide && /BAD/.test(text.split("\r\n").slice(-2).join(" "))) throw new MailError(`Mail server did not accept ${line.split(" ")[0]}`);
    return { ok, text };
  }
  // The Sent folder: the one flagged \Sent, else INBOX.Sent / Sent / Sent Items.
  async sentFolder(): Promise<string> {
    const r = await this.cmd('LIST "" "*"');
    const names: { name: string; flags: string }[] = [];
    for (const m of r.text.matchAll(/\* LIST \(([^)]*)\) (?:"[^"]*"|NIL) (?:"((?:[^"\\]|\\.)*)"|([^\r\n]+))\r\n/g)) {
      names.push({ flags: m[1], name: (m[2] ?? m[3] ?? "").replace(/\\(.)/g, "$1").trim() });
    }
    const flagged = names.find((x) => /\\Sent\b/i.test(x.flags));
    if (flagged) return flagged.name;
    for (const want of ["INBOX.Sent", "Sent", "INBOX/Sent", "Sent Items", "INBOX.Sent Items", "Sent Messages"]) {
      const hit = names.find((x) => x.name.toLowerCase() === want.toLowerCase());
      if (hit) return hit.name;
    }
    return "";
  }
  async append(folder: string, raw: string): Promise<boolean> {
    const r = await this.cmd(`APPEND ${quote(folder)} (\\Seen)`, false, raw);
    return r.ok;
  }
  // Newest message in INBOX from this address since the given time: when it arrived and its first 2000 characters.
  // EXAMINE (read-only) + BODY.PEEK: nothing is marked as read.
  async lastFrom(from: string, since: Date): Promise<{ at: Date; text: string } | null> {
    const d = since.toUTCString().split(" ");      // "Mon, 07 Dec 2026 ..." -> 07-Dec-2026
    const r = await this.cmd(`UID SEARCH SINCE ${d[1]}-${d[2]}-${d[3]} FROM ${quote(addr(from))}`);
    const uids = (/\* SEARCH([ \d]*)/.exec(r.text)?.[1] ?? "").trim().split(/\s+/).filter(Boolean).map(Number);
    for (const uid of uids.sort((a, b) => b - a).slice(0, 5)) {
      const f = await this.cmd(`UID FETCH ${uid} (INTERNALDATE BODY.PEEK[TEXT]<0.2000>)`);
      const when = /INTERNALDATE "([^"]+)"/.exec(f.text)?.[1];
      const at = when ? new Date(when.replace(/^(\d{1,2})-(\w{3})-(\d{4})/, "$2 $1 $3")) : null;
      if (!at || isNaN(at.getTime()) || at <= since) continue;
      return { at, text: f.text.slice(0, 4000) };
    }
    return null;
  }
  async examineInbox() { const r = await this.cmd("EXAMINE INBOX"); if (!r.ok) throw new MailError("Could not open the inbox"); }
  async logout() { try { await this.cmd("LOGOUT", true); } catch { /* closing anyway */ } this.close(); }
  close() { this.w.close(); }
}

// "no thanks", "unsubscribe", "not interested" in a reply: only suggests "do not contact"; a person confirms.
export function looksLikeNo(text: string): boolean {
  let t = text;
  if (/^[A-Za-z0-9+/=\r\n]{200,}$/m.test(t)) {
    try { t += " " + dec.decode(Uint8Array.from(atob(t.replace(/[^A-Za-z0-9+/=]/g, "").slice(0, 2700)), (c) => c.charCodeAt(0))); } catch { /* not base64 */ }
  }
  t = t.split(/\r?\n/).filter((l) => !/^\s*>/.test(l)).join("\n");          // drop quoted lines ("> ...")
  t = t.replace(/=\r?\n/g, "").replace(/\s+/g, " ").toLowerCase()
    .replace(/just reply "?no thanks"? and i won.t write again/g, "");        // our own follow-up text, when quoted unmarked
  // Only the reply itself, not the quoted original below it.
  const cut = t.search(/(\bon .{5,80} wrote:|-----original message-----|\bfrom: .{3,80}sent:)/);
  if (cut > 0) t = t.slice(0, cut);
  return /\b(no,? thanks?|no thank you|unsubscribe|not interested|remove me)\b/.test(t);
}
