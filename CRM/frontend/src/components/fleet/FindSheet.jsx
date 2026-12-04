// Fleet > Find aircraft: pickup, destination, passengers -> the best aircraft to call first, nearest and freshest at the top.
// Trip check on top (distance, flying time, sunset, weather both ends, what similar trips were quoted); tick 2-5 results to
// ask the operators in one go or to send the customer a clean shortlist.
import { useEffect, useMemo, useState } from 'react';
import { rpc, run, Spinner } from '../adsKit';
import Icon from '../icons';
import { showToast } from '../../utils/toast';
import { Sheet, CloseX, PlacePicker, ContactRow, fleetFn, liveCheck } from './parts';
import { AskSheet, ShortlistSheet } from './DeskActions';
import { CLASSES, classLabel, ago, minutes, shortPlaceName, inr, kmBetween, perfOf, flightMin, sunTimes, wxLine, CAT_TONE } from './kit';
import { subOf, SUB_LABEL } from './filters';

const SOURCE = { live: ['Live', '#30D158'], parked: ['Parked', '#0A84FF'], desk: ['Confirmed', '#B8860B'], lost: ['Last seen', '#FF9F0A'], base: ['Usual base', '#8E8E93'] };
const FITS = { yes: ['Fits destination', '#248A3D', 'rgba(52,199,89,0.12)'], short: ['Runway may be short', '#B25000', 'rgba(255,149,0,0.14)'],
  unknown: ['Runway not known', '#6E6E73', 'rgba(118,118,128,0.12)'] };
const PAX = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 16, 19, 30];
const MAX_PICK = 5;
const today = () => new Date(Date.now() + 5.5 * 3600e3).toISOString().slice(0, 10);

// A locality is flown from / to its nearest airport. Its nearest helipad (within 60 km) is used instead when only helicopters
// are asked for, or when there is no airport within 100 km.
const resolve = (p, heliOnly) => {
  if (!p || p.kind !== 'locality') return p;
  const a = p.nearest?.airport, h = p.nearest?.helipad;
  return h && (heliOnly || !a || a.km > 100) ? h : a || h || null;
};
function Via({ p, used }) {
  const a = p.nearest?.airport, h = p.nearest?.helipad;
  if (!used) return <div className="text-[12px] text-[#B25000] -mt-1">No airport found near {p.name}.</div>;
  return <div className="text-[12px] text-[rgba(60,60,67,0.65)] -mt-1">Using <b>{used.city || used.name} {used.iata || used.code}</b> ({used.km} km from {p.name})
    {h && used.ident !== h.ident ? ` · helipad ${h.name} ${h.km} km` : a && used.ident !== a.ident ? ` · airport ${a.iata || a.code} ${a.km} km` : ''}</div>;
}

