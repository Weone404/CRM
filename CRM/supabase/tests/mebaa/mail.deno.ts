// MEBAA mail tests against a fake SMTP/IMAP server (no network). Run: deno test supabase/tests/mebaa/mail.deno.ts
import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import { buildMessage, Imap, looksLikeNo, MailError, smtpLogin, smtpSend, type Conn, type Mailbox } from "../../functions/_shared/mebaa_mail.ts";

const enc = new TextEncoder();
const dec = new TextDecoder();
const box: Mailbox = { host: "mail.test", username: "nitin@weoneaviation.in", password: "p@ss", fromName: "Capt. Nitin Rana – We One Aviation", replyTo: "" };

// A scripted server: greet first, then answer each complete client line (or literal) with handler().
class Fake implements Conn {
  out: string[] = [];
  seen: string[] = [];
  private pending = "";
  private literal = 0;
  private wake: (() => void) | null = null;
  constructor(greet: string, private handler: (line: string, f: Fake) => string | null) { this.out.push(greet); }
  async read(p: Uint8Array): Promise<number | null> {
    while (!this.out.length) await new Promise<void>((r) => (this.wake = r));
    const b = enc.encode(this.out.shift()!);
    p.set(b.subarray(0, p.length));
    if (b.length > p.length) this.out.unshift(dec.decode(b.subarray(p.length)));
    return Math.min(b.length, p.length);
  }
  async write(p: Uint8Array): Promise<number> {
    this.pending += dec.decode(p);
    for (;;) {
      if (this.literal > 0) {
        if (enc.encode(this.pending).length < this.literal + 2) break;
        const lit = this.pending.slice(0, this.literal);
        this.pending = this.pending.slice(this.literal + 2);
        this.literal = 0;
        this.seen.push("<literal>" + lit);
        const r = this.handler("<literal>" + lit, this);
        if (r) this.push(r);
        continue;
      }
      const k = this.pending.indexOf("\r\n");
      if (k < 0) break;
      const line = this.pending.slice(0, k);
      this.pending = this.pending.slice(k + 2);
      this.seen.push(line);
      const m = /\{(\d+)\}$/.exec(line);
      if (m) this.literal = Number(m[1]);
      const r = this.handler(line, this);
      if (r) this.push(r);
    }
    return p.length;
  }
  push(s: string) { this.out.push(s); this.wake?.(); this.wake = null; }
  close() {}
}

function smtpServer(opts: { authOk?: boolean } = {}) {
  let inData = false;
  const f = new Fake("220 mail.test ESMTP\r\n", (line) => {
    if (inData) { if (line === ".") { inData = false; return "250 OK queued\r\n"; } return null; }
    if (line.startsWith("EHLO")) return "250-mail.test\r\n250-AUTH PLAIN LOGIN\r\n250 SIZE 1000000\r\n";
    if (line.startsWith("AUTH PLAIN")) return opts.authOk === false ? "535 Incorrect authentication data\r\n" : "235 OK\r\n";
    if (line.startsWith("MAIL FROM")) return "250 OK\r\n";
    if (line.startsWith("RCPT TO")) return "250 OK\r\n";
    if (line === "DATA") { inData = true; return "354 go ahead\r\n"; }
    if (line === "QUIT") return "221 bye\r\n";
    return "500 ?\r\n";
  });
  return f;
}

Deno.test("buildMessage: encoded headers, threading, Message-ID returned", () => {
  const { raw, messageId } = buildMessage(box, { to: "a@b.com", subject: "Re: India – partnership\r\nBcc: x@y", text: "Hi\n.\nBye", inReplyTo: "<first@weoneaviation.in>" },
    new Date("2026-12-07T06:00:00Z"), "11111111-2222-3333-4444-555555555555");
  assertEquals(messageId, "<11111111-2222-3333-4444-555555555555@weoneaviation.in>");
  assert(raw.includes(`Message-ID: ${messageId}`));
  assert(raw.includes("In-Reply-To: <first@weoneaviation.in>\r\nReferences: <first@weoneaviation.in>"));
  assert(/^Subject: =\?UTF-8\?B\?[A-Za-z0-9+/=]+\?=$/m.test(raw), "non-ASCII subject is RFC 2047 encoded");
  assert(!/^Bcc:/m.test(raw), "CR/LF in the subject cannot add a header");
  assert(raw.includes('From: "=?UTF-8?B?'));
  assert(!/^Reply-To:/m.test(raw), "no Reply-To when not set");
});

Deno.test("smtpSend: full dialogue, dot-stuffing, ends with a lone dot", async () => {
  const f = smtpServer();
  const { raw } = buildMessage(box, { to: "a@b.com", subject: "Hi", text: "x" });
  await smtpSend(box, raw + ".hidden\r\n", "a@b.com", async () => f);
  assert(f.seen.some((l: string) => l === "MAIL FROM:<nitin@weoneaviation.in>"));
  assert(f.seen.some((l: string) => l === "RCPT TO:<a@b.com>"));
  assert(f.seen.includes("..hidden"), "a line starting with a dot is doubled");
  assert(f.seen.includes("."), "message ends with a lone dot");
});

