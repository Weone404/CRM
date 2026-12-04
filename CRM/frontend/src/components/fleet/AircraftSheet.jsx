// Fleet > one aircraft: where it is, who to call, what the operator told us, and the desk's memory of that operator.
import { useState } from 'react';
import { rpc, run, useLoad, Spinner } from '../adsKit';
import { confirmDialog } from '../ui/dialogs';
import Icon from '../icons';
import { Sheet, CloseX, PlacePicker, ContactRow } from './parts';
import { classLabel, whereOf, ago, placeName, inr } from './kit';
import { subOf } from './filters';
import { RemindPicker, addCallback, markDone, timeIST } from './Callbacks';

const NOTE_KIND = { call: ['Called', '#0A63CE'], no_answer: ['No answer', '#8E8E93'], quote: ['Quote', '#B8860B'], won: ['Won', '#248A3D'], lost: ['Lost', '#D70015'], note: ['Note', '#5856D6'] };
const DESK = [['available', 'Available'], ['busy', 'Busy'], ['maintenance', 'Maintenance']];
const fmt = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }) : '');

export default function AircraftSheet({ row, op, now, canManage, leadId, trip = {}, onClose, onChanged, onOperator, onOffer }) {
  const [d, load] = useLoad(() => rpc('api_fleet_aircraft', { p_id: row.id }), [row.id]);
  const w = whereOf(row, now);
  const o = d?.operator;
  const reload = async () => { await load(); onChanged?.(); };

  // desk status
  const [deskSt, setDeskSt] = useState(row.desk?.st || null);
  const [deskPl, setDeskPl] = useState(row.desk?.pl ? { ident: row.desk.pl.c, code: row.desk.pl.c, name: row.desk.pl.n } : null);
  const [deskNote, setDeskNote] = useState('');
  const saveStatus = (st) => run(rpc('api_fleet_status_set', { p_id: row.id, p_state: st, p_place: st === 'clear' ? null : deskPl?.ident || null, p_note: deskNote || null }),
    st === 'clear' ? 'Status cleared' : 'Status saved').then((r) => { if (r) { if (st === 'clear') { setDeskSt(null); setDeskPl(null); } setDeskNote(''); reload(); } });

  // desk memory
  const [kind, setKind] = useState(null);
  const [body, setBody] = useState(''); const [amount, setAmount] = useState(''); const [route, setRoute] = useState('');
  const [saving, setSaving] = useState(false);
  const addNote = async (k = kind) => {
    setSaving(true);
    const ok = await run(rpc('api_fleet_note_add', { p_operator: row.op, p_kind: k, p_body: body || null, p_aircraft: row.id,
      p_amount: amount ? Number(String(amount).replace(/[^\d]/g, '')) : null, p_route: route || null, p_lead: leadId || null,
      p_from: trip.from || null, p_to: trip.to || null, p_size: subOf(row) || null }), k === 'won' && leadId ? 'Marked won for this lead' : 'Saved to the operator’s history');
    setSaving(false);
    if (ok) { setKind(null); setBody(''); setAmount(''); setRoute(''); reload(); }
  };
  const delNote = async (n) => { if (await confirmDialog('Delete this note?', { danger: true, confirmText: 'Delete' })) run(rpc('api_fleet_note_delete', { p_id: n.id }), 'Deleted').then((r) => r && reload()); };

  // operator desk contact
  const [editC, setEditC] = useState(false);
  const [c, setC] = useState({});
  const saveContact = () => run(rpc('api_fleet_operator_save', { p_id: row.op, p_patch: c }), 'Saved').then((r) => { if (r) { setEditC(false); reload(); } });
  const togglePartner = () => run(rpc('api_fleet_operator_save', { p_id: row.op, p_patch: { partner: !o?.partner } }), o?.partner ? 'Removed from partners' : 'Marked as partner').then((r) => r && reload());
  const hide = () => run(rpc('api_fleet_aircraft_save', { p_id: row.id, p_patch: { hidden: !d?.hidden } }), d?.hidden ? 'Shown again' : 'Hidden from the map and matches').then((r) => r && reload());
  const setHome = (p) => run(rpc('api_fleet_aircraft_save', { p_id: row.id, p_patch: { home: p?.ident || '' } }), 'Base saved').then((r) => r && reload());

  const phone = o?.desk_phone || o?.phones?.[0];
  const aopSoon = o?.aop_until && (new Date(o.aop_until) - Date.now()) / 86400000 < 120;
  const waText = `Hello, this is Book My Charter. Is ${row.reg} (${row.model}) available for a charter?`;

  return (
    <Sheet onClose={onClose} label={`${row.reg} ${row.model}`} head={(
      <div className="flex items-start gap-3">
        <div className="min-w-0 flex-1">
          <div className="flex items-center gap-2 flex-wrap">
            <span className="fl-mono text-[24px] font-bold tracking-tight">{row.reg}</span>
            <span className="fl-pill" style={{ background: 'rgba(255,255,255,0.08)', color: '#EAF4FF' }}><i style={{ background: w.tone }} />{w.label}</span>
            {row.inact ? <span className="fl-pill" style={{ background: 'rgba(255,255,255,0.08)', color: 'rgba(220,235,255,0.7)' }} title="Not seen by receivers for 60+ days and no desk update">Possibly inactive</span> : null}
          </div>
          <div className="text-[14px] text-[rgba(220,235,255,0.75)] mt-0.5 truncate">{row.model} · {classLabel(row.cls)}{row.seats ? ` · ${row.seats} seats` : row.sn ? ` · ${row.sn === 'cargo' ? 'Cargo' : 'Aerial work'}` : ''}</div>
          <div className="text-[13px] text-[rgba(220,235,255,0.92)] mt-2 font-semibold">{w.line}{w.when ? <span className="font-normal text-[rgba(220,235,255,0.6)]"> · {w.when}</span> : null}</div>
        </div>
        <CloseX onClick={onClose} />
      </div>
    )}>
      {/* operator + contact */}
      <div className="fl-card">
        <div className="flex items-start gap-3 mb-3">
          <div className="min-w-0 flex-1">
            <button type="button" className="font-semibold text-[16px] leading-snug text-left hover:text-[#0A63CE]" onClick={() => onOperator?.(row.op)} title="Open the operator page">{op?.name || o?.name} <span className="text-[#0A63CE] text-[13px]">›</span></button>
            <div className="text-[12.5px] text-[rgba(60,60,67,0.62)] mt-0.5">{[o?.city || op?.city, o ? `${o.fleet} aircraft` : null, o?.aop ? `AOP ${o.aop}` : null].filter(Boolean).join(' · ')}</div>
            {o?.aop_until && <div className="text-[12px] mt-1 font-semibold" style={{ color: aopSoon ? '#D70015' : '#248A3D' }}>Permit valid till {new Date(o.aop_until).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })}</div>}
          </div>
          <button type="button" onClick={togglePartner} className="fl-opt shrink-0" aria-pressed={!!o?.partner} title="Partners rank higher in Find aircraft">{o?.partner ? '★ Partner' : '☆ Partner'}</button>
        </div>
        <ContactRow phone={phone} whatsapp={o?.desk_whatsapp} email={o?.emails?.[0]} waText={waText} />
        {o?.desk_contact && <div className="text-[12.5px] mt-2 text-[rgba(60,60,67,0.75)]">Ask for <b>{o.desk_contact}</b>{o.desk_phone ? ` · ${o.desk_phone}` : ''}</div>}
        {!editC ? (
          <button type="button" className="text-[13px] font-semibold text-[#0A63CE] mt-2" onClick={() => { setC({ desk_contact: o?.desk_contact || '', desk_phone: o?.desk_phone || '', desk_whatsapp: o?.desk_whatsapp || '' }); setEditC(true); }}>
            {o?.desk_contact || o?.desk_phone ? 'Edit who answers' : '+ Add the person who answers (direct number)'}
          </button>
        ) : (
          <div className="grid gap-2 mt-3">
            <input className="fl-input" placeholder="Name (e.g. Ops manager)" value={c.desk_contact} onChange={(e) => setC({ ...c, desk_contact: e.target.value })} />
            <div className="grid grid-cols-2 gap-2">
              <input className="fl-input" inputMode="tel" placeholder="Direct number" value={c.desk_phone} onChange={(e) => setC({ ...c, desk_phone: e.target.value })} />
              <input className="fl-input" inputMode="tel" placeholder="WhatsApp" value={c.desk_whatsapp} onChange={(e) => setC({ ...c, desk_whatsapp: e.target.value })} />
            </div>
            <div className="flex gap-2"><button type="button" className="fl-btn" onClick={saveContact}>Save</button><button type="button" className="fl-btn soft" onClick={() => setEditC(false)}>Cancel</button></div>
          </div>
        )}
        {o?.phones?.length > 1 && <div className="text-[12px] mt-2 text-[rgba(60,60,67,0.62)]">Other numbers: {o.phones.slice(1).join(', ')}</div>}
      </div>

      {/* what the operator said */}
      <div className="fl-card">
        <h4>Operator confirmed</h4>
        <div className="flex flex-wrap gap-2">
          {DESK.map(([k, l]) => <button key={k} type="button" className="fl-opt" aria-pressed={deskSt === k} onClick={() => setDeskSt(k)}>{l}</button>)}
        </div>
        {deskSt && (
          <div className="grid gap-2 mt-3">
            <PlacePicker value={deskPl} onChange={setDeskPl} placeholder="Where is it now? (optional)" />
            <input className="fl-input" placeholder="Note (e.g. free from Saturday)" value={deskNote} onChange={(e) => setDeskNote(e.target.value)} maxLength={300} />
            <div className="flex gap-2">
              <button type="button" className="fl-btn gold" onClick={() => saveStatus(deskSt)}>Save status</button>
              {row.desk && <button type="button" className="fl-btn soft" onClick={() => saveStatus('clear')}>Clear</button>}
            </div>
          </div>
        )}
        {d?.desk_note && <div className="text-[12.5px] mt-2 text-[rgba(60,60,67,0.75)]">“{d.desk_note}” — {d.desk_by || 'desk'}, {ago(row.desk?.at, now)}</div>}
        <div className="text-[11.5px] mt-2 text-[rgba(60,60,67,0.5)]">Kept for 48 hours, then the live data takes over again.</div>
      </div>

      {/* desk memory */}
      <div className="fl-card">
        <h4>Log this call</h4>
        {leadId && <div className="text-[12px] font-semibold text-[#9A7A1E] mb-2">Linked to the open lead: “Won” marks this aircraft as the one booked.</div>}
        <div className="flex flex-wrap gap-2">
          {['call', 'no_answer', 'quote', 'won', 'lost', 'note'].map((k) => (
            <button key={k} type="button" className="fl-opt" aria-pressed={kind === k}
              onClick={() => (k === 'call' || k === 'no_answer') && !kind ? addNote(k) : setKind(kind === k ? null : k)}>{NOTE_KIND[k][0]}</button>
          ))}
        </div>
        {kind && kind !== 'call' && kind !== 'no_answer' && (
          <div className="grid gap-2 mt-3">
            {kind === 'quote' && (
              <div className="grid grid-cols-2 gap-2">
                <input className="fl-input" inputMode="numeric" placeholder="Amount ₹" value={amount} onChange={(e) => setAmount(e.target.value)} />
                {trip.from ? <div className="fl-input flex items-center text-[rgba(60,60,67,0.7)]">{trip.from}{trip.to ? ` → ${trip.to}` : ''}</div>
                  : <input className="fl-input" placeholder="Route (DEL-BOM)" value={route} onChange={(e) => setRoute(e.target.value)} maxLength={120} />}
              </div>
            )}
            <textarea className="fl-input" rows={2} placeholder={kind === 'note' ? 'What should the desk remember?' : 'Details (optional)'} value={body} onChange={(e) => setBody(e.target.value)} maxLength={2000} />
            <button type="button" className="fl-btn" disabled={saving || (kind === 'note' && !body.trim())} onClick={() => addNote()}>{saving ? <Spinner /> : null}Save</button>
          </div>
        )}
        <div className="mt-3">
          <div className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Remind me to call back</div>
          <RemindPicker onPick={async (at) => { if (await addCallback({ operator: row.op, aircraft: row.id, lead: leadId, at, body: body.trim() || null })) { setBody(''); reload(); } }} />
        </div>
        {d?.score && (d.score.calls > 0 || d.score.won > 0) && (
          <div className="grid grid-cols-4 gap-2 mt-3 text-center">
            {[['Logged', d.score.calls], ['Quotes', d.score.quotes], ['Won', d.score.won], ['No answer', d.score.no_answer]].map(([l, v]) => (
              <div key={l} className="rounded-xl py-2" style={{ background: 'rgba(118,118,128,0.08)' }}><div className="font-bold text-[17px]">{v}</div><div className="text-[11px] text-[rgba(60,60,67,0.6)]">{l}</div></div>
            ))}
          </div>
        )}
        {d?.notes?.length > 0 && (
          <div className="fl-tl mt-4">
            {d.notes.map((n) => (
              <div key={n.id} style={{ '--dot': NOTE_KIND[n.kind][1] }}>
                <div className="flex items-center gap-2 text-[12px]">
                  <b style={{ color: NOTE_KIND[n.kind][1] }}>{NOTE_KIND[n.kind][0]}</b>
                  {n.amount != null && <b>{inr(n.amount)}</b>}{n.route && <span className="fl-mono">{n.route}</span>}
                  {n.reg && n.reg !== row.reg && <span className="fl-mono text-[rgba(60,60,67,0.6)]">{n.reg}</span>}
                  <span className="ml-auto text-[rgba(60,60,67,0.5)]">{fmt(n.at)}</span>
                  <button type="button" onClick={() => delNote(n)} aria-label="Delete note" className="text-[rgba(60,60,67,0.4)] hover:text-[#D70015]"><Icon name="trash" size={13} /></button>
                </div>
                {n.body && <div className="text-[13.5px] mt-0.5">{n.body}</div>}
                {n.remind && <div className="text-[12px] mt-0.5 flex items-center gap-2" style={{ color: n.done ? '#248A3D' : new Date(n.remind) < new Date() ? '#D70015' : '#0A63CE' }}>
                  {n.done ? '✓ Called back' : `Call back ${timeIST(n.remind)}`}
                  {!n.done && <button type="button" className="font-semibold underline" onClick={() => markDone(n).then((r) => r && reload())}>Done</button>}</div>}
                <div className="text-[11.5px] text-[rgba(60,60,67,0.5)]">{n.by}</div>
              </div>
            ))}
          </div>
        )}
      </div>

      {/* movements */}
      <div className="fl-card">
        <h4>Recent flights {d ? <span className="normal-case tracking-normal font-semibold">· {d.flights_30d} in 30 days</span> : null}</h4>
        {!d ? <div className="py-2"><Spinner /></div> : d.flights.length === 0 ? (
          <div className="text-[13px] text-[rgba(60,60,67,0.62)]">No flights recorded yet. They appear here as the aircraft is seen taking off and landing.</div>
        ) : d.flights.map((f, i) => (
          <div key={i} className="flex items-center gap-2 py-2 text-[13.5px]" style={{ borderTop: i ? '1px solid var(--line)' : 'none' }}>
            <span className="font-semibold truncate">{f.from ? f.from.city || f.from.n : '—'}</span>
            <Icon name="plane" size={13} />
            <span className="font-semibold truncate">{f.to ? f.to.city || f.to.n : f.on ? (f.ended === 'lost' ? 'out of coverage' : '—') : 'in the air'}</span>
            <span className="ml-auto text-[12px] text-[rgba(60,60,67,0.55)] whitespace-nowrap">{fmt(f.off)}</span>
          </div>
        ))}
      </div>

      {/* facts */}
      <div className="fl-card">
        <h4>Details</h4>
        <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-[13.5px]">
          <dt className="text-[rgba(60,60,67,0.62)]">Usual base</dt>
          <dd>{row.home ? placeName(row.home) : '—'} <span className="text-[12px] text-[rgba(60,60,67,0.55)]">{row.home?.src === 'learned' ? `· learned from ${d?.home_nights || 'its'} nights` : row.home?.src === 'desk' ? '· set by the desk' : row.home ? '· operator’s city (until learned)' : ''}</span></dd>
          {d?.icao_type && <><dt className="text-[rgba(60,60,67,0.62)]">ICAO type</dt><dd className="fl-mono">{d.icao_type}</dd></>}
          {d?.hex && <><dt className="text-[rgba(60,60,67,0.62)]">Transponder</dt><dd className="fl-mono">{d.hex.toUpperCase()}</dd></>}
          <dt className="text-[rgba(60,60,67,0.62)]">DGCA list</dt><dd>{d?.dgca === false ? <span style={{ color: '#D70015' }}>Not on the latest list</span> : 'On the NSOP list'}</dd>
          {o?.address && <><dt className="text-[rgba(60,60,67,0.62)]">Office</dt><dd className="text-[12.5px]">{o.address}</dd></>}
        </dl>
        {!row.sn && <button type="button" className="fl-btn soft w-full mt-3" onClick={() => onOffer?.(row)}>Make an empty-leg offer</button>}
        {canManage && (
          <div className="grid gap-2 mt-3">
            <PlacePicker value={null} onChange={(p) => p && setHome(p)} placeholder="Set the usual base by hand…" />
            <button type="button" className="fl-btn soft" onClick={hide}>{d?.hidden ? 'Show on the map again' : 'Hide from map and matches'}</button>
          </div>
        )}
      </div>
      <div className="px-4 pb-6 text-[11px] text-[rgba(60,60,67,0.5)]">Positions: adsb.lol community receivers (ODbL). Operators and permits: DGCA NSOP list. Low-flying helicopters in the hills are often out of receiver range: use “Operator confirmed”.</div>
    </Sheet>
  );
}
