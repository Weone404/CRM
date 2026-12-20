// Shared data for the one Leads list (api_leads_hub, migration 152) and Home: every lead from every source,
// each with its status line. One fetch is shared by Home and Leads, and kept for 20 seconds.
import { useCallback, useEffect, useState } from 'react';
import { rpc } from '../adsKit';
import { whenIso } from '../../utils/leadPlan';
import { livePoll } from '../../utils/liveGate';

let cache = null; let cachedAt = 0; let inflight = null;
const subs = new Set();

export function loadHub(force = false) {
  if (!force && cache && Date.now() - cachedAt < 20000) return Promise.resolve(cache);
  if (inflight) return inflight;
  inflight = rpc('api_leads_hub').then((d) => {
    cache = { max: d?.max_attempts || 3, canInvalid: Boolean(d?.can_invalid), rows: Array.isArray(d?.rows) ? d.rows : [] };
    cachedAt = Date.now();
    subs.forEach((f) => f(cache));
    return cache;
  }).finally(() => { inflight = null; });
  return inflight;
}

export function useLeadsHub(refreshKey, enabled = true) {
  const [data, setData] = useState(cache);
  const [error, setError] = useState('');
  const reload = useCallback((force = true) => loadHub(force).then(() => setError(''), (e) => setError(e.message || 'Could not load leads')), []);
  useEffect(() => { subs.add(setData); return () => { subs.delete(setData); }; }, []);
  useEffect(() => { if (enabled) reload(Boolean(cache)); }, [refreshKey, enabled]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (!enabled) return undefined;
    const stop = livePoll(() => reload(true), 60000);
    const f = () => reload(false);
    window.addEventListener('focus', f);
    return () => { stop(); window.removeEventListener('focus', f); };
  }, [reload, enabled]);
  return { data, error, reload };
}

// IST day helpers
const ymd = (t) => new Date(t).toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' });
export const isTodayIst = (iso) => Boolean(iso) && ymd(iso) === ymd(Date.now());
const isOverdue = (iso, hasTime) => {
  if (!iso) return false;
  if (hasTime === false) return ymd(iso) < ymd(Date.now());
  return Date.parse(iso) < Date.now() - 5 * 60000;
};
const ago = (iso) => {
  const m = Math.max(0, Math.round((Date.now() - Date.parse(iso)) / 60000));
  return m < 60 ? `${m} min` : m < 1440 ? `${Math.round(m / 60)} h` : `${Math.round(m / 1440)} d`;
};
const INVALID = { not_enquired: 'never enquired', wrong_number: 'wrong number', spam: 'spam', duplicate: 'duplicate', test: 'test' };

// Colours mean the same everywhere: red overdue/invalid, orange retry, blue call back, green interested, amber new, grey closed.
export const TONES = {
  red: { dot: '#E5484D', bg: '#FDEEEE', ink: '#A42219' },
  orange: { dot: '#FF9500', bg: '#FFF5E8', ink: '#8A4B00' },
  blue: { dot: '#0A84FF', bg: '#EEF5FF', ink: '#0A57B5' },
  green: { dot: '#30B653', bg: '#ECF8EF', ink: '#17662F' },
  amber: { dot: '#F5A524', bg: '#FFF8E6', ink: '#7A5200' },
  grey: { dot: '#AEAEB2', bg: '#F4F4F6', ink: '#48484A' },
};