Deno.test("smtpSend / smtpLogin: wrong password is an auth error (bulk stops)", async () => {
  const err = await assertRejects(() => smtpSend(box, "x", "a@b.com", async () => smtpServer({ authOk: false })), MailError);
  assert((err as MailError).auth);
  await smtpLogin(box, async () => smtpServer());
  const f = smtpServer();
  await smtpLogin(box, async () => f);
  assert(!f.seen.some((l: string) => l.startsWith("MAIL FROM")), "login check sends nothing");
});

function imapServer() {
  const appended: string[] = [];
  let lastTag = "";
  const f: Fake = new Fake("* OK IMAP ready\r\n", (line: string): string | null => {
    if (line.startsWith("<literal>")) { appended.push(line.slice(9)); return `${lastTag} OK APPEND completed\r\n`; }
    const [tag, cmd, ...rest] = line.split(" ");
    lastTag = tag;
    const r = rest.join(" ");
    if (cmd === "LOGIN") return r.includes('"p@ss"') ? `${tag} OK logged in\r\n` : `${tag} NO bad\r\n`;
    if (cmd === "LIST") return `* LIST (\\HasNoChildren) "." "INBOX"\r\n* LIST (\\HasNoChildren \\Sent) "." "INBOX.Sent"\r\n* LIST (\\HasNoChildren) "." "INBOX.Drafts"\r\n${tag} OK done\r\n`;
    if (cmd === "APPEND") return "+ Ready for literal data\r\n";
    if (cmd === "EXAMINE") return `* 3 EXISTS\r\n${tag} OK [READ-ONLY] done\r\n`;
    if (cmd === "UID" && rest[0] === "SEARCH") return r.includes('"ceo@airx.com"') ? `* SEARCH 7 12\r\n${tag} OK\r\n` : `* SEARCH\r\n${tag} OK\r\n`;
    if (cmd === "UID" && rest[0] === "FETCH") {
      const body = rest[1] === "12" ? "No thanks, we already have a partner in India.\r\n\r\nOn Mon wrote:\r\n> India Entry Desk" : "Happy to meet on the 9th.";
      return `* 2 FETCH (UID ${rest[1]} INTERNALDATE "08-Dec-2026 10:15:00 +0400" BODY[TEXT]<0> {${enc.encode(body).length}}\r\n${body})\r\n${tag} OK\r\n`;
    }
    if (cmd === "LOGOUT") return `* BYE\r\n${tag} OK\r\n`;
    return `${tag} BAD unknown\r\n`;
  });
  return { f, appended };
}

Deno.test("Imap: finds the Sent folder, appends as \\Seen, reads replies read-only", async () => {
  const { f, appended } = imapServer();
  const imap = await Imap.open(box, async () => f);
  assertEquals(await imap.sentFolder(), "INBOX.Sent");
  assert(await imap.append("INBOX.Sent", "Subject: x\r\n\r\nhello"));
  assertEquals(appended, ["Subject: x\r\n\r\nhello"]);
  assert(f.seen.some((l: string) => /APPEND "INBOX.Sent" \(\\Seen\) \{\d+\}$/.test(l)));
  await imap.examineInbox();
  const r = await imap.lastFrom("ceo@airx.com", new Date("2026-12-07T05:00:00Z"));
  assert(r && r.at.toISOString() === "2026-12-08T06:15:00.000Z");
  assert(looksLikeNo(r!.text), "newest reply says no thanks");
  assertEquals(await imap.lastFrom("nobody@x.com", new Date("2026-12-07T05:00:00Z")), null);
  assert(f.seen.some((l: string) => l.includes("BODY.PEEK[TEXT]")) && !f.seen.some((l: string) => /BODY\[/.test(l)), "only BODY.PEEK is used");
  assert(f.seen.some((l: string) => / EXAMINE INBOX$/.test(l)) && !f.seen.some((l: string) => / SELECT /.test(l)), "inbox opened read-only");
  const late = await imap.lastFrom("ceo@airx.com", new Date("2026-12-09T00:00:00Z"));
  assertEquals(late, null, "a reply older than the email is ignored");
  await imap.logout();
});

Deno.test("Imap: wrong password is an auth error", async () => {
  const bad = { ...box, password: "nope" };
  const err = await assertRejects(() => Imap.open(bad, async () => imapServer().f), MailError);
  assert((err as MailError).auth);
});

Deno.test("looksLikeNo: only the reply itself counts", () => {
  assert(looksLikeNo("No thanks, not for now."));
  assert(looksLikeNo("Please unsubscribe me"));
  assert(looksLikeNo("We are not interested at this time."));
  assert(!looksLikeNo("Thanks! Let's meet on the 9th at our stand."));
  assert(!looksLikeNo("Sounds good.\r\n> If this isn't relevant for you, just reply \"no thanks\" and I won't write again."));
  assert(!looksLikeNo("Sure, let's talk. If this isn't relevant for you, just reply \"no thanks\" and I won't write again."));
  assert(!looksLikeNo("Great, call me.\r\nOn Mon, 7 Dec 2026 Capt. Nitin Rana wrote:\r\nunsubscribe"));
});