export default function FindSheet({ initial = {}, now, onClose, onOpen, onShowOnMap, onRefreshed }) {
  const [from, setFrom] = useState(null);                   // airport / helipad used for matching
  const [to, setTo] = useState(null);
  const [fromIn, setFromIn] = useState(null);               // what was typed: may be a locality (Kamla Nagar)
  const [toIn, setToIn] = useState(null);
  const [pax, setPax] = useState(initial.pax ? Math.min(30, Math.max(1, Number(initial.pax) || 1)) : 2);
  const [cls, setCls] = useState(initial.cls ? [initial.cls] : []);
  const heliOnly = cls.length === 1 && cls[0] === 'helicopter';
  // switching to "Helicopters" re-resolves typed localities to their helipads (and back)
  useEffect(() => { if (fromIn?.kind === 'locality') setFrom(resolve(fromIn, heliOnly)); if (toIn?.kind === 'locality') setTo(resolve(toIn, heliOnly)); }, [heliOnly]); // eslint-disable-line react-hooks/exhaustive-deps
  const [date, setDate] = useState(initial.date && /^\d{4}-\d{2}-\d{2}$/.test(initial.date) ? initial.date : '');
  const [res, setRes] = useState(null);
  const [busy, setBusy] = useState(false);
  const [checking, setChecking] = useState(false);
  const [sel, setSel] = useState([]);                       // ticked result ids, in order
  const [panel, setPanel] = useState(null);                 // 'ask' | 'list'
  const [wx, setWx] = useState(null);
  const [rates, setRates] = useState(null);

  // opened from a lead: resolve its words ("DEL", "Delhi") to airports once
  useEffect(() => {
    let live = true;
    const pick = (q, set) => q && rpc('api_fleet_place_search', { p_q: q, p_limit: 1 }).then((r) => { if (live && r?.[0]) set(r[0]); }, () => {});
    pick(initial.from, (p) => { setFrom(p); setFromIn(p); }); pick(initial.to, (p) => { setTo(p); setToIn(p); });
    return () => { live = false; };
  }, [initial.from, initial.to]);

  const search = async () => {
    if (!from) return;
    setBusy(true);
    const r = await run(rpc('api_fleet_match', { p_from: from.ident, p_to: to?.ident || null, p_pax: pax || null, p_classes: cls.length ? cls : null, p_limit: 12 }));
    setBusy(false);
    if (r) {
      setRes({ ...r, results: r.results.map((x) => ({ ...x, sub: subOf({ cls: x.cls, model: x.model }) })) });
      setSel((s) => s.filter((id) => r.results.some((x) => x.id === id)));
      onShowOnMap?.({ lat: from.lat, lon: from.lon, zoom: 2, key: `find-${from.ident}-${Date.now()}` });
    }
  };
  useEffect(() => { if (from) search(); }, [from?.ident, to?.ident, pax, cls.join()]); // eslint-disable-line react-hooks/exhaustive-deps

  // weather at both ends (cached 30 min on the server; one request for both)
  useEffect(() => {
    setWx(null);
    const codes = [from?.code, to?.code].filter((c) => /^[A-Z]{4}$/.test(c || ''));
    if (!codes.length) { if (from) setWx({}); return undefined; }
    let live = true;
    fleetFn({ job: 'metar', codes }).then((r) => { if (live) setWx(r?.metar || {}); }, () => { if (live) setWx({}); });
    return () => { live = false; };
  }, [from?.code, to?.code]); // eslint-disable-line react-hooks/exhaustive-deps

  const km = from && to ? Math.round(kmBetween(from, to)) : null;
  // what similar trips were quoted: for the type asked for (or the top result's)
  const rateCls = cls.length === 1 ? cls[0] : res?.results?.[0]?.cls;
  const rateSub = res?.results?.find((x) => x.cls === rateCls)?.sub || null;
  useEffect(() => {
    setRates(null);
    if (!km || !rateCls) return;
    rpc('api_fleet_rates', { p_cls: rateCls, p_size: rateSub, p_km: km }).then(setRates, () => {});
  }, [km, rateCls, rateSub]);

  // who quoted / won this route before (either direction)
  const [route, setRoute] = useState(null);
  useEffect(() => {
    setRoute(null);
    if (!from?.ident || !to?.ident) return undefined;
    let live = true;
    rpc('api_fleet_route', { p_from: from.ident, p_to: to.ident }).then((r) => { if (live) setRoute(r || []); }, () => {});
    return () => { live = false; };
  }, [from?.ident, to?.ident]);
  const sunAt = to || from;
  const sun = sunAt ? sunTimes(sunAt.lat, sunAt.lon, date || today()) : null;
  const heliAsked = cls.includes('helicopter') || to?.kind === 'heliport' || res?.results?.some((x) => x.cls === 'helicopter');
  const chosen = useMemo(() => (res?.results || []).filter((x) => sel.includes(x.id)).sort((a, b) => sel.indexOf(a.id) - sel.indexOf(b.id)), [res, sel]);
  const toggle = (id) => {
    if (sel.includes(id)) setSel(sel.filter((x) => x !== id));
    else if (sel.length >= MAX_PICK) showToast(`Tick up to ${MAX_PICK}`, 'info');
    else setSel([...sel, id]);
  };
  const nameOf = (typed, used) => (typed?.kind === 'locality' ? typed.name : used ? (used.city || used.name) : '');
  const trip = { from: from?.ident, to: to?.ident, fromName: nameOf(fromIn, from), toName: nameOf(toIn, to), pax, date };

  // Positions refresh by themselves: picking a pickup (or opening from a lead) checks live around it, once per 30 min per area.
  const [liveSt, setLive] = useState(null);                   // { st: 'checking' | 'done' | 'fresh' | 'skipped' | 'error', n, why }
  const checkArea = async (force = false) => {
    if (!from?.lat) return;
    setChecking(true); setLive({ st: 'checking' });
    try {
      const r = await liveCheck(from.lat, from.lon, { force });
      if (r?.fresh) setLive({ st: 'fresh' });
      else if (r?.skipped) setLive({ st: 'skipped', why: r.skipped === 'daily budget used' ? 'today’s live-data limit is used up (resets at midnight)' : r.skipped });
      else { setLive({ st: 'done', n: r?.matched ?? 0, at: Date.now() }); search(); onRefreshed?.(); }
    } catch (e) { setLive({ st: 'error', why: e.message }); }
    setChecking(false);
  };
  useEffect(() => { if (from?.lat) checkArea(false); }, [from?.ident]); // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <>
      <Sheet onClose={onClose} label="Find aircraft" head={(
        <div>
          <div className="flex items-start gap-3">
            <div className="flex-1 min-w-0">
              <div className="text-[22px] font-bold tracking-tight">Find aircraft</div>
              <div className="text-[13px] text-[rgba(220,235,255,0.65)]">Nearest first. Tick the best ones to ask operators or send the customer a shortlist.</div>
            </div>
            <CloseX onClick={onClose} />
          </div>
          {initial.lead && <div className="mt-2 text-[12px] font-semibold text-[#E9C46A]">For the open charter lead: calls and quotes you log here are linked to it</div>}
        </div>
      )}>
        <div className="fl-card grid gap-3">
          <div className="grid gap-2">
            <PlacePicker localities label="Pickup" value={fromIn} onChange={(p) => { setFromIn(p); setFrom(resolve(p, heliOnly)); }} placeholder="Area, city or airport" autoFocus={!initial.from} />
            {fromIn?.kind === 'locality' && <Via p={fromIn} used={from} />}
            <PlacePicker localities label="Destination (optional)" value={toIn} onChange={(p) => { setToIn(p); setTo(resolve(p, heliOnly)); }} placeholder="Area, city, airport or helipad" />
            {toIn?.kind === 'locality' && <Via p={toIn} used={to} />}
          </div>
          <div className="grid grid-cols-2 gap-2">
            <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Date (optional)
              <input type="date" className="fl-input mt-1" value={date} min={today()} onChange={(e) => setDate(e.target.value)} />
            </label>
            <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Passengers
              <select className="fl-input mt-1" value={pax} onChange={(e) => setPax(Number(e.target.value))}>
                {PAX.map((n) => <option key={n} value={n}>{n === 30 ? '20+' : n}</option>)}
              </select>
            </label>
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

        {from && (
          <div className="fl-card">
            <h4>Trip check</h4>
            <div className="grid gap-1.5 text-[13.5px]">
              {km != null && (
                <div><b>{km.toLocaleString('en-IN')} km</b> direct
                  <span className="text-[rgba(60,60,67,0.65)]"> · jet ≈ {minutes(flightMin(km, 780))} · turboprop ≈ {minutes(flightMin(km, 480))}{km <= 700 ? ` · helicopter ≈ ${minutes(flightMin(km, 230))}` : ''}</span></div>
              )}
              {sun && <div>Sunrise {sun.rise} · sunset <b>{sun.set}</b> IST at {sunAt.city || sunAt.name}{date ? ` on ${new Date(`${date}T00:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}` : ' today'}
                {heliAsked && <span className="text-[#B25000]"> · helicopters normally fly in daylight only: plan to land before sunset</span>}</div>}
              {[from, to].filter(Boolean).map((p) => {
                const m = wx?.[p.code];
                return (
                  <div key={p.ident} className="flex items-baseline gap-1.5 flex-wrap">
                    <span className="font-semibold shrink-0">{p.city || p.name}:</span>
                    {wx == null ? <span className="text-[rgba(60,60,67,0.5)]">checking weather…</span>
                      : !m ? <span className="text-[rgba(60,60,67,0.5)]">no weather report for this field</span>
                        : <span style={{ color: CAT_TONE[m.cat] || '#1c1c1e' }}>{wxLine(m)}{m.obs ? <span className="text-[rgba(60,60,67,0.5)]"> · {ago(m.obs)}</span> : null}</span>}
                  </div>
                );
              })}
              {rates && (Number(rates.n) > 0 ? (
                <div className="mt-1 p-2.5 rounded-xl" style={{ background: 'rgba(233,196,106,0.14)' }}>
                  <b>Similar trips quoted:</b> {inr(rates.p25 ?? rates.min)} – {inr(rates.p75 ?? rates.max)} <span className="text-[rgba(60,60,67,0.65)]">(middle {inr(rates.median)}, {rates.n} quote{rates.n > 1 ? 's' : ''}, {rates.basis === 'size' && rateSub ? SUB_LABEL[rateSub] : classLabel(rateCls)}, similar distance)</span>
                  <div className="text-[11.5px] text-[rgba(60,60,67,0.55)] mt-0.5">From your desk’s own logged quotes. A guide for the conversation, not a price.</div>
                </div>
              ) : km ? <div className="text-[12.5px] text-[rgba(60,60,67,0.55)]">No quotes logged yet for similar {classLabel(rateCls)} trips. Each quote you save makes this smarter.</div> : null)}
              {route?.length > 0 && (
                <div className="mt-1">
                  <div className="font-semibold">This route before</div>
                  {route.slice(0, 5).map((x) => (
                    <button key={x.id} type="button" className="flex items-center gap-2 w-full text-left py-1 text-[13px]" onClick={() => x.aircraft_id && onOpen(x.aircraft_id, trip)}>
                      <span className="min-w-0 flex-1 truncate"><b style={{ color: x.kind === 'won' ? '#248A3D' : '#9A6B00' }}>{x.kind === 'won' ? 'Won' : 'Quoted'}</b> {inr(x.amount)} · {x.operator}{x.reg ? <span className="fl-mono text-[rgba(60,60,67,0.6)]"> {x.reg}</span> : null}{x.reverse ? <span className="text-[rgba(60,60,67,0.55)]"> · return direction</span> : null}</span>
                      <span className="text-[11.5px] text-[rgba(60,60,67,0.5)] shrink-0">{new Date(x.at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: '2-digit' })}</span>
                    </button>
                  ))}
                </div>
              )}
            </div>
          </div>
        )}

        <div className="px-3 pb-4 grid gap-2.5">
          {!from && <div className="text-center text-[14px] text-[rgba(60,60,67,0.62)] py-8">Pick the pickup city or airport to see who can fly it.</div>}
          {from && busy && !res && <div className="py-8 grid place-items-center"><Spinner size={20} /></div>}
          {res && (
            <div className="flex items-center gap-2 px-1 text-[12.5px] text-[rgba(60,60,67,0.7)]">
              <span className="flex-1">{res.results.length} matches near <b>{res.from?.city || res.from?.name}</b>{res.to ? <> for <b>{res.to.city || res.to.name}</b>{res.to.kind === 'heliport' ? ' (helipad: helicopters only)' : ''}</> : null}</span>
              <button type="button" className="fl-btn soft" style={{ minHeight: 34, padding: '4px 10px', fontSize: 12.5 }} onClick={() => checkArea(true)} disabled={checking}>
                {checking ? <Spinner /> : <Icon name="refresh" size={14} />}{checking ? 'Checking…' : 'Check again'}
              </button>
            </div>
          )}
          {liveSt && (
            <div className="px-1 text-[12px]" style={{ color: liveSt.st === 'skipped' || liveSt.st === 'error' ? '#B25000' : 'rgba(60,60,67,0.62)' }}>
              {liveSt.st === 'checking' ? `Checking live positions around ${from?.city || from?.name}…`
                : liveSt.st === 'done' ? `Live positions checked just now: ${liveSt.n} of our aircraft seen around ${from?.city || from?.name}.`
                  : liveSt.st === 'fresh' ? `Live positions around ${from?.city || from?.name} were checked in the last 30 minutes.`
                    : `Live check not done: ${liveSt.why}. Showing the latest known positions.`}
            </div>
          )}
          {res && res.results.length === 0 && <div className="text-center text-[14px] text-[rgba(60,60,67,0.62)] py-6">Nothing matches. Try fewer passengers or another aircraft type.</div>}
          {res?.results.map((r, i) => {
            const src = SOURCE[r.source] || SOURCE.base;
            const fit = r.fits && FITS[r.fits];
            const p = perfOf(r.cls, r.sub);
            const stop = km && p.range && km > p.range * 0.85;
            const picked = sel.includes(r.id);
            return (
              <div key={r.id} className="fl-res fl-in" style={{ animationDelay: `${Math.min(i, 8) * 40}ms`, boxShadow: picked ? '0 0 0 2px #E9C46A' : undefined }}>
                <button type="button" className={`fl-rank ${i > 2 ? 'n' : ''}`} onClick={() => toggle(r.id)} aria-pressed={picked} aria-label={picked ? `Untick ${r.reg}` : `Tick ${r.reg}`}
                  style={picked ? { background: '#248A3D', color: '#fff' } : undefined}>{picked ? '✓' : i + 1}</button>
                <div className="min-w-0">
                  <button type="button" className="text-left w-full" onClick={() => onOpen(r.id, trip)}>
                    <div className="flex items-center gap-2 flex-wrap">
                      <span className="fl-mono font-bold text-[16px]">{r.reg}</span>
                      <span className="text-[13px] text-[rgba(60,60,67,0.7)] truncate">{r.model} · {r.sub ? SUB_LABEL[r.sub] : classLabel(r.cls)}{r.seats ? ` · ${r.seats} seats` : ''}</span>
                    </div>
                    <div className="text-[13.5px] font-semibold mt-0.5 truncate">{r.partner ? '★ ' : ''}{r.operator}</div>
                  </button>
                  <div className="flex flex-wrap gap-1.5 mt-2">
                    <span className="fl-tag" style={{ color: src[1], background: `${src[1]}1F` }}>{src[0]}{r.at ? ` · ${shortPlaceName(r.at)}` : ''}{r.since && r.source !== 'base' ? ` · ${ago(r.since, now)}` : ''}</span>
                    <span className="fl-tag" style={{ color: '#0E1A2C', background: 'rgba(118,118,128,0.12)' }}>{r.km < 15 ? 'At the pickup' : `${r.km} km away${r.ferry_min != null ? ` · ≈ ${minutes(r.ferry_min)} to reach` : ''}`}</span>
                    {km && p.kmh ? <span className="fl-tag" style={{ color: '#0E1A2C', background: 'rgba(118,118,128,0.12)' }}>Trip ≈ {minutes(flightMin(km, p.kmh))}</span> : null}
                    {stop && <span className="fl-tag" style={{ color: '#B25000', background: 'rgba(255,149,0,0.14)' }}>May need a fuel stop</span>}
                    {fit && <span className="fl-tag" style={{ color: fit[1], background: fit[2] }}>{fit[0]}</span>}
                    {r.desk_state === 'available' && <span className="fl-tag" style={{ color: '#248A3D', background: 'rgba(52,199,89,0.12)' }}>Said available</span>}
                    {r.won > 0 && <span className="fl-tag" style={{ color: '#B8860B', background: 'rgba(233,196,106,0.18)' }}>Won {r.won}×</span>}
                    {r.inactive && <span className="fl-tag" style={{ color: '#6E6E73', background: 'rgba(118,118,128,0.12)' }}>Possibly inactive</span>}
                    {Number(r.f30) > 0 && <span className="fl-tag" style={{ color: '#5856D6', background: 'rgba(88,86,214,0.10)' }}>{r.f30} flight{r.f30 > 1 ? 's' : ''} in 30 days</span>}
                  </div>
                  <div className="mt-2.5"><ContactRow phone={r.phone} whatsapp={r.whatsapp} waText={`Hello, this is Book My Charter. Is ${r.reg} available${res.from ? ` from ${res.from.city || res.from.name}` : ''}${res.to ? ` to ${res.to.city || res.to.name}` : ''}${date ? ` on ${date}` : ''} for ${pax} passenger${pax > 1 ? 's' : ''}?`} /></div>
                </div>
              </div>
            );
          })}
          {res && <div className="text-[11px] text-[rgba(60,60,67,0.5)] px-1 pt-1">Distances and times are approximate (typical cruise speed + 15 min; fuel-stop warning from typical range). The operator gives the real figures.</div>}
        </div>

        <div className="sticky bottom-0 p-3" style={{ background: 'linear-gradient(180deg, rgba(247,248,250,0), #F7F8FA 35%)' }}>
          {sel.length ? (
            <div className="grid grid-cols-[auto_1fr_1fr] gap-2 items-center">
              <button type="button" className="text-[12.5px] font-semibold text-[#0A63CE] px-1" onClick={() => setSel([])}>Clear {sel.length}</button>
              <button type="button" className="fl-btn" style={{ background: '#1FA855' }} onClick={() => setPanel('ask')}>Ask {sel.length} operator{sel.length > 1 ? 's' : ''}</button>
              <button type="button" className="fl-btn gold" onClick={() => setPanel('list')}>Customer shortlist</button>
            </div>
          ) : res?.results?.length ? <div className="text-center text-[12.5px] text-[rgba(60,60,67,0.6)]">Tick the number on up to {MAX_PICK} results to ask operators or make a shortlist</div> : null}
        </div>
      </Sheet>
      {panel === 'ask' && <AskSheet items={chosen} trip={trip} leadId={initial.lead} onClose={() => setPanel(null)} />}
      {panel === 'list' && <ShortlistSheet items={chosen} trip={trip} km={km} leadId={initial.lead} onClose={() => setPanel(null)} />}
    </>
  );
}
