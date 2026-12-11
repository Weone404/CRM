// Tenders: data helpers and words shared by every Tenders screen.
//   rpc()      api_td_* functions (migration 161) with a time limit and plain-language errors (adsKit)
//   tdFn()     the tenderdetail-sync Edge Function ("Refresh now")
import { supabase, SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from '../../backend/supabaseClient';
export { rpc, friendly } from '../adsKit';

export const tdFn = (action, body = {}, opts = {}) => edgeFn('tenderdetail-sync', action, body, opts);
export const avFn = (action, body = {}, opts = {}) => edgeFn('aviation-auctions', action, body, opts);   // migration 165

async function edgeFn(fn, action, body = {}, { timeout = 30000 } = {}) {
  const { data } = await supabase.auth.getSession();
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeout);
  try {
    const res = await fetch(`${SUPABASE_URL}/functions/v1/${fn}`, {
      method: 'POST', signal: ctl.signal,
      headers: { 'Content-Type': 'application/json', apikey: SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${data.session?.access_token || ''}` },
      body: JSON.stringify({ action, ...body }),
    });
    const out = await res.json().catch(() => ({}));
    if (!res.ok) throw Object.assign(new Error(out.detail || `Request failed (${res.status})`), { status: res.status });
    return out;
  } catch (e) {
    if (e?.name === 'AbortError') throw new Error('This is taking too long. Try again.');
    throw e;
  } finally { clearTimeout(t); }
}

export const TONES = {
  gray: ['rgba(118,118,128,0.12)', '#4A4A50'], blue: ['rgba(10,99,206,0.10)', '#0A63CE'], green: ['rgba(52,199,89,0.14)', '#1E7B34'],
  orange: ['rgba(255,149,0,0.14)', '#A35A00'], red: ['rgba(255,59,48,0.12)', '#B3261E'], purple: ['rgba(175,82,222,0.12)', '#7A2FA6'],
  teal: ['rgba(48,176,199,0.14)', '#16697A'],
};
export const STAGES = [
  { id: 'new', label: 'New', tone: 'gray' },
  { id: 'reviewing', label: 'Reviewing', tone: 'blue' },
  { id: 'interested', label: 'Interested', tone: 'purple' },
  { id: 'preparing_bid', label: 'Preparing bid', tone: 'orange' },
  { id: 'submitted', label: 'Submitted', tone: 'teal' },
  { id: 'won', label: 'Won', tone: 'green' },
  { id: 'lost', label: 'Lost', tone: 'red' },
  { id: 'skipped', label: 'Skipped', tone: 'gray' },
];
export const STAGE = Object.fromEntries(STAGES.map((s) => [s.id, s]));
export const SORTS = [
  { value: 'closing', label: 'Closing soonest' }, { value: 'value_desc', label: 'Value: high to low' },
  { value: 'value_asc', label: 'Value: low to high' }, { value: 'newest', label: 'Newest first' },
];
export const WITHIN = [
  { value: '', label: 'Any closing date' }, { value: '0', label: 'Closing today' }, { value: '2', label: 'Within 2 days' },
  { value: '7', label: 'Within 7 days' }, { value: '30', label: 'Within 30 days' },
];
export const RUN_STATUS = {
  ok: ['Synced', 'green'], partial: ['Partly synced', 'orange'], running: ['Running', 'blue'], parser_error: ['Layout changed', 'red'],
  login_failed: ['Sign-in failed', 'red'], blocked: ['Blocked by site', 'red'], error: ['Failed', 'red'], skipped: ['Nothing to do', 'gray'],
};

export const inr = (n) => (n === null || n === undefined || n === '' ? null
  : Number(n) >= 1e7 ? `₹${(Number(n) / 1e7).toFixed(2).replace(/\.?0+$/, '')} Cr`
    : Number(n) >= 1e5 ? `₹${(Number(n) / 1e5).toFixed(2).replace(/\.?0+$/, '')} L`
      : `₹${Number(n).toLocaleString('en-IN')}`);
export const valueLabel = (t) => inr(t.value_inr) || (t.value_text && !/ref\.?\s*doc/i.test(t.value_text) ? t.value_text : 'In documents');
export const dateLabel = (d) => (d ? new Date(`${d}T00:00:00Z`).toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '');
export const when = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }) : '');
export function daysLeft(t) {
  if (t.days_left === null || t.days_left === undefined) return { text: 'Date in documents', cls: '' };
  const d = Number(t.days_left);
  if (d < 0) return { text: 'Closed', cls: '' };
  return { text: d === 0 ? 'Closes today' : d === 1 ? '1 day left' : `${d} days left`, cls: d < 2 ? 'is-red' : d < 7 ? 'is-amber' : '' };
}

export function toCsv(rows) {
  const cols = [
    ['TDR', (r) => r.tdr], ['Title', (r) => r.title], ['Authority', (r) => r.authority], ['City', (r) => r.city], ['State', (r) => r.state],
    ['Tender no', (r) => r.tender_no], ['Value (INR)', (r) => r.value_inr ?? ''], ['Value', (r) => r.value_text], ['EMD', (r) => r.emd],
    ['Closing date', (r) => r.closing_date], ['Days left', (r) => r.days_left], ['Stage', (r) => STAGE[r.stage]?.label || r.stage],
    ['Assigned to', (r) => r.assignee || ''], ['Category', (r) => r.category || ''],
  ];
  const esc = (v) => { const s = v === null || v === undefined ? '' : String(v); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s; };
  return [cols.map((c) => esc(c[0])).join(','), ...rows.map((r) => cols.map((c) => esc(c[1](r))).join(','))].join('\n');
}
export function download(name, text) {
  const url = URL.createObjectURL(new Blob(['﻿' + text], { type: 'text/csv;charset=utf-8' }));   // BOM: Excel reads ₹ and Hindi names
  const a = Object.assign(document.createElement('a'), { href: url, download: name });
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

export const KIND_LABEL = { pdf: 'PDF', sheet: 'Excel', doc: 'Word', web: 'Web page', zip: 'ZIP', image: 'Image', other: 'File' };

// Group for the list when sorted by closing date.
export function closingGroup(t) {
  if (t.days_left === null || t.days_left === undefined) return 'Closing date in documents';
  const d = Number(t.days_left);
  if (d < 0) return 'Closed';
  if (d === 0) return 'Closing today';
  if (d <= 7) return 'This week';
  if (d <= 30) return 'This month';
  return 'Later';
}

// Text for WhatsApp / messages.
export function shareText(t) {
  const d = daysLeft(t);
  return [
    `*${t.title}*`,
    [t.authority, [t.city, t.state].filter(Boolean).join(', ')].filter(Boolean).join(' · '),
    `Value: ${valueLabel(t)}${t.emd ? ` · EMD: ${t.emd}` : ''}`,
    t.closing_date ? `Closes: ${dateLabel(t.closing_date)} (${d.text})` : 'Closing date: in documents',
    `TDR ${t.tdr}${t.tender_no ? ` · ${t.tender_no}` : ''}`,
    `${window.location.origin}/#/tenders?tdr=${t.tdr}`,
  ].filter(Boolean).join('\n');
}

// Files from tenderfiles.com come as downloads (application/octet-stream), so each link saves a file without leaving the CRM.
// The browser may ask once to allow several downloads.
export async function downloadAll(docs) {
  for (const doc of docs) {
    if (!doc.url) continue;
    const a = Object.assign(document.createElement('a'), { href: doc.url, rel: 'noopener noreferrer', download: doc.name || '' });
    document.body.appendChild(a); a.click(); a.remove();
    await new Promise((r) => setTimeout(r, 700));
  }
}
