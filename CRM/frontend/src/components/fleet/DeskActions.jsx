// Fleet > desk actions on a few chosen aircraft:
//   AskSheet       ask each operator (WhatsApp, or call when they have no mobile); every tap is logged on the operator, and on the lead
//   ShortlistSheet a clean list of options for the customer: type, size, seats, flight time, price. No registration, no operator.
import { useMemo, useState } from 'react';
import { rpc, run } from '../adsKit';
import { showToast } from '../../utils/toast';
import Icon from '../icons';
import { Sheet, CloseX, WaIcon } from './parts';
import { telHref, waHref, isMobile, minutes, inr, niceModel, perfOf, flightMin, classLabel } from './kit';
import { SUB_LABEL } from './filters';
import { RemindPicker, addCallback } from './Callbacks';

const tripLine = (t) => [t.from && t.to ? `${t.fromName} → ${t.toName}` : t.fromName ? `from ${t.fromName}` : '', t.date ? new Date(`${t.date}T00:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' }) : '', t.pax ? `${t.pax} passenger${t.pax > 1 ? 's' : ''}` : '']
  .filter(Boolean).join(' · ');

export function AskSheet({ items, trip, leadId, onClose, onLogged }) {
  const [done, setDone] = useState({});
  const [quote, setQuote] = useState({});
  const [remind, setRemind] = useState(null);
  const msg = (r) => `Hello, this is Book My Charter.\nEnquiry: ${tripLine(trip) || 'charter'}.\nIs ${r.reg} (${r.model}) available? Please share your best quote including positioning.\nThank you.`;
  const log = async (r, kind, extra = {}) => {
    const ok = await run(rpc('api_fleet_note_add', { p_operator: r.op, p_kind: kind, p_body: extra.body || (kind === 'call' ? 'Asked for availability and a quote' : null),
      p_aircraft: r.id, p_amount: extra.amount ?? null, p_lead: leadId || null, p_from: trip.from || null, p_to: trip.to || null, p_size: r.sub || null }));
    if (ok) { setDone((d) => ({ ...d, [r.id]: kind })); onLogged?.(); }
    return ok;
  };
  const ask = (r) => {
    const wa = r.whatsapp || (isMobile(r.phone) ? r.phone : '');
    const href = wa ? waHref(wa, msg(r)) : telHref(r.phone);
    if (!href) { showToast('No number for this operator yet. Add one on the aircraft card.', 'info'); return; }
    window.open(href, wa ? '_blank' : '_self', 'noopener');
    log(r, 'call');
  };
  const saveQuote = async (r) => {
    const amount = Number(String(quote[r.id] || '').replace(/[^\d]/g, ''));
    if (!amount) { showToast('Type the amount first', 'info'); return; }
    if (await log(r, 'quote', { amount, body: 'Quote received' })) setQuote((q) => ({ ...q, [r.id]: '' }));
  };
  return (
    <Sheet onClose={onClose} label="Ask operators" head={(
      <div className="flex items-start gap-3">
        <div className="flex-1 min-w-0"><div className="text-[22px] font-bold tracking-tight">Ask {items.length} operator{items.length > 1 ? 's' : ''}</div>
          <div className="text-[13px] text-[rgba(220,235,255,0.65)] truncate">{tripLine(trip) || 'Each tap opens WhatsApp (or a call) and is logged'}</div></div>
        <CloseX onClick={onClose} />
      </div>
    )}>
      <div className="px-3 py-3 grid gap-2.5">
        {items.map((r) => {
          const wa = r.whatsapp || (isMobile(r.phone) ? r.phone : '');
          const st = done[r.id];
          return (
            <div key={r.id} className="fl-res" style={{ gridTemplateColumns: '1fr' }}>
              <div className="flex items-start gap-2">
                <div className="min-w-0 flex-1">
                  <div className="font-semibold text-[15px] truncate">{r.operator}</div>
                  <div className="text-[12.5px] text-[rgba(60,60,67,0.65)]"><span className="fl-mono">{r.reg}</span> · {r.model}{r.seats ? ` · ${r.seats} seats` : ''}</div>
                </div>
                {st && <span className="fl-tag" style={{ color: '#248A3D', background: 'rgba(52,199,89,0.12)' }}>{st === 'call' ? 'Asked ✓' : st === 'quote' ? 'Quote saved ✓' : st === 'no_answer' ? 'No answer' : st === 'remind' ? 'Reminder set' : 'Saved'}</span>}
              </div>
              <div className="flex flex-wrap gap-2 mt-2.5">
                <button type="button" className="fl-btn" style={wa ? { background: '#1FA855' } : undefined} onClick={() => ask(r)}>
                  {wa ? <>{WaIcon}Ask on WhatsApp</> : <><Icon name="phone" size={16} />Call (no mobile on file)</>}
                </button>
                <button type="button" className="fl-btn soft" onClick={() => log(r, 'no_answer')}>No answer</button>
                <button type="button" className="fl-btn soft" aria-expanded={remind === r.id} onClick={() => setRemind(remind === r.id ? null : r.id)}>Call back…</button>
              </div>
              {remind === r.id && <div className="mt-2"><RemindPicker compact onPick={async (at) => {
                if (await addCallback({ operator: r.op, aircraft: r.id, lead: leadId, at, body: `Call back: ${tripLine(trip) || 'charter enquiry'}` })) { setRemind(null); setDone((d) => ({ ...d, [r.id]: 'remind' })); }
              }} /></div>}
              <div className="flex gap-2 mt-2">
                <input className="fl-input" inputMode="numeric" placeholder="Quote received ₹" value={quote[r.id] || ''} onChange={(e) => setQuote({ ...quote, [r.id]: e.target.value })}
                  onKeyDown={(e) => e.key === 'Enter' && saveQuote(r)} aria-label={`Quote from ${r.operator}`} />
                <button type="button" className="fl-btn gold shrink-0" onClick={() => saveQuote(r)}>Save</button>
              </div>
            </div>
          );
        })}
        <div className="text-[11.5px] text-[rgba(60,60,67,0.55)] px-1">Each tap is saved to the operator’s history{leadId ? ' and to this lead' : ''}, so nobody asks the same operator twice.</div>
      </div>
    </Sheet>
  );
}

export function ShortlistSheet({ items, trip, km, leadId, onClose }) {
  const [price, setPrice] = useState({});
  const [note, setNote] = useState('Prices include positioning and taxes as quoted by the operator. Subject to availability at the time of booking.');
  const options = useMemo(() => items.map((r, i) => {
    const p = perfOf(r.cls, r.sub);
    const t = km ? flightMin(km, p.kmh) : null;
    return { i, r, name: niceModel(r.model), size: r.sub ? SUB_LABEL[r.sub] : classLabel(r.cls), seats: r.seats, time: t, stop: km && p.range && km > p.range * 0.85 };
  }), [items, km]);
  const text = [
    `✈️ Charter options · ${tripLine(trip) || 'your trip'}`, '',
    ...options.map((o) => `Option ${o.i + 1}: ${o.name} (${o.size}${o.r.cls === 'helicopter' ? ' helicopter' : o.r.cls === 'jet' ? ' jet' : ''})${o.seats ? ` · up to ${o.seats} seats` : ''}${o.time ? ` · about ${minutes(o.time)} flying` : ''}${o.stop ? ' · may need a fuel stop' : ''}${price[o.i] ? ` · ${inr(Number(String(price[o.i]).replace(/[^\d]/g, '')))}` : ''}`),
    '', note, '', 'Book My Charter · WhatsApp +91 93556 11996 · bookmycharter.in',
  ].join('\n');
  const markShortlisted = () => { if (leadId) items.forEach((r) => rpc('api_fleet_pick_set', { p_lead: leadId, p_aircraft: r.id, p_state: 'shortlisted' }).catch(() => {})); };
  const copy = async () => { try { await navigator.clipboard.writeText(text); showToast('Copied: paste it to the customer', 'success'); markShortlisted(); } catch { showToast('Copy did not work here; select the text and copy', 'info'); } };
  const share = () => { window.open(`https://wa.me/?text=${encodeURIComponent(text)}`, '_blank', 'noopener'); markShortlisted(); };
  const pdf = () => {
    const w = window.open('', '_blank'); if (!w) { showToast('Allow pop-ups to save the PDF', 'info'); return; }
    const esc = (x) => String(x).replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]));
    w.document.write(`<!doctype html><html><head><meta charset="utf-8"><title>Charter options</title><style>
      body{font:15px/1.5 -apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;color:#0E1A2C;margin:40px;max-width:720px}
      h1{font-size:24px;margin:0 0 4px} .sub{color:#5b6573;margin-bottom:24px} .o{border:1px solid #e3e6ea;border-radius:14px;padding:16px 18px;margin:0 0 12px}
      .o b{font-size:17px} .m{color:#5b6573} .p{float:right;font-weight:700;font-size:17px} .n{color:#5b6573;font-size:13px;margin-top:18px}
      .f{margin-top:28px;padding-top:14px;border-top:1px solid #e3e6ea;font-weight:600} @media print{body{margin:18mm}}</style></head><body>
      <h1>Charter options</h1><div class="sub">${esc(tripLine(trip) || '')}</div>
      ${options.map((o) => `<div class="o">${price[o.i] ? `<span class="p">${esc(inr(Number(String(price[o.i]).replace(/[^\d]/g, ''))))}</span>` : ''}<b>Option ${o.i + 1}: ${esc(o.name)}</b>
        <div class="m">${esc(o.size)}${o.seats ? ` · up to ${o.seats} seats` : ''}${o.time ? ` · about ${esc(minutes(o.time))} flying` : ''}${o.stop ? ' · may need a fuel stop' : ''}</div></div>`).join('')}
      <div class="n">${esc(note)}</div><div class="f">Book My Charter · WhatsApp +91 93556 11996 · bookmycharter.in</div>
      <script>setTimeout(()=>print(),300)</script></body></html>`);
    w.document.close(); markShortlisted();
  };
  return (
    <Sheet onClose={onClose} label="Customer shortlist" head={(
      <div className="flex items-start gap-3">
        <div className="flex-1"><div className="text-[22px] font-bold tracking-tight">Shortlist for the customer</div>
          <div className="text-[13px] text-[rgba(220,235,255,0.65)]">No registration, no operator name: they book through you.</div></div>
        <CloseX onClick={onClose} />
      </div>
    )}>
      <div className="fl-card grid gap-2.5">
        {options.map((o) => (
          <div key={o.i} className="flex items-center gap-2">
            <div className="min-w-0 flex-1"><div className="font-semibold text-[14px] truncate">Option {o.i + 1}: {o.name}</div>
              <div className="text-[12px] text-[rgba(60,60,67,0.6)]">{o.size}{o.seats ? ` · ${o.seats} seats` : ''}{o.time ? ` · ~${minutes(o.time)}` : ''}</div></div>
            <input className="fl-input" style={{ width: 130 }} inputMode="numeric" placeholder="Price ₹" value={price[o.i] || ''} onChange={(e) => setPrice({ ...price, [o.i]: e.target.value })} aria-label={`Price for option ${o.i + 1}`} />
          </div>
        ))}
        <textarea className="fl-input" rows={2} value={note} onChange={(e) => setNote(e.target.value)} maxLength={400} aria-label="Note for the customer" />
      </div>
      <div className="fl-card"><h4>Preview</h4><pre className="whitespace-pre-wrap text-[13px] leading-relaxed font-[inherit]">{text}</pre></div>
      <div className="sticky bottom-0 p-3 grid grid-cols-3 gap-2" style={{ background: 'linear-gradient(180deg, rgba(247,248,250,0), #F7F8FA 30%)' }}>
        <button type="button" className="fl-btn soft" onClick={copy}><Icon name="copy" size={15} />Copy</button>
        <button type="button" className="fl-btn" style={{ background: '#1FA855' }} onClick={share}>{WaIcon}WhatsApp</button>
        <button type="button" className="fl-btn gold" onClick={pdf}>PDF</button>
      </div>
    </Sheet>
  );
}
