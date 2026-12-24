// FlightBridge Inbox in plain words (browser side of migration 192). Same rules as backend/flightbridge_inbox.py:
// which box a message is in, simple tags, the school's own words without the quoted history, a one-line summary,
// and for emails that never arrived, which address failed and why. No database access here.

export const BOXES = ['replies', 'auto', 'bounces'];

const LABELS = {
  positive_interest: 'Interested', meeting_request: 'Wants a meeting', student_volume: 'Asks about student numbers',
  commercial_terms: 'Asks about price or terms', regulatory_question: 'Asks about rules or licences',
  profile_request: 'Wants more details', not_interested: 'Not interested', negative: 'Not interested',
  unsubscribe: 'Asked to stop emails', acknowledgement: 'Said thanks', auto_reply: 'Out of office',
  email_delivery_issue: 'Not delivered',
};
const SUMMARY = {
  positive_interest: "They're interested in working with you.",
  meeting_request: "They'd like to set up a call or meeting.",
  student_volume: 'They want to know how many students you could send.',
  commercial_terms: "They're asking about price, fees or partnership terms.",
  regulatory_question: "They're asking about licences, approvals or rules.",
  profile_request: 'They want more details about We One Aviation.',
  not_interested: "They're not interested right now.",
  negative: "They're not interested right now.",
  unsubscribe: 'They asked not to be emailed again.',
  acknowledgement: 'They said thanks and received your email.',
};
const TAG_ORDER = ['positive_interest', 'meeting_request', 'student_volume', 'commercial_terms', 'regulatory_question',
  'profile_request', 'not_interested', 'negative', 'unsubscribe', 'acknowledgement'];

const list = (v) => (Array.isArray(v) ? v : []);

export function boxOf(isBounce, isAutoReply) {
  if (isBounce) return 'bounces';
  if (isAutoReply) return 'auto';
  return 'replies';
}

export function tags(intent, signals, isUnsubscribe = false, limit = 3, box = 'replies') {
  if (box === 'auto') return ['Automatic reply'];
  if (box === 'bounces') return ['Not delivered'];
  const keys = [];
  if (isUnsubscribe) keys.push('unsubscribe');
  if (intent) keys.push(intent);
  const sig = list(signals);
  for (const k of TAG_ORDER) if (sig.includes(k)) keys.push(k);
  const out = [];
  for (const k of keys) {
    const lab = LABELS[k];
    if (lab && !out.includes(lab) && k !== 'auto_reply' && k !== 'email_delivery_issue') out.push(lab);
  }
  if (out.includes('Interested') && out.length > 1 && out[0] !== 'Interested') {
    out.splice(out.indexOf('Interested'), 1);
    out.splice(1, 0, 'Interested');
  }
  const cut = out.slice(0, limit);
  return cut.length ? cut : ['Reply'];
}