// The one line every card shows: what the lead is now, and what happens next.
export function statusLine(r, max = 3) {
  const charter = r.segment === 'charter';
  const demoNext = r.demo_at && (!r.next_at || Date.parse(r.demo_at) <= Date.parse(r.next_at));
  const nextIso = demoNext ? r.demo_at : r.next_at;
  const nextHas = demoNext ? r.demo_has_time !== false : r.next_has_time !== false;
  const nextWhat = demoNext ? `Demo ${r.demo_mode === 'online' ? 'online' : 'at the institute'}` : '';
  const overdue = ['callback', 'not_reachable', 'interested', 'contacted', 'new'].includes(r.state) && isOverdue(nextIso, nextHas);
  const dueToday = !overdue && isTodayIst(nextIso);
  const when = nextIso ? whenIso(nextIso, nextHas) : '';
  let tone; let title; let sub;
  switch (r.state) {
    case 'invalid': tone = 'red'; title = `Invalid · ${INVALID[r.invalid_reason] || 'not a real enquiry'}`; sub = 'Reopens if they enquire again'; break;
    case 'customer': tone = 'green'; title = r.label || (r.segment === 'legal' ? 'Matter accepted' : charter ? 'Booking confirmed' : 'Admission done'); sub = r.segment === 'legal' ? 'Client' : 'Customer'; break;
    case 'not_interested': tone = 'grey'; title = `Not interested${r.lost_reason ? ` · ${r.lost_reason}` : ''}`; sub = 'Closed · reopens if they enquire again'; break;
    case 'unreachable': tone = 'grey'; title = `Unreachable after ${max} tries`; sub = 'Reopens if they enquire again'; break;
    case 'not_reachable': tone = 'orange'; title = `Not reachable · ${r.attempts || 1} of ${max} tries`; sub = when ? `Next try ${when}` : 'No retry planned'; break;
    case 'callback': tone = 'blue'; title = 'Call back'; sub = when ? `${when}${r.next_reason ? ` · ${r.next_reason}` : ''}` : 'Pick a time'; break;
    case 'interested': tone = 'green'; title = r.label || `Interested${r.course ? ` · ${r.course}` : ''}`; sub = when ? `${nextWhat || 'Follow-up'} ${when}` : 'No next step yet'; break;
    case 'contacted': tone = 'blue'; title = 'Contacted'; sub = when ? `Next call ${when}` : 'No next step yet'; break;
    default: tone = 'amber'; title = 'New · not called yet'; sub = `Waiting ${ago(r.created_at)}`;
  }
  if (r.quarantined) { tone = 'grey'; title = 'Quarantined'; sub = 'Check it before calling'; }
  if (overdue) sub = `Was due ${when}`;
  return { tone, title, sub, overdue, dueToday, nextIso };
}

// Order: overdue first, then due today by time, then new, then the rest newest first.
export function rank(r, s) {
  if (s.overdue) return [0, Date.parse(s.nextIso) || 0];
  if (s.dueToday) return [1, Date.parse(s.nextIso) || 0];
  if (r.state === 'new' && !r.quarantined) return [2, -Date.parse(r.created_at)];
  return [3, -Date.parse(r.created_at)];
}

export const digits = (s) => String(s || '').replace(/\D/g, '');
export const phone10 = (s) => digits(s).slice(-10);
// Full international number (no +): +91 98xxx, 98xxx (10 digits), 098xxx, 9198xxx and foreign +971… all work.
export const intl = (s) => {
  const raw = String(s || '').trim(); const d = digits(raw);
  if (!d) return '';
  if (raw.startsWith('+') || raw.startsWith('00')) return raw.startsWith('00') ? d.slice(2) : d;
  if (d.length === 10) return `91${d}`;
  if (d.length === 11 && d[0] === '0') return `91${d.slice(1)}`;
  return d;
};
export const showPhone = (s) => { const n = intl(s); return n.startsWith('91') && n.length === 12 ? `${n.slice(2, 7)} ${n.slice(7)}` : (n ? `+${n}` : ''); };
export const waHref = (s) => { const n = intl(s); return n ? `https://wa.me/${n}` : null; };
export const telHref = (s) => { const n = intl(s); return n ? `tel:+${n}` : null; };

// Where a website / JustDial / walk-in lead came from, in words (same rules as crm_private.lead_source_key, migration 157).
const FORM = { popup: 'pop-up form', 'contact-page': 'contact form', website: 'enquiry form' };
export function organicSource(l) {
  const src = String(l?.utm_source || '').trim(); const med = String(l?.utm_medium || '').trim(); const camp = String(l?.utm_campaign || '').trim();
  const manual = med.toLowerCase() === 'manual';
  if (/^justdial/i.test(src)) return { key: 'justdial', label: 'JustDial', detail: manual ? 'JustDial enquiry · added by the team' : 'JustDial enquiry' };
  if (/^walk/i.test(src)) return { key: 'walkin', label: 'Walk-in', detail: 'Walk-in enquiry · added by the team' };
  if (manual) return { key: 'manual', label: src || 'Added by team', detail: `${src || 'Enquiry'} · added by the team` };
  const page = [camp, med].find((x) => x.startsWith('/'));
  const form = FORM[med.toLowerCase()];
  const site = !src || /^website$/i.test(src) ? 'Website' : src;
  return { key: 'website', label: site, detail: [site, form && `${form}${page ? ` on ${page}` : ''}`, !form && page ? `page ${page}` : null].filter(Boolean).join(' · ') };
}
