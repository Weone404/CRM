// Fleet > empty-leg offers. An aircraft away from its base will fly home empty: offer that seat-run cheaply.
// Draft (desk only) -> Confirmed (operator said yes) -> Published (public: bookmycharter.in / WhatsApp) -> Sold | Cancelled.
// The public text never carries the registration or the operator.
import { useState } from 'react';
import { rpc, run, useLoad, Spinner } from '../adsKit';
import { showToast } from '../../utils/toast';
import Icon from '../icons';
import { Sheet, CloseX, PlacePicker, ContactRow, WaIcon } from './parts';
import { inr, niceModel, classLabel } from './kit';

const ST = { draft: ['Draft', '#6E6E73'], confirmed: ['Operator confirmed', '#0A63CE'], published: ['Published', '#248A3D'], sold: ['Sold', '#B8860B'], cancelled: ['Cancelled', '#D70015'], expired: ['Expired', '#8E8E93'] };
const istToday = () => new Date(Date.now() + 5.5 * 3600e3).toISOString().slice(0, 10);
const plus = (d, n) => new Date(Date.parse(`${d}T00:00:00Z`) + n * 86400e3).toISOString().slice(0, 10);
const dd = (d) => new Date(`${d}T00:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });
const asPlace = (p) => (p ? { ident: p.ident || p.code || p.c, code: p.code || p.c, name: p.name || p.n, city: p.city } : null);

export const offerText = (x) => [
  `✈️ Empty-leg offer · ${x.from.city} → ${x.to.city}`,
  `${niceModel(x.model)} (${classLabel(x.cls)})${x.seats ? ` · up to ${x.seats} seats` : ''}`,
  `Dates: ${x.date_from === x.date_to ? dd(x.date_from) : `${dd(x.date_from)} – ${dd(x.date_to)}`}`,
  x.price ? `Price: ${inr(x.price)} for the whole aircraft` : 'Price on request',
  x.note ? `\n${x.note}` : '',
  '\nSubject to availability. Book My Charter · WhatsApp +91 93556 11996 · bookmycharter.in',
].filter((l) => l !== '').join('\n');

function OfferForm({ start, onDone, onCancel }) {
  const [v, setV] = useState(() => ({
    id: start.id || null, aircraft_id: start.aircraft_id, reg: start.reg, model: start.model,
    from: asPlace(start.from), to: asPlace(start.to),
    date_from: start.date_from || istToday(), date_to: start.date_to || plus(istToday(), 2),
    seats: start.seats ?? '', price: start.price ?? '', note: start.note || '', status: start.status || 'draft',
  }));
  const [busy, setBusy] = useState(false);
  const save = async (status = v.status) => {
    if (!v.from || !v.to) { showToast('Pick both airports', 'info'); return; }
    if (v.from.ident === v.to.ident) { showToast('From and to are the same place', 'info'); return; }
    if (v.date_to < v.date_from) { showToast('The last date is before the first date', 'info'); return; }
    setBusy(true);
    const r = await run(rpc('api_fleet_offer_save', { p: {
      id: v.id, aircraft_id: v.aircraft_id, from: v.from.ident, to: v.to.ident, date_from: v.date_from, date_to: v.date_to,
      seats: v.seats === '' ? '' : String(Math.max(1, Number(v.seats) || 1)), price: String(v.price).replace(/[^\d]/g, ''), note: v.note, status,
    } }), status === 'published' ? 'Published' : 'Offer saved');
    setBusy(false);
    if (r != null) onDone();
  };
  const set = (k) => (e) => setV({ ...v, [k]: e.target.value });
  return (
    <div className="fl-card grid gap-2.5">
      <h4>{v.id ? 'Edit offer' : 'New empty-leg offer'} · <span className="fl-mono normal-case">{v.reg}</span> {v.model}</h4>
      <PlacePicker label="From (where it is now)" value={v.from} onChange={(p) => setV({ ...v, from: p })} />
      <PlacePicker label="To (usually its base)" value={v.to} onChange={(p) => setV({ ...v, to: p })} />
      <div className="grid grid-cols-2 gap-2">
        <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">First date<input type="date" className="fl-input mt-1" value={v.date_from} onChange={set('date_from')} /></label>
        <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Last date<input type="date" className="fl-input mt-1" value={v.date_to} min={v.date_from} onChange={set('date_to')} /></label>
        <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Seats<input className="fl-input mt-1" inputMode="numeric" value={v.seats} onChange={set('seats')} placeholder="All" /></label>
        <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Price ₹ (whole aircraft)<input className="fl-input mt-1" inputMode="numeric" value={v.price} onChange={set('price')} placeholder="On request" /></label>
      </div>
      <input className="fl-input" placeholder="Note for customers (optional)" value={v.note} onChange={set('note')} maxLength={500} />
      <div className="text-[11.5px] text-[rgba(60,60,67,0.55)]">Customers never see the registration or the operator. Publish only after the operator confirms.</div>
      <div className="flex flex-wrap gap-2">
        <button type="button" className="fl-btn" disabled={busy} onClick={() => save()}>{busy ? <Spinner /> : null}Save</button>
        {v.status === 'draft' && <button type="button" className="fl-btn soft" disabled={busy} onClick={() => save('confirmed')}>Save · operator confirmed</button>}
        <button type="button" className="fl-btn soft" onClick={onCancel}>Cancel</button>
      </div>
    </div>
  );
}

export default function OffersSheet({ start, onClose, onOpen }) {
  const [list, load, err] = useLoad(() => rpc('api_fleet_offers'), []);
  const [form, setForm] = useState(start || null);
  const [showOld, setShowOld] = useState(false);
  const setStatus = (x, status) => run(rpc('api_fleet_offer_save', { p: { id: x.id, status } }), ST[status][0]).then((r) => r != null && load());
  const copy = async (x) => { try { await navigator.clipboard.writeText(offerText(x)); showToast('Copied for customers', 'success'); } catch { showToast('Copy did not work here', 'info'); } };
  const active = (list || []).filter((x) => ['draft', 'confirmed', 'published'].includes(x.status));
  const old = (list || []).filter((x) => !['draft', 'confirmed', 'published'].includes(x.status));
  return (
    <Sheet onClose={onClose} label="Empty-leg offers" head={(
      <div className="flex items-start gap-3">
        <div className="flex-1"><div className="text-[22px] font-bold tracking-tight">Empty-leg offers</div>
          <div className="text-[13px] text-[rgba(220,235,255,0.65)]">Aircraft flying home empty, sold cheaper. Draft → operator confirms → publish.</div></div>
        <CloseX onClick={onClose} />
      </div>
    )}>
      {form && <OfferForm key={form.id || form.aircraft_id} start={form} onCancel={() => setForm(null)} onDone={() => { setForm(null); load(); }} />}
      <div className="px-3 pb-6 grid gap-2.5">
        {!list && (err ? <div className="text-[14px] p-4">{err}</div> : <div className="py-8 grid place-items-center"><Spinner size={20} /></div>)}
        {list && active.length === 0 && !form && <div className="text-center text-[14px] text-[rgba(60,60,67,0.62)] py-6">No open offers. Open an aircraft (or a “Possible empty leg” card) and tap “Make an empty-leg offer”.</div>}
        {[...active, ...(showOld ? old : [])].map((x) => {
          const st = ST[x.status] || ST.draft;
          return (
            <div key={x.id} className="fl-res" style={{ gridTemplateColumns: '1fr' }}>
              <div className="flex items-start gap-2">
                <div className="min-w-0 flex-1">
                  <div className="font-semibold text-[15px]">{x.from.city} → {x.to.city} <span className="text-[12.5px] font-normal text-[rgba(60,60,67,0.6)]">{x.km} km</span></div>
                  <div className="text-[12.5px] text-[rgba(60,60,67,0.7)]">
                    <button type="button" className="fl-mono font-semibold text-[#0A63CE]" onClick={() => onOpen(x.aircraft_id)}>{x.reg}</button> · {x.model}{x.seats ? ` · ${x.seats} seats` : ''} · {x.operator}
                  </div>
                  <div className="text-[12.5px] mt-0.5">{x.date_from === x.date_to ? dd(x.date_from) : `${dd(x.date_from)} – ${dd(x.date_to)}`}{x.price ? <> · <b>{inr(x.price)}</b></> : ' · price on request'}</div>
                </div>
                <span className="fl-tag shrink-0" style={{ color: st[1], background: `${st[1]}1A` }}>{st[0]}</span>
              </div>
              {x.status === 'draft' && <div className="mt-2.5"><ContactRow phone={x.phone} whatsapp={x.whatsapp}
                waText={`Hello, this is Book My Charter. Is ${x.reg} flying ${x.from.city} → ${x.to.city} empty between ${dd(x.date_from)} and ${dd(x.date_to)}? We can sell the empty leg. What price can you offer?`} /></div>}
              <div className="flex flex-wrap gap-2 mt-2.5">
                {x.status === 'draft' && <button type="button" className="fl-btn soft" onClick={() => setStatus(x, 'confirmed')}>Operator confirmed</button>}
                {x.status === 'confirmed' && <button type="button" className="fl-btn" style={{ background: '#248A3D' }} onClick={() => setStatus(x, 'published')}>Publish</button>}
                {(x.status === 'confirmed' || x.status === 'published') && <>
                  <button type="button" className="fl-btn soft" onClick={() => copy(x)}><Icon name="copy" size={14} />Copy</button>
                  <button type="button" className="fl-btn soft" onClick={() => window.open(`https://wa.me/?text=${encodeURIComponent(offerText(x))}`, '_blank', 'noopener')}>{WaIcon}Share</button>
                </>}
                {['draft', 'confirmed', 'published'].includes(x.status) && <>
                  <button type="button" className="fl-btn soft" onClick={() => setForm(x)}>Edit</button>
                  {x.status !== 'draft' && <button type="button" className="fl-btn soft" onClick={() => setStatus(x, 'sold')}>Sold</button>}
                  <button type="button" className="fl-btn soft" style={{ color: '#D70015' }} onClick={() => setStatus(x, 'cancelled')}>Cancel offer</button>
                </>}
              </div>
            </div>
          );
        })}
        {old.length > 0 && <button type="button" className="text-[13px] font-semibold text-[#0A63CE] py-2" onClick={() => setShowOld(!showOld)}>{showOld ? 'Hide' : 'Show'} sold, cancelled and expired ({old.length})</button>}
        <div className="text-[11px] text-[rgba(60,60,67,0.5)] px-1">Published offers are available to the public site through api_public_empty_legs (no registration, no operator). Offers end automatically after their last date.</div>
      </div>
    </Sheet>
  );
}
