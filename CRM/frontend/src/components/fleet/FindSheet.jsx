// Fleet > Find aircraft: pickup, destination, passengers -> the best aircraft to call first, nearest and freshest at the top.
import { useEffect, useState } from 'react';
import { rpc, run, Spinner } from '../adsKit';
import Icon from '../icons';
import { showToast } from '../../utils/toast';
import { Sheet, CloseX, PlacePicker, ContactRow, fleetFn } from './parts';
import { CLASSES, classLabel, ago, minutes, shortPlaceName } from './kit';

const SOURCE = { live: ['Live', '#30D158'], parked: ['Parked', '#0A84FF'], desk: ['Confirmed', '#B8860B'], lost: ['Last seen', '#FF9F0A'], base: ['Usual base', '#8E8E93'] };
const FITS = { yes: ['Fits destination', '#248A3D', 'rgba(52,199,89,0.12)'], short: ['Runway may be short', '#B25000', 'rgba(255,149,0,0.14)'],
  unknown: ['Runway not known', '#6E6E73', 'rgba(118,118,128,0.12)'] };
const PAX = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 16, 19, 30];

export default function FindSheet({ initial = {}, now, onClose, onOpen, onShowOnMap }) {
  const [from, setFrom] = useState(null);
  const [to, setTo] = useState(null);
  const [pax, setPax] = useState(initial.pax ? Number(initial.pax) : 2);
  const [cls, setCls] = useState(initial.cls ? [initial.cls] : []);
  const [res, setRes] = useState(null);
  const [busy, setBusy] = useState(false);
  const [checking, setChecking] = useState(false);

  // opened from a lead: resolve its words ("Delhi", "DEL") to airports once
  useEffect(() => {
    let live = true;
    const pick = (q, set) => q && rpc('api_fleet_place_search', { p_q: q, p_limit: 1 }).then((r) => { if (live && r?.[0]) set(r[0]); }, () => {});
    pick(initial.from, setFrom); pick(initial.to, setTo);
    return () => { live = false; };
  }, [initial.from, initial.to]);

  const search = async () => {
    if (!from) return;
    setBusy(true);
    const r = await run(rpc('api_fleet_match', { p_from: from.ident, p_to: to?.ident || null, p_pax: pax || null, p_classes: cls.length ? cls : null, p_limit: 10 }));
    setBusy(false);
    if (r) { setRes(r); onShowOnMap?.({ lat: from.lat, lon: from.lon, zoom: 2, key: `find-${from.ident}-${Date.now()}` }); }
  };
  useEffect(() => { if (from) search(); }, [from?.ident, to?.ident, pax, cls.join()]); // eslint-disable-line react-hooks/exhaustive-deps

  const checkArea = async () => {
    if (!from) return;
    setChecking(true);
    const r = await run(fleetFn({ job: 'area', lat: from.lat, lon: from.lon }));
    setChecking(false);
    if (r?.skipped) { showToast(r.skipped === 'daily budget used' ? 'Today’s live-data budget is used up. It resets at midnight.' : `Not checked: ${r.skipped}`, 'info'); }
    else if (r) { showToast(`Checked live around ${from.city || from.name}: ${r.matched ?? 0} of our aircraft seen`, 'success'); search(); }
  };

  return (
    <Sheet onClose={onClose} label="Find aircraft" head={(
      <div>
        <div className="flex items-start gap-3">
          <div className="flex-1 min-w-0">
            <div className="text-[22px] font-bold tracking-tight">Find aircraft</div>
            <div className="text-[13px] text-[rgba(220,235,255,0.65)]">Nearest first. Call the top ones; log what they say.</div>
          </div>
          <CloseX onClick={onClose} />
        </div>
        {initial.lead && <div className="mt-2 text-[12px] font-semibold text-[#E9C46A]">For the open charter lead: calls you log here are linked to it</div>}
      </div>
    )}>
      <div className="fl-card grid gap-3">
        <div className="grid gap-2">
          <PlacePicker label="Pickup" value={from} onChange={setFrom} placeholder="City or airport" autoFocus={!initial.from} />
          <PlacePicker label="Destination (optional)" value={to} onChange={setTo} placeholder="City, airport or helipad" />
        </div>
        <div>
          <div className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)] mb-1">Passengers</div>
          <div className="fl-chips">
            {PAX.map((n) => <button key={n} type="button" className="fl-chip" aria-pressed={pax === n} onClick={() => setPax(n)}>{n === 30 ? '20+' : n}</button>)}
          </div>
        </div>
        <div>
          <div className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)] mb-1">Aircraft</div>
          <div className="fl-chips">
            <button type="button" className="fl-chip" aria-pressed={!cls.length} onClick={() => setCls([])}>Any</button>
            {CLASSES.map((c) => <button key={c.id} type="button" className="fl-chip" aria-pressed={cls.includes(c.id)}
              onClick={() => setCls(cls.includes(c.id) ? cls.filter((x) => x !== c.id) : [...cls, c.id])}>{c.label}</button>)}
          </div>
        </div>
      </div>

      <div className="px-3 pb-6 grid gap-2.5">
        {!from && <div className="text-center text-[14px] text-[rgba(60,60,67,0.62)] py-8">Pick the pickup city or airport to see who can fly it.</div>}
        {from && busy && !res && <div className="py-8 grid place-items-center"><Spinner size={20} /></div>}
        {res && (
          <div className="flex items-center gap-2 px-1 text-[12.5px] text-[rgba(60,60,67,0.7)]">
            <span className="flex-1">{res.results.length} matches near <b>{res.from?.city || res.from?.name}</b>{res.to ? <> for <b>{res.to.city || res.to.name}</b>{res.to.kind === 'heliport' ? ' (helipad: helicopters only)' : ''}</> : null}</span>
            <button type="button" className="fl-btn soft" style={{ minHeight: 34, padding: '4px 10px', fontSize: 12.5 }} onClick={checkArea} disabled={checking}>
              {checking ? <Spinner /> : <Icon name="refresh" size={14} />}Check live now
            </button>
          </div>
        )}
        {res && res.results.length === 0 && <div className="text-center text-[14px] text-[rgba(60,60,67,0.62)] py-6">Nothing matches. Try fewer passengers or another aircraft type.</div>}
        {res?.results.map((r, i) => {
          const src = SOURCE[r.source] || SOURCE.base;
          const fit = r.fits && FITS[r.fits];
          return (
            <div key={r.id} className="fl-res fl-in" style={{ animationDelay: `${Math.min(i, 8) * 40}ms` }}>
              <div className={`fl-rank ${i > 2 ? 'n' : ''}`}>{i + 1}</div>
              <div className="min-w-0">
                <button type="button" className="text-left w-full" onClick={() => onOpen(r.id)}>
                  <div className="flex items-center gap-2 flex-wrap">
                    <span className="fl-mono font-bold text-[16px]">{r.reg}</span>
                    <span className="text-[13px] text-[rgba(60,60,67,0.7)] truncate">{r.model} · {classLabel(r.cls)}{r.seats ? ` · ${r.seats} seats` : ''}</span>
                  </div>
                  <div className="text-[13.5px] font-semibold mt-0.5 truncate">{r.partner ? '★ ' : ''}{r.operator}</div>
                </button>
                <div className="flex flex-wrap gap-1.5 mt-2">
                  <span className="fl-tag" style={{ color: src[1], background: `${src[1]}1F` }}>{src[0]}{r.at ? ` · ${shortPlaceName(r.at)}` : ''}{r.since && r.source !== 'base' ? ` · ${ago(r.since, now)}` : ''}</span>
                  <span className="fl-tag" style={{ color: '#0E1A2C', background: 'rgba(118,118,128,0.12)' }}>{r.km < 15 ? 'At the pickup' : `${r.km} km away${r.ferry_min != null ? ` · ≈ ${minutes(r.ferry_min)} to reach` : ''}`}</span>
                  {fit && <span className="fl-tag" style={{ color: fit[1], background: fit[2] }}>{fit[0]}</span>}
                  {r.desk_state === 'available' && <span className="fl-tag" style={{ color: '#248A3D', background: 'rgba(52,199,89,0.12)' }}>Said available</span>}
                  {r.won > 0 && <span className="fl-tag" style={{ color: '#B8860B', background: 'rgba(233,196,106,0.18)' }}>Won {r.won}×</span>}
                </div>
                <div className="mt-2.5"><ContactRow phone={r.phone} whatsapp={r.whatsapp} waText={`Hello, this is Book My Charter. Is ${r.reg} available${res.from ? ` from ${res.from.city || res.from.name}` : ''}${res.to ? ` to ${res.to.city || res.to.name}` : ''} for ${pax} passenger${pax > 1 ? 's' : ''}?`} /></div>
              </div>
            </div>
          );
        })}
        {res && <div className="text-[11px] text-[rgba(60,60,67,0.5)] px-1 pt-1">Distance is from where the aircraft is now (or its usual base). Time ≈ distance at typical cruise speed + 20 min; the operator gives the real figure. Runway check uses the desk’s rule of thumb in Settings.</div>}
      </div>
    </Sheet>
  );
}
