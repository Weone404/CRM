// Fleet > callback reminders: "operator said call back at 6 pm". Set from an aircraft or the Ask list; shown in Fleet and on Home until ticked.
import { useState } from 'react';
import { rpc, run } from '../adsKit';
import { telHref, waHref, isMobile } from './kit';

// IST wall-clock helpers (the desk works in IST whatever the laptop says)
const IST = 5.5 * 3600e3;
const istParts = (d = new Date()) => { const x = new Date(d.getTime() + IST); return { y: x.getUTCFullYear(), m: x.getUTCMonth(), d: x.getUTCDate(), h: x.getUTCHours() }; };
const atIST = (y, m, d, h, min = 0) => new Date(Date.UTC(y, m, d, h, min) - IST);
export const timeIST = (iso) => new Date(iso).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', weekday: 'short', hour: 'numeric', minute: '2-digit' });

function choices() {
  const now = new Date(); const p = istParts(now);
  const out = [['In 1 hour', new Date(now.getTime() + 3600e3)]];
  if (p.h < 17) out.push(['Today 6 pm', atIST(p.y, p.m, p.d, 18)]);
  out.push(['Tomorrow 10 am', atIST(p.y, p.m, p.d + 1, 10)]);
  return out;
}

export async function addCallback({ operator, aircraft, lead, at, body }) {
  return run(rpc('api_fleet_callback_add', { p_operator: operator, p_at: at.toISOString(), p_body: body || null, p_aircraft: aircraft || null, p_lead: lead || null }),
    `Reminder set for ${timeIST(at)}`);
}

export function RemindPicker({ onPick, compact }) {
  const [custom, setCustom] = useState('');
  return (
    <div className={`flex flex-wrap gap-2 items-center ${compact ? '' : 'mt-1'}`}>
      {choices().map(([l, d]) => <button key={l} type="button" className="fl-opt" onClick={() => onPick(d)}>{l}</button>)}
      {!compact && (
        <span className="inline-flex gap-1.5 items-center">
          <input type="datetime-local" className="fl-input" style={{ width: 'auto', minHeight: 36, padding: '4px 8px', fontSize: 13 }} value={custom} onChange={(e) => setCustom(e.target.value)} aria-label="Call back at" />
          {custom && <button type="button" className="fl-opt" onClick={() => { const d = new Date(custom); if (!Number.isNaN(d.getTime())) { onPick(d); setCustom(''); } }}>Set</button>}
        </span>
      )}
    </div>
  );
}

// due today + overdue, with Call / WhatsApp / Done
export function DueList({ items, onDone, onOpen, light }) {
  const now = Date.now();
  return (
    <div className="grid grid-cols-[minmax(0,1fr)]">
      {items.map((c, i) => {
        const late = new Date(c.at).getTime() < now;
        const wa = c.whatsapp || (isMobile(c.phone) ? c.phone : '');
        return (
          <div key={c.id} className="flex items-center gap-2 py-2" style={i ? { borderTop: '1px solid rgba(60,60,67,0.12)' } : undefined}>
            <button type="button" className="min-w-0 flex-1 text-left" onClick={() => onOpen?.(c)}>
              <span className={`block text-[14px] truncate ${light ? 'text-glass-primary' : ''}`}><b>{c.operator}</b>{c.reg ? <span className="font-mono text-[12px]"> {c.reg}</span> : null}</span>
              <span className="block text-[12px] truncate" style={{ color: late ? '#C0271D' : 'rgba(60,60,67,0.6)' }}>{late ? 'Due ' : ''}{timeIST(c.at)} · {c.body}{c.by ? ` · ${c.by}` : ''}</span>
            </button>
            {c.phone && <a href={telHref(c.phone)} className="text-[12.5px] font-semibold text-[#0A63CE] px-1">Call</a>}
            {wa && <a href={waHref(wa, 'Hello, this is Book My Charter, calling back as discussed.')} target="_blank" rel="noreferrer noopener" className="text-[12.5px] font-semibold px-1" style={{ color: '#1FA855' }}>WhatsApp</a>}
            <button type="button" className="text-[12.5px] font-semibold px-2 py-1 rounded-lg" style={{ background: 'rgba(52,199,89,0.14)', color: '#1E7B34' }} onClick={() => onDone(c)}>Done</button>
          </div>
        );
      })}
    </div>
  );
}

export const markDone = (c) => run(rpc('api_fleet_callback_done', { p_id: c.id }), 'Done');
