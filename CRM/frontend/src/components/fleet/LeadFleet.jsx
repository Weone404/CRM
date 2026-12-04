// Lead > Aircraft for this trip: what the desk shortlisted, asked and was quoted in Fleet for this lead, and which one won.
import { useState } from 'react';
import { rpc, run, useLoad } from '../adsKit';
import { confirmDialog } from '../ui/dialogs';
import { navigate } from '../../utils/route';
import { ContactRow } from './parts';
import { inr, ago } from './kit';

const ST = { won: ['Won', '#1E7B34', 'rgba(52,199,89,0.14)'], quoted: ['Quoted', '#9A6B00', 'rgba(233,196,106,0.22)'], asked: ['Asked', '#0A63CE', 'rgba(10,99,206,0.10)'],
  shortlisted: ['Shortlisted', '#5856D6', 'rgba(88,86,214,0.10)'], lost: ['Not this one', '#8E8E93', 'rgba(118,118,128,0.12)'] };

export default function LeadFleet({ leadId, trip, onLeave }) {
  const [d, load] = useLoad(() => rpc('api_fleet_lead', { p_lead: leadId }), [leadId], { onFocus: true });
  const [openId, setOpenId] = useState(null);
  const picks = d?.picks || [];
  const won = picks.find((p) => p.state === 'won');
  const markWon = async (p) => {
    if (!(await confirmDialog(`Mark ${p.reg} (${p.operator}) as the aircraft booked?`, { confirmText: 'Mark won' }))) return;
    const ok = await run(rpc('api_fleet_note_add', { p_operator: p.operator_id, p_kind: 'won', p_body: 'Booked for this lead', p_aircraft: p.aircraft_id,
      p_amount: p.amount ?? null, p_lead: leadId, p_from: trip?.fromCode || null, p_to: trip?.toCode || null, p_size: null }), 'Marked won');
    if (ok) load();
  };
  const drop = (p) => run(rpc('api_fleet_pick_set', { p_lead: leadId, p_aircraft: p.aircraft_id, p_state: p.state === 'lost' ? 'remove' : 'lost' })).then((r) => r && load());
  if (!d) return null;
  if (!picks.length) return <div className="text-[12.5px] text-glass-secondary mt-2">No aircraft picked for this trip yet. In Find aircraft, tick the best ones to ask operators or send a shortlist; they show up here.</div>;
  return (
    <div className="mt-3">
      <div className="text-[12px] font-semibold uppercase tracking-wide text-glass-secondary mb-1">Aircraft for this trip{won ? ' · booked' : ''}</div>
      {picks.map((p, i) => {
        const st = ST[p.state] || ST.shortlisted;
        return (
          <div key={p.aircraft_id} className="py-2" style={i ? { borderTop: '1px solid rgba(60,60,67,0.12)' } : undefined}>
            <button type="button" className="flex items-center gap-2 w-full text-left" onClick={() => setOpenId(openId === p.aircraft_id ? null : p.aircraft_id)} aria-expanded={openId === p.aircraft_id}>
              <span className="min-w-0 flex-1">
                <span className="block text-[14px] text-glass-primary truncate"><b className="font-mono">{p.reg}</b> · {p.model}{p.seats ? ` · ${p.seats} seats` : ''}</span>
                <span className="block text-[12px] text-glass-secondary truncate">{p.operator} · {ago(Math.floor(new Date(p.at) / 1000))}</span>
              </span>
              {p.amount != null && <b className="text-[13px] text-glass-primary shrink-0">{inr(p.amount)}</b>}
              <span className="text-[11.5px] font-bold px-2 py-0.5 rounded-lg shrink-0" style={{ color: st[1], background: st[2] }}>{st[0]}</span>
            </button>
            {openId === p.aircraft_id && (
              <div className="mt-2 grid gap-2">
                <ContactRow phone={p.phone} whatsapp={p.whatsapp} waText={`Hello, this is Book My Charter, about ${p.reg} for our customer’s trip.`} />
                <div className="flex flex-wrap gap-2">
                  {!won && p.state !== 'lost' && <button type="button" className="lp-btn" style={{ color: '#fff', background: '#1E7B34' }} onClick={() => markWon(p)}>Booked this one</button>}
                  <button type="button" className="lp-btn lp-btn-soft" onClick={() => { navigate('fleet', null, { ac: p.aircraft_id, lead: leadId }); onLeave?.(); }}>Open in Fleet</button>
                  {p.state !== 'won' && <button type="button" className="lp-btn lp-btn-soft" onClick={() => drop(p)}>{p.state === 'lost' ? 'Remove' : 'Not this one'}</button>}
                </div>
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}
