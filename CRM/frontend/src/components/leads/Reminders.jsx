// Call-back and demo reminders, 10 minutes before (anywhere in the CRM, while it is open).
//   A dark bar at the top with Call now, Open, Snooze 10 min; plus a browser alert and a short sound when allowed.
//   Each reminder fires once across all open tabs (shared through localStorage); Snooze brings it back in 10 minutes.
//   The list comes from the server at most every 5 minutes (10 when the tab is hidden), shared by all tabs;
//   the 10-minute check itself runs on this device every 30 seconds, so reminders stay on time without network.
import { useCallback, useEffect, useState } from 'react';
import { rpc } from '../adsKit';
import { navigate } from '../../utils/route';
import { telHref } from './hub';
import './leads.css';

const LEAD_MIN = 10;
const KEY = 'crm:reminders';
const read = () => { try { return JSON.parse(localStorage.getItem(KEY) || '{}'); } catch { return {}; } };
const write = (m) => { try { localStorage.setItem(KEY, JSON.stringify(m)); } catch { /* private mode: in-tab only */ } };
const keyOf = (x) => `${x.type}:${x.id}:${x.at}`;
const TIME = new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', hour: 'numeric', minute: '2-digit' });

const FEED = 'crm:today-cache';
let mem = null;   // same list when localStorage is unavailable (private mode)
const readFeed = () => { try { return JSON.parse(localStorage.getItem(FEED) || 'null') || mem; } catch { return mem; } };
// Home's Today list also fills this, so a fresh load there saves the reminders a request.
export const primeToday = (items) => { mem = { at: Date.now(), items }; try { localStorage.setItem(FEED, JSON.stringify(mem)); } catch { /* in-tab only */ } };
async function todayItems() {
  const c = readFeed();
  const maxAge = (typeof document !== 'undefined' && document.visibilityState === 'visible' ? 5 : 10) * 60000;
  if (c && Array.isArray(c.items) && Date.now() - c.at < maxAge) return c.items;
  const x = await rpc('api_leads_today');
  const items = Array.isArray(x) ? x : [];
  primeToday(items);
  return items;
}

export const reminderPermission = () => (typeof window !== 'undefined' && 'Notification' in window ? Notification.permission : 'unsupported');
export async function askReminders() {
  try { return 'Notification' in window ? await Notification.requestPermission() : 'unsupported'; } catch { return reminderPermission(); }
}

function chime() {
  try {
    const A = window.AudioContext || window.webkitAudioContext;
    if (!A) return;
    const ctx = new A();
    [[880, 0], [1175, 0.18]].forEach(([f, t]) => {
      const o = ctx.createOscillator(); const g = ctx.createGain();
      o.frequency.value = f; o.type = 'sine';
      g.gain.setValueAtTime(0.0001, ctx.currentTime + t);
      g.gain.exponentialRampToValueAtTime(0.25, ctx.currentTime + t + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, ctx.currentTime + t + 0.35);
      o.connect(g); g.connect(ctx.destination); o.start(ctx.currentTime + t); o.stop(ctx.currentTime + t + 0.4);
    });
    setTimeout(() => ctx.close().catch(() => {}), 1200);
  } catch { /* no sound */ }
}

export default function Reminders() {
  const [due, setDue] = useState([]);
  const check = useCallback(async () => {
    let items;
    try { items = await todayItems(); } catch { return; }
    const now = Date.now(); const seen = read(); let changed = false; const fresh = [];
    for (const x of Array.isArray(items) ? items : []) {
      if (!x.has_time || x.section === 'overdue') continue;
      const t = Date.parse(x.at);
      if (t - now > LEAD_MIN * 60000 || now - t > 15 * 60000) continue;
      const k = keyOf(x); const s = seen[k];
      if (s && (s.done || (s.snooze && s.snooze > now))) continue;
      if (s && !s.snooze && s.shown && now - s.shown < 30 * 60000) { fresh.push(x); continue; }
      seen[k] = { shown: now }; changed = true; fresh.push(x);
      if (reminderPermission() === 'granted') {
        try {
          const n = new Notification(`${x.type === 'demo' ? 'Demo' : 'Call'} at ${TIME.format(new Date(t)).toUpperCase()}: ${x.name || 'lead'}`,
            { body: x.detail || (x.type === 'demo' ? 'Demo class' : 'Call back'), tag: k, requireInteraction: false });
          n.onclick = () => { window.focus(); navigate('leads', '', x.kind === 'ads' ? { adlead: x.lead_id } : { lead: x.lead_id }); n.close(); };
        } catch { /* in-app bar only */ }
      }
      chime();
    }
    if (changed) write(seen);
    setDue(fresh);
  }, []);
  useEffect(() => {
    check();
    const i = setInterval(check, 30000);
    const onStore = (e) => { if (e.key === KEY || e.key === FEED) check(); };
    window.addEventListener('storage', onStore);
    return () => { clearInterval(i); window.removeEventListener('storage', onStore); };
  }, [check]);

  if (!due.length) return null;
  const x = due[0];
  const mins = Math.round((Date.parse(x.at) - Date.now()) / 60000);
  const mark = (patch) => { const m = read(); m[keyOf(x)] = { ...(m[keyOf(x)] || {}), ...patch }; write(m); setDue((d) => d.slice(1)); };
  const open = () => { mark({ done: true }); navigate('leads', '', x.kind === 'ads' ? { adlead: x.lead_id } : { lead: x.lead_id }); };
  const tel = telHref(x.phone);
  return (
    <div className="rm-bar" role="alert" data-testid="reminder-bar">
      <div className="flex-1 min-w-[200px]">
        <div className="text-[15px] font-semibold">{mins > 0 ? `In ${mins} min` : 'Now'}: {x.type === 'demo' ? 'demo with' : 'call'} {x.name || 'lead'}</div>
        <div className="text-[13px]" style={{ color: '#C7C7CC' }}>{TIME.format(new Date(x.at)).toUpperCase()} · {x.detail || (x.type === 'demo' ? 'Demo class' : 'Call back')}{due.length > 1 ? ` · +${due.length - 1} more` : ''}</div>
      </div>
      {tel && <a className="rm-go" href={tel} onClick={() => mark({ done: true })}>Call now</a>}
      <button type="button" className="rm-soft" onClick={open}>Open</button>
      <button type="button" className="rm-soft" onClick={() => mark({ snooze: Date.now() + 10 * 60000 })}>Snooze 10 min</button>
      <button type="button" className="rm-x" aria-label="Dismiss reminder" onClick={() => mark({ done: true })}>✕</button>
    </div>
  );
}