const QUOTE_START = /^(on .{3,200}wrote:?\s*$|-{2,}\s*original message\s*-{2,}|_{5,}\s*$|from:\s.+|sent from my \w+|\[cid:|>)/i;

export function ownWords(body, limit = 4000) {
  if (!body) return '';
  const lines = String(body).replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
  const kept = [];
  for (let i = 0; i < lines.length; i++) {
    const s = lines[i].trim();
    const nxt = i + 1 < lines.length ? lines[i + 1].trim() : '';
    if (QUOTE_START.test(s) || (s.toLowerCase().startsWith('on ') && nxt.toLowerCase().endsWith('wrote:'))) {
      if (kept.length) break;
      continue;
    }
    kept.push(lines[i].replace(/\s+$/, ''));
  }
  return kept.join('\n').trim().replace(/\n{3,}/g, '\n\n').slice(0, limit);
}

export function snippet(text, n = 160) {
  let one = String(text || '').replace(/\s+/g, ' ').trim();
  one = one.replace(/^(hi|hello|hey|dear|greetings|good (morning|afternoon|evening))\b[^,!:\n]{0,60}[,!:]+\s*/i, '');
  if (one.length <= n) return one;
  const s = one.slice(0, n - 1);
  const i = s.lastIndexOf(' ');
  return `${i >= 0 ? s.slice(0, i) : s}…`;
}

export function goodQuestions(questions) {
  const out = [];
  for (const raw of list(questions)) {
    const q = String(raw).replace(/\s+/g, ' ').trim();
    if (q.includes('/') || (q.match(/[A-Za-z]{2,}/g) || []).length < 4 || q.length > 300) continue;
    if (!out.includes(q)) out.push(q);
  }
  return out.slice(0, 3);
}

export function inShort(intent, signals, isUnsubscribe = false, box = 'replies') {
  if (box === 'auto') return 'An automatic reply: their mailbox received your email.';
  if (isUnsubscribe) return SUMMARY.unsubscribe;
  const sig = list(signals);
  let first = SUMMARY[intent || ''] || null;
  const extra = [];
  if (intent !== 'positive_interest' && sig.includes('positive_interest')) extra.push('They sound interested.');
  if (!first) first = TAG_ORDER.map((k) => (sig.includes(k) ? SUMMARY[k] : null)).find(Boolean) || null;
  return [first || 'They replied to your email.', ...extra].join(' ');
}

const EMAIL = /[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;
const REASONS = [
  [/retry timeout exceeded|timed out|connection refused|could not connect|host .* not found|no route|unrouteable|domain .* not found|dns/,
    'their mail server could not be reached'],
  [/user unknown|no such user|does not exist|address not found|unknown user|recipient .* rejected|invalid recipient|5\.1\.1|mailbox unavailable|not found/,
    'this email address does not exist any more'],
  [/mailbox full|over quota|quota exceeded|5\.2\.2|insufficient storage/, 'their mailbox is full'],
  [/blocked|spam|blacklist|denied|policy|5\.7\./, 'their mail server refused it'],
];

export function bounceDetails(body, ownAddresses = []) {
  const text = String(body || '');
  const low = text.toLowerCase();
  const m = /(failed|could not be delivered|undeliverable|delivery to the following)[^\n]*\n([\s\S]{0,800})/i.exec(text);
  const scope = m ? m[2] : text;
  const own = new Set(ownAddresses.filter(Boolean).map((a) => String(a).toLowerCase()));
  let failed = null;
  for (const e of scope.match(EMAIL) || []) {
    const e2 = e.replace(/^\.+|\.+$/g, '').toLowerCase();
    if (own.has(e2) || e2.startsWith('mailer-daemon@') || e2.startsWith('postmaster@')) continue;
    failed = e2;
    break;
  }
  const hit = REASONS.find(([re]) => re.test(low));
  return { address: failed, reason: hit ? hit[1] : 'it could not be delivered' };
}

// One inbound row from api_fb_inbox_box / api_fb_inbox_message, in plain words (full keeps their whole text).
export function inboxItem(r, full = false) {
  const box = boxOf(!!r.is_bounce, !!r.is_auto_reply);
  const words = ownWords(r.body_text);
  const unsub = !!r.is_unsubscribe;
  const item = {
    id: r.id, thread_id: r.thread_id || null, box, org_id: r.org_id || null, org_name: r.org_name || null,
    country: r.country || null, from_address: r.from_address || '', subject: r.subject || null, occurred_at: r.occurred_at,
    unmatched: r.match_method === 'unmatched', seen: r.seen_at != null, done: r.done_at != null,
    tags: tags(r.intent, r.signals, unsub, 3, box), in_short: inShort(r.intent, r.signals, unsub, box),
    snippet: snippet(words), questions: goodQuestions(r.extracted_questions),
    task_id: r.task_id || null, task_status: r.task_status || null, careful: !!r.injection,
  };
  if (box === 'bounces') item.bounce = bounceDetails(r.body_text, [r.from_address]);
  if (full) item.text = box !== 'bounces' ? words : null;
  return item;
}

// The pop-up: the message, marked seen, with the earlier messages of the conversation.
export function inboxDetail(d) {
  const item = inboxItem(d.message, true);
  item.seen = true;
  item.earlier = list(d.earlier).map((x) => ({
    id: x.id, direction: x.direction, from_address: x.from_address, subject: x.subject, occurred_at: x.occurred_at,
    text: x.direction === 'outbound' ? String(x.body_text || '').slice(0, 6000) : ownWords(x.body_text),
  }));
  return item;
}
