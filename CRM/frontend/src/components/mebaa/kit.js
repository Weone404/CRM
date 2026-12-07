// MEBAA: data helpers shared by every MEBAA screen.
//   rpc()        api_mebaa_* functions (migration 159) with a time limit and plain-language errors (adsKit)
//   mebaaFn()    the crm-mebaa Edge Function (sending, mailbox check, reply check)
//   cache        the last board is kept on this device, so the page opens at once and works on weak show Wi-Fi
//   queue        notes, meetings and stage changes made offline wait here and are sent on reconnect or Refresh
import { supabase, SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from '../../backend/supabaseClient';
import { rpc } from '../adsKit';
export { rpc, run, Btn, Spinner, friendly, useLoad } from '../adsKit';

export async function mebaaFn(action, body = {}, { timeout = 60000 } = {}) {
  const { data } = await supabase.auth.getSession();
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeout);
  try {
    const res = await fetch(`${SUPABASE_URL}/functions/v1/crm-mebaa`, {
      method: 'POST', signal: ctl.signal,
      headers: { 'Content-Type': 'application/json', apikey: SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${data.session?.access_token || ''}` },
      body: JSON.stringify({ action, ...body }),
    });
    const out = await res.json().catch(() => ({}));
    if (!res.ok) {
      const msg = out.detail || (res.status === 404 ? 'The MEBAA mail service is not deployed yet (crm-mebaa)' : `Request failed (${res.status})`);
      throw Object.assign(new Error(msg), { status: res.status });
    }
    return out;
  } catch (e) {
    if (e?.name === 'AbortError') throw Object.assign(new Error('The mail server is taking too long. Try again.'), { status: 0 });
    if (e?.status === undefined && /fetch|network|load failed/i.test(String(e?.message))) {
      throw Object.assign(new Error('No internet connection. Try again when you are back online.'), { status: 0, offline: true });
    }
    throw e;
  } finally { clearTimeout(t); }
}

// ---------------------------------------------------------------- words and colours
export const STAGES = [
  { id: 'to_email', label: 'To email', tone: 'gray' },
  { id: 'emailed', label: 'Emailed', tone: 'blue' },
  { id: 'replied', label: 'Replied', tone: 'purple' },
  { id: 'meeting', label: 'Meeting', tone: 'orange' },
  { id: 'proposal', label: 'Proposal', tone: 'teal' },
  { id: 'signed', label: 'Signed', tone: 'green' },
  { id: 'not_interested', label: 'Not interested', tone: 'red' },
];
export const STAGE = Object.fromEntries(STAGES.map((s) => [s.id, s]));
// Replied: a reply was found, or it was moved to Replied (or on to a meeting, proposal or signed after our email).
export const isReplied = (c) => !!c.last_reply_at || c.stage === 'replied' || (!!c.first_sent_at && ['meeting', 'proposal', 'signed'].includes(c.stage));
export const TONES = {
  gray: ['rgba(118,118,128,0.12)', '#3A3A3C'], blue: ['rgba(10,99,206,0.10)', '#0A63CE'], purple: ['rgba(142,59,184,0.10)', '#7B2FA8'],
  orange: ['rgba(255,149,0,0.14)', '#9A4F00'], teal: ['rgba(0,128,128,0.10)', '#006B6B'], green: ['rgba(52,199,89,0.14)', '#1B7A35'],
  red: ['rgba(255,59,48,0.10)', '#B3261E'],
};
export const KIND = { first: 'First email', followup1: 'Follow-up 1', followup2: 'Follow-up 2', manual: 'Sent again' };

export const CHIPS = [
  { id: 'all', label: 'All', test: () => true },
  { id: 'today', label: 'Send today', test: (c) => c.priority === 'A' },
  { id: 'setup', label: 'Setup', test: (c) => /Setup/.test(c.tier || '') },
  { id: 'sell', label: 'Sell via us', test: (c) => /Sell/.test(c.tier || '') },
  { id: 'support', label: 'Support', test: (c) => /Support/.test(c.tier || '') },
  { id: 'relationship', label: 'Relationship', test: (c) => /Relationship/.test(c.tier || '') },
  { id: 'noemail', label: 'Missing email', test: (c) => !c.contact_email },
  { id: 'replied', label: 'Replied', test: (c) => isReplied(c) },
  { id: 'check', label: 'Check industry', test: (c) => c.industry_checked === false },
];

// Industry groups (migration 160). Each industry has a tier with one of these labels.
export const GROUPS = [
  { tier: 'A – Setup', label: 'Setup in India', hint: 'We set up their India business' },
  { tier: 'B – Sell via us', label: 'Sell via us', hint: 'We represent and sell for them first' },
  { tier: 'C – Support', label: 'Support', hint: 'We support their India work' },
  { tier: 'D – Relationship', label: 'Relationship', hint: 'Tailored partnership' },
];
export const industryMap = (board) => new Map((board?.industries || []).map((i) => [i.key, i]));

// ---------------------------------------------------------------- dates (show = Dubai time, follow-ups = India time)
export const SHOW_DAYS = ['2026-12-08', '2026-12-09', '2026-12-10'];
const ymd = (tz, d = new Date()) => new Intl.DateTimeFormat('en-CA', { timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit' }).format(d);
export const todayDubai = () => ymd('Asia/Dubai');
export const todayIst = () => ymd('Asia/Kolkata');
export const nowDubaiHM = () => new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Dubai', hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date());
export const dayLabel = (d) => (d ? new Date(`${d}T00:00:00Z`).toLocaleDateString('en-GB', { timeZone: 'UTC', weekday: 'short', day: 'numeric', month: 'short' }) : '');
export const timeLabel = (hm) => {
  if (!hm) return '';
  const [h, m] = hm.split(':').map(Number);
  return `${((h + 11) % 12) + 1}:${String(m).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}`;
};
export const when = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }) : '');
export const ago = (iso) => {
  if (!iso) return '';
  const s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return `${Math.floor(s / 86400)} d ago`;
};

// Follow-up waiting today or earlier (India date), not sent, still at "Emailed".
export function dueFollowup(c, today = todayIst()) {
  if (c.stage !== 'emailed' || c.do_not_contact || !c.first_sent_at || !c.contact_email) return null;
  if (c.followup1_due && !c.followup1_sent_at && c.followup1_due <= today) return 'followup1';
  if (c.followup2_due && !c.followup2_sent_at && c.followup2_due <= today) return 'followup2';
  return null;
}
export const canFirst = (c) => !!c.contact_email && !c.do_not_contact && !c.first_sent_at;

// ---------------------------------------------------------------- device cache + offline queue
const CACHE = 'mebaa.board.v1';
const QUEUE = 'mebaa.queue.v1';
const read = (k, d) => { try { return JSON.parse(localStorage.getItem(k)) ?? d; } catch { return d; } };
const write = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* storage full or blocked */ } };
export const loadCache = () => read(CACHE, null);
export const saveCache = (b) => write(CACHE, b);
export const queued = () => read(QUEUE, []);
const setQueue = (q) => { write(QUEUE, q); try { window.dispatchEvent(new CustomEvent('mebaa-queue', { detail: q.length })); } catch { /* old browser */ } };

export const isNetErr = (e) => !navigator.onLine || /internet|could not be reached|taking too long|Failed to fetch|Load failed/i.test(String(e?.message || e));

// Run a change now; if there is no connection, keep it on this phone and say so.
// op: {fn, args, label} — label is what the person sees if it is later dropped.
export async function saveOrQueue(op) {
  if (navigator.onLine) {
    try { return { ok: true, data: await rpc(op.fn, op.args) }; } catch (e) { if (!isNetErr(e)) throw e; }
  }
  setQueue([...queued(), { ...op, id: crypto.randomUUID?.() || String(Date.now()), at: new Date().toISOString() }]);
  return { ok: true, queued: true };
}

// Send everything waiting. A change that clashes with a newer change on the server is dropped and reported.
export async function flushQueue() {
  const q = queued();
  if (!q.length || !navigator.onLine) return { sent: 0, dropped: [], left: q.length };
  let sent = 0; const dropped = []; const left = [];
  const touched = new Set();                 // companies already changed by an earlier queued step of this phone
  for (let i = 0; i < q.length; i++) {
    const op = q[i];
    const cid = op.fn === 'api_mebaa_company_save' ? op.args?.p_id : null;
    const args = cid && touched.has(cid) ? { ...op.args, p_expected: null } : op.args;
    try { await rpc(op.fn, args); sent++; if (cid) touched.add(cid); } catch (e) {
      if (isNetErr(e)) { left.push(...q.slice(i)); break; }
      dropped.push({ label: op.label, reason: String(e.message || e) });
    }
  }
  setQueue(left);
  return { sent, dropped, left: left.length };
}

// CSV of what the list shows (opens in Excel).
export function toCsv(rows, cols) {
  const esc = (v) => { const s = v === null || v === undefined ? '' : String(v); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s; };
  return [cols.map((c) => esc(c.label)).join(','), ...rows.map((r) => cols.map((c) => esc(c.get(r))).join(','))].join('\n');
}
export function download(name, text) {
  const url = URL.createObjectURL(new Blob(['﻿' + text], { type: 'text/csv;charset=utf-8' }));
  const a = Object.assign(document.createElement('a'), { href: url, download: name });
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}
