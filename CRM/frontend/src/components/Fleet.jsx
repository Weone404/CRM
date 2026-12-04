// Fleet (sidebar > Growth > Fleet, #/fleet). The charter desk's private view of India's non-scheduled fleet:
// a live 3D map, a clean list, and one card per aircraft with who to call. Internal only; never shown to customers.
//   #/fleet                      map + list
//   #/fleet?ac=<id>              one aircraft open
//   #/fleet/find?from&to&pax     Find aircraft (also opened from a Book My Charter lead)
// Data: api_fleet_* (migration 156). Loaded once when opened (no polling, light on the free tiers). Live positions are
// checked once a day at 05:30 IST and whenever someone presses Refresh.
import { lazy, Suspense, useEffect, useMemo, useRef, useState } from 'react';
import { rpc, run, useLoad, Spinner } from './adsKit';
import { showToast } from '../utils/toast';
import { fleetFn, liveCheck } from './fleet/parts';
import Icon from './icons';
import { useRoute, navigate, setParams } from '../utils/route';
import FleetMap from './fleet/FleetMap';
import { CLASSES, TONE, whereOf, mapPos, isSpecial, isLive, ago, classLabel, sunTimes, placeName } from './fleet/kit';
import { DueList, markDone } from './fleet/Callbacks';
import { EMPTY, enrich, test, sortRows, facets, activeChips, removeChip, parseQuery, BUILTIN_VIEWS, loadViews, saveViews, loadFilters, saveFilters, applyView, SUB_LABEL, SORTS } from './fleet/filters';
import './fleet/fleet.css';

const AircraftSheet = lazy(() => import('./fleet/AircraftSheet'));
const FindSheet = lazy(() => import('./fleet/FindSheet'));
const SettingsSheet = lazy(() => import('./fleet/SettingsSheet'));
const FilterSheet = lazy(() => import('./fleet/FilterSheet'));
const OperatorSheet = lazy(() => import('./fleet/OperatorSheet'));
const OffersSheet = lazy(() => import('./fleet/OffersSheet'));

const PAGE = 60;
// Char Dham season: the helipads the desk books most (positions of the BMC-* pads are approximate until corrected in Data checks)
const CHARDHAM = [['IN-0403', 'Sahastradhara', 30.3758, 78.0983], ['BMC-PHT', 'Phata', 30.577, 79.043], ['BMC-GPK', 'Guptkashi', 30.524, 79.079],
  ['BMC-KDN', 'Kedarnath', 30.7296, 79.0646], ['BMC-BDR', 'Badrinath', 30.745, 79.494], ['BMC-KHS', 'Kharsali', 30.955, 78.45], ['BMC-HRS', 'Harsil', 31.038, 78.744],
  ['IN-0087', 'Gauchar', 30.2846, 79.1617]];
const csvCell = (v) => { const t = v == null ? '' : String(v); return /[",\n]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t; };
// the last board is kept on this device so the page opens instantly; the fresh one replaces it a moment later
const CACHE = 'fleet.board.v1';
const readCache = () => { try { const b = JSON.parse(localStorage.getItem(CACHE)); return b?.aircraft ? hydrate(b) : null; } catch { return null; } };
const writeCache = (b) => { try { localStorage.setItem(CACHE, JSON.stringify(b)); } catch { /* full or blocked: fine, just slower next time */ } };

// The board sends each airport once ('places') and aircraft refer to it by code; put the objects back for the screens.
function hydrate(b) {
  if (!b) return b;
  const P = b.places || {};
  const pl = (code, extra) => (code && P[code] ? { c: code, ...P[code], ...extra } : null);
  b.aircraft = (b.aircraft || []).map((a) => ({ ...a, pl: pl(a.pl), home: pl(a.home, { src: a.hsrc }), desk: a.desk ? { ...a.desk, pl: pl(a.desk.pl) } : null }));
  return b;
}

export default function Fleet({ access }) {
  const route = useRoute();
  const [cached] = useState(readCache);
  const [fresh, load, error, loading] = useLoad(() => rpc('api_fleet_board').then((b) => { if (b) writeCache(b); return hydrate(b); }), [], { onFocus: false });
  const board = fresh || cached;
  const [offerStart, setOfferStart] = useState(null);
  const [showOffers, setShowOffers] = useState(false);
  const makeOffer = (a) => { setOfferStart({ aircraft_id: a.id, reg: a.reg, model: a.model, seats: a.seats ?? '', from: a.st === 'ground' ? a.pl : a.desk?.pl || null, to: a.home || null }); setShowOffers(true); };
  const [refreshing, setRefreshing] = useState(false);
  const refresh = async () => {
    setRefreshing(true);
    const r = await run(fleetFn({ job: 'sweep' }));
    setRefreshing(false);
    if (r?.skipped) showToast(r.skipped === 'daily budget used' ? 'Today’s refresh limit is used up. It resets at midnight.' : `Not refreshed: ${r.skipped}`, 'info');
    else if (r) showToast(`Refreshed: ${r.matched ?? 0} of our aircraft seen now${r.error ? ` (${r.error})` : ''}`, r.error ? 'info' : 'success');
    load();
  };
  const now = fresh?.now || Math.floor(Date.now() / 1000);
  const [cb, loadCb] = useLoad(() => rpc('api_fleet_callbacks'), [], { onFocus: true });
  const [view, setView] = useState('map');                  // phones: map | list
  const [f, setFRaw] = useState(loadFilters);               // one filter model: list, map, counts and views all read it
  const [qText, setQText] = useState(f.q || '');
  const [place, setPlace] = useState(null);                 // airport group picked on the map (when it has no code)
  const [focus, setFocus] = useState(null);
  const [limit, setLimit] = useState(PAGE);
  const [showSettings, setShowSettings] = useState(false);
  const [showFilters, setShowFilters] = useState(false);
  const [views, setViews] = useState(loadViews);
  const setF = (next) => { setFRaw(next); setLimit(PAGE); setPlace(null); if (next.q !== f.q) setQText(next.q || ''); };
  useEffect(() => { saveFilters(f); }, [f]);
  // Every filter change re-reads the board from the database (free; at most once per 15 s), so the list is never an old copy.
  // A new "near" place also checks live positions around it (1 call, once per 30 min per area).
  const lastLoad = useRef(Date.now());
  const freshen = () => { if (Date.now() - lastLoad.current > 15000) { lastLoad.current = Date.now(); load(); } };
  const firstF = useRef(true);
  useEffect(() => { if (firstF.current) { firstF.current = false; return; } freshen(); }, [f]); // eslint-disable-line react-hooks/exhaustive-deps
  const [nearLive, setNearLive] = useState(null);
  useEffect(() => {
    if (!f.near?.lat) { setNearLive(null); return undefined; }
    let alive = true;
    setNearLive('checking');
    liveCheck(f.near.lat, f.near.lon).then((r) => {
      if (!alive) return;
      setNearLive(r?.skipped ? 'skipped' : 'done');
      if (!r?.fresh && !r?.skipped) { lastLoad.current = Date.now(); load(); }
    }, () => { if (alive) setNearLive('skipped'); });
    return () => { alive = false; };
  }, [f.near?.lat, f.near?.lon]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { const t = setTimeout(() => { if (qText !== f.q) setFRaw((x) => ({ ...x, q: qText })); }, 180); return () => clearTimeout(t); }, [qText]); // eslint-disable-line react-hooks/exhaustive-deps

  const ops = useMemo(() => new Map((board?.operators || []).map((o) => [o.id, o])), [board]);
  const all = useMemo(() => (board?.aircraft || []).filter((a) => !a.hid), [board]);
  const base = useMemo(() => enrich(all, ops, board?.places || {}, now, whereOf), [all, ops, board, now]);
  const ctx = useMemo(() => ({
    now,
    emptyIds: new Set((board?.alerts || []).filter((x) => x.kind === 'empty_leg').map((x) => x.aircraft_id)),
    expired: new Set((board?.alerts || []).filter((x) => x.kind === 'aop' && x.d?.expired).map((x) => x.operator_id)),
  }), [board, now]);
  const cityList = useMemo(() => [...new Set(Object.values(board?.places || {}).map((p) => p.city).filter(Boolean))], [board]);
  // "6 seats jet near Mumbai" is understood while typing and previewed at once; Enter (or Keep) turns it into filters
  const parsed = useMemo(() => (qText.trim().length > 2 ? parseQuery(qText, { ...f, q: '' }, cityList) : null), [qText, cityList, f]);
  const eff = parsed ? parsed.f : f;
  const rows = useMemo(() => sortRows(base.filter((r) => test(r, eff, ctx) && (!place || place.ids.has(r.a.id))), eff), [base, eff, ctx, place]);
  const fc = useMemo(() => facets(base, f, ctx), [base, f, ctx]);
  const chips = activeChips(parsed ? { ...f, q: '' } : f);
  const parsedLabel = parsed ? activeChips({ ...parsed.f }).filter(([k]) => !['q', 'mode'].includes(k)).map(([, l]) => l).join(' · ') : '';
  const applyParsed = () => { if (parsed) { setF({ ...parsed.f }); setQText(parsed.f.q || ''); } };
  const quickCat = (c) => setF({ ...f, cats: f.cats.includes(c) ? f.cats.filter((x) => x !== c) : [...f.cats.filter((x) => !x.startsWith(`${c}:`)), c] });
  const saveView = () => {
    const name = window.prompt('Name this view (e.g. “Mumbai midsize jets”)');
    if (!name?.trim()) return;
    const { view, ...rest } = f; // eslint-disable-line no-unused-vars
    const v = { id: `u${Date.now()}`, name: name.trim().slice(0, 40), f: rest, mine: true };
    const next = [...views, v]; setViews(next); saveViews(next); setFRaw({ ...f, view: v.id });
  };
  const delView = (id) => { const next = views.filter((v) => v.id !== id); setViews(next); saveViews(next); if (f.view === id) setFRaw({ ...f, view: null }); };
  // the map zooms to the chosen "near" place and draws the radius
  useEffect(() => { if (f.near) setFocus({ lat: f.near.lat, lon: f.near.lon, zoom: f.radius <= 150 ? 3.2 : f.radius <= 350 ? 2.2 : 1.5, key: `near-${f.near.lat}-${f.near.lon}-${f.radius}` }); }, [f.near?.lat, f.near?.lon, f.radius]); // eslint-disable-line react-hooks/exhaustive-deps

  const counts = useMemo(() => {
    const c = { air: 0, ground: 0, today: 0, total: 0 };
    for (const a of all) {
      if (!f.special && isSpecial(a)) continue;
      c.total++;
      if (isLive(a, now)) c.air++;
      if (a.st === 'ground') c.ground++;
      if (a.seen && now - a.seen < 86400) c.today++;
    }
    return c;
  }, [all, f.special, now]);

  const selectedId = route.params?.ac || null;
  const selected = selectedId ? all.find((a) => a.id === selectedId) || (board?.aircraft || []).find((a) => a.id === selectedId) : null;
  const open = (id) => {
    setParams({ ac: id });
    const a = all.find((x) => x.id === id), p = a && mapPos(a, now);
    if (p) setFocus({ lat: p.lat, lon: p.lon, zoom: 2.6, key: `${id}-${Date.now()}` });
  };
  const findOpen = route.section === 'find';
  const exportCsv = () => {
    const head = ['Registration', 'Model', 'Type', 'Size', 'Seats', 'Operator', 'Phone', 'WhatsApp', 'Status', 'Where', 'Last seen (IST)', 'Usual base', 'Flights 30 days', 'Possibly inactive'];
    const lines = rows.map(({ a, w, o, sub }) => [a.reg, a.model, classLabel(a.cls), sub ? SUB_LABEL[sub] : '', a.seats ?? '', o?.name, o?.ph || '', o?.wa || '', w.label, w.line,
      a.seen ? new Date(a.seen * 1000).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata' }) : '', a.home ? placeName(a.home) : '', a.f30 || 0, a.inact ? 'yes' : ''].map(csvCell).join(','));
    const blob = new Blob([`\uFEFF${[head.join(','), ...lines].join('\n')}`], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob); const el = document.createElement('a');
    el.href = url; el.download = `fleet-${new Date().toISOString().slice(0, 10)}-${rows.length}.csv`; document.body.appendChild(el); el.click(); el.remove();
    setTimeout(() => URL.revokeObjectURL(url), 2000);
    showToast(`Exported ${rows.length} aircraft`, 'success');
  };
  // desk shortcuts: / search · F find aircraft · R refresh · Esc closes (built in). Ignored while typing or when a window is open.
  useEffect(() => {
    const onKey = (e) => {
      if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented) return;
      const t = e.target; if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
      if (document.querySelector('[data-modal]')) return;
      if (e.key === '/') { e.preventDefault(); setView('list'); setTimeout(() => document.querySelector('.fl-search input')?.focus(), 30); }
      else if (e.key === 'f' || e.key === 'F') { e.preventDefault(); navigate('fleet', 'find', {}, { scroll: false }); }
      else if ((e.key === 'r' || e.key === 'R') && !refreshing) { e.preventDefault(); refresh(); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });
  const kdn = f.view === 'chardham' ? sunTimes(30.7296, 79.0646, new Date(Date.now() + 5.5 * 3600e3).toISOString().slice(0, 10)) : null;
  const openFind = () => navigate('fleet', 'find', {}, { scroll: false });

  const h = board?.health;
  const okMin = h?.last_ok_at ? (Date.now() - new Date(h.last_ok_at)) / 60000 : null;
  const healthy = h?.enabled && okMin != null && okMin < 26 * 60;
  const healthText = !h ? '' : loading || nearLive === 'checking' ? 'Updating…' : !h.enabled ? 'Auto check paused' : okMin == null ? 'Not checked yet: press Refresh' : `Checked ${ago(Math.floor(new Date(h.last_ok_at) / 1000))}`;
  const alerts = board?.alerts || [];

  const kpis = [
    ['air', 'Flying now', counts.air, TONE.air],
    ['ground', 'Parked', counts.ground, TONE.ground],
    ['today', 'Seen 24 h', counts.today, '#BF5AF2'],
    ['all', f.special ? 'All aircraft' : 'Charter fleet', counts.total, '#AEAEB2'],
  ];

  return (
    <div className="fl space-y-3.5 pb-6">
      {/* header */}
      <section className="fl-hero">
        <div className="flex items-start gap-3 flex-wrap">
          <div className="flex-1 min-w-[220px]">
            <h1 className="fl-hero-title"><span>Fleet</span></h1>
            <div className="fl-hero-sub">Every non-scheduled aircraft in India: where it is, where it stays, who to call. Auto check daily at 5:30 am.</div>
          </div>
          <div className="flex items-center gap-2 flex-wrap">
            {h && <span className="fl-health" title={h.last_error || ''}><i className={healthy ? 'live' : ''} style={{ background: healthy ? undefined : h.enabled ? TONE.lost : '#8E8E93' }} />{healthText}</span>}
            <button type="button" className="fl-hbtn ghost" onClick={refresh} disabled={refreshing} aria-label="Refresh live positions" title="Checks all of India now (10 calls)">
              {refreshing ? <Spinner /> : <Icon name="refresh" size={16} />}<span>{refreshing ? 'Refreshing…' : 'Refresh'}</span></button>
            <button type="button" className="fl-hbtn ghost" onClick={() => { setOfferStart(null); setShowOffers(true); }} title="Empty-leg offers"><Icon name="zap" size={16} /><span>Offers</span></button>
            <button type="button" className="fl-hbtn ghost" onClick={() => setShowSettings(true)} aria-label="Fleet settings"><Icon name="settings" size={16} /></button>
            <button type="button" className="fl-hbtn" onClick={openFind}><Icon name="search" size={16} />Find aircraft</button>
          </div>
        </div>
        <div className="fl-kpis">
          {kpis.map(([k, label, n, col]) => (
            <button key={k} type="button" className="fl-kpi" aria-pressed={(k === 'air' || k === 'ground') ? f.status === k : k === 'today' ? f.fresh === 'today' : false}
              onClick={() => { setF(k === 'air' || k === 'ground' ? { ...f, status: f.status === k ? 'all' : k } : k === 'today' ? { ...f, fresh: f.fresh === 'today' ? null : 'today' } : { ...EMPTY, sort: f.sort }); setView('list'); }}>
              <b>{board ? n : '—'}</b><small><i style={{ background: col }} />{label}</small>
            </button>
          ))}
        </div>
      </section>

      {error && !board && <div className="fl-panel p-4 text-[14px]">{error} <button type="button" className="text-[#0A63CE] font-semibold ml-2" onClick={load}>Try again</button></div>}
      {error && board && <div className="text-[12.5px] text-[#B25000] px-1">Couldn’t load the latest; showing the last data. <button type="button" className="font-semibold underline" onClick={load}>Try again</button></div>}

      {/* alerts: possible empty legs, permits running out */}
      {cb?.due?.length > 0 && (
        <section className="fl-panel p-3 fl-in" aria-label="Call backs due">
          <div className="text-[12px] font-bold uppercase tracking-wide text-[#C0271D] px-1">Call back today · {cb.due.length}</div>
          <div className="px-1"><DueList items={cb.due} onDone={(c) => markDone(c).then((r) => r && loadCb())} onOpen={(c) => (c.aircraft_id ? open(c.aircraft_id) : setParams({ op: c.operator_id }))} /></div>
        </section>
      )}

      {alerts.length > 0 && (
        <div className="fl-alerts" aria-label="Needs attention">
          {ctx.emptyIds.size > 1 && <button type="button" className="fl-alert" onClick={() => { setF(applyView(BUILTIN_VIEWS.find((v) => v.id === 'empty'))); setView('list'); }}>
            <div className="fl-alert-k" style={{ color: '#248A3D' }}>Empty legs</div><div className="font-semibold text-[14.5px] mt-1">See all {ctx.emptyIds.size} on the map</div></button>}
          {alerts.slice(0, 12).map((x, i) => (x.kind === 'empty_leg' ? (
            <button key={i} type="button" className="fl-alert fl-in" style={{ animationDelay: `${i * 40}ms` }} onClick={() => open(x.aircraft_id)}>
              <div className="fl-alert-k" style={{ color: '#248A3D' }}>Possible empty leg</div>
              <div className="font-semibold text-[14.5px] mt-1"><span className="fl-mono">{x.d.reg}</span> at {x.d.at_city || x.d.at}</div>
              <div className="text-[12.5px] text-[rgba(60,60,67,0.65)]">{x.d.model}{x.d.seats ? ` · ${x.d.seats} seats` : ''} · base {x.d.home_city || x.d.home} ({x.d.km} km) · landed {ago(Math.floor(new Date(x.at) / 1000), now)}</div>
            </button>
          ) : (
            <div key={i} className="fl-alert">
              <div className="fl-alert-k" style={{ color: x.d.expired ? '#D70015' : '#B25000' }}>{x.d.expired ? 'Permit expired' : 'Permit expiring'}</div>
              <div className="font-semibold text-[14px] mt-1 truncate">{x.d.name}</div>
              <div className="text-[12.5px] text-[rgba(60,60,67,0.65)]">AOP {x.d.aop} · valid till {new Date(x.d.until).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })}</div>
            </div>
          )))}
        </div>
      )}

      <div className="fl-seg" role="tablist" aria-label="View">
        <button type="button" role="tab" aria-selected={view === 'map'} onClick={() => setView('map')}>Map</button>
        <button type="button" role="tab" aria-selected={view === 'list'} onClick={() => setView('list')}>List · {rows.length}</button>
      </div>

      <div className="fl-main">
        <div className={view === 'map' ? '' : 'hidden lg:block'}>
          <FleetMap aircraft={rows.map((r) => r.a)} now={now} selectedId={selectedId} focus={focus}
            ring={eff.near ? { lat: eff.near.lat, lon: eff.near.lon, km: eff.radius } : null}
            onSelect={open} onPlace={(g) => { setPlace({ key: g.key, ids: new Set(g.list.map((a) => a.id)) }); setLimit(PAGE); setView('list'); }} />
        </div>

        <section className={`fl-panel ${view === 'list' ? '' : 'hidden lg:block'}`} aria-label="Aircraft">
          <div className="p-3 grid gap-2.5">
            <div className="fl-search"><Icon name="search" size={16} />
              <input value={qText} onChange={(e) => setQText(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && parsed) { e.preventDefault(); applyParsed(); } }}
                placeholder="Try “6 seats jet near Delhi” or VT-…" aria-label="Search aircraft" enterKeyHint="search" />
              {qText && <button type="button" onClick={() => { setQText(''); setF({ ...f, q: '' }); }} aria-label="Clear search"><Icon name="close" size={15} /></button>}
            </div>
            {parsed && parsedLabel && (
              <button type="button" className="fl-suggest fl-in text-left" onClick={applyParsed}>
                <Icon name="zap" size={14} /><span className="flex-1 min-w-0"><b>Showing:</b> {parsedLabel}{parsed.f.q ? ` · “${parsed.f.q}”` : ''}</span><span className="text-[12px] font-bold">Keep ↵</span>
              </button>
            )}
            <div className="flex items-center gap-2">
              <button type="button" className="fl-filterbtn" onClick={() => setShowFilters(true)} aria-label="Open filters">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round"><path d="M4 6h16M7 12h10M10 18h4" /></svg>Filters{chips.length > 0 && <b>{chips.length}</b>}
              </button>
              <div className="fl-chips flex-1 min-w-0">
                {CLASSES.map((c) => <button key={c.id} type="button" className="fl-chip" aria-pressed={f.cats.includes(c.id) || f.cats.some((t) => t.startsWith(`${c.id}:`))} onClick={() => quickCat(c.id)}>{c.label}</button>)}
              </div>
              <label className="fl-sort shrink-0"><span className="sr-only">Sort</span>
                <select value={f.sort} onChange={(e) => setF({ ...f, sort: e.target.value })}>
                  {SORTS.map(([k, l]) => <option key={k} value={k} disabled={k === 'nearest' && !f.near}>{l}</option>)}
                </select>
              </label>
            </div>
            <div className="fl-chips" aria-label="Saved views">
              {[...BUILTIN_VIEWS, ...views].map((v) => (
                <span key={v.id} className="inline-flex shrink-0">
                  <button type="button" className="fl-view" aria-pressed={f.view === v.id} onClick={() => (f.view === v.id ? setF({ ...EMPTY, sort: f.sort }) : setF(applyView(v)))}>{v.name}</button>
                  {v.mine && f.view === v.id && <button type="button" className="ml-1 text-[12px] text-[#D70015] font-semibold" onClick={() => delView(v.id)} aria-label={`Delete view ${v.name}`}>Delete</button>}
                </span>
              ))}
              {chips.length > 0 && !f.view && <button type="button" className="fl-view" style={{ color: '#0A63CE' }} onClick={saveView}>+ Save view</button>}
              <button type="button" className="fl-view shrink-0" onClick={exportCsv} disabled={!rows.length} title="Download what the list shows (CSV, opens in Excel)">⤓ CSV · {rows.length}</button>
            </div>
            {chips.length > 0 && (
              <div className="fl-active">
                {chips.map(([k, l]) => <span key={k} className="fl-achip">{l}<button type="button" onClick={() => setF({ ...removeChip(f, k), view: null })} aria-label={`Remove ${l}`}><Icon name="close" size={11} /></button></span>)}
                <button type="button" className="text-[12.5px] font-semibold text-[#0A63CE] px-1" onClick={() => setF({ ...EMPTY, sort: f.sort })}>Clear all</button>
              </div>
            )}
            {f.view === 'chardham' && (
              <div className="rounded-2xl p-3 fl-in" style={{ background: 'rgba(233,196,106,0.14)' }}>
                <div className="text-[13px]"><b>Char Dham</b> · Kedarnath today: sunrise {kdn?.rise} · sunset <b>{kdn?.set}</b> IST. Helicopters fly in daylight only.</div>
                <div className="fl-chips mt-2" aria-label="Helipads">
                  {CHARDHAM.map(([id, name, lat, lon]) => (
                    <button key={id} type="button" className="fl-chip" aria-pressed={f.near?.code === id}
                      onClick={() => setF({ ...f, near: { code: id, name, city: name, lat, lon }, radius: f.near?.code === id ? f.radius : 50 })}>{name}</button>
                  ))}
                </div>
                <button type="button" className="text-[12.5px] font-semibold text-[#0A63CE] mt-2" onClick={() => navigate('fleet', 'find', { from: 'Dehradun', to: 'BMC-KDN', cls: 'helicopter' }, { scroll: false })}>Find helicopters Dehradun → Kedarnath ›</button>
              </div>
            )}
            {place && (
              <div className="flex items-center gap-2 text-[13px] font-semibold px-1">
                <Icon name="pin" size={14} />{place.ids.size} aircraft at {place.key}
                <button type="button" className="ml-auto text-[#0A63CE]" onClick={() => setPlace(null)}>Show all</button>
              </div>
            )}
          </div>
          {!board && !error && Array.from({ length: 6 }).map((_, i) => <div key={i} className="fl-row"><div className="fl-row-icon" style={{ opacity: 0.25 }} /><div className="h-3 rounded bg-[rgba(118,118,128,0.15)] w-2/3" /><div /></div>)}
          {board && rows.length === 0 && <div className="p-8 text-center text-[14px] text-[rgba(60,60,67,0.62)]">No aircraft match these filters. <button type="button" className="text-[#0A63CE] font-semibold" onClick={() => setF({ ...EMPTY, sort: f.sort })}>Clear all</button></div>}
          <div>
            {rows.slice(0, limit).map(({ a, w, sub, dist }, i) => {
              const o = ops.get(a.op);
              return (
                <button key={a.id} type="button" className={`fl-row ${i < 14 ? 'fl-in' : ''}`} style={i < 14 ? { animationDelay: `${i * 22}ms` } : undefined}
                  aria-current={a.id === selectedId} onClick={() => open(a.id)}>
                  <span className="fl-row-icon" aria-hidden="true"><Icon name={a.cls === 'helicopter' ? 'heli' : 'plane'} size={18} /><i style={{ background: w.tone }} /></span>
                  <span className="min-w-0">
                    <span className="flex items-baseline gap-2"><span className="fl-mono fl-row-reg whitespace-nowrap">{a.reg}</span><span className="text-[12.5px] text-[rgba(60,60,67,0.7)] truncate">{a.model}</span></span>
                    <span className="block fl-row-sub">{a.inact ? <span className="fl-tag mr-1" style={{ color: '#6E6E73', background: 'rgba(118,118,128,0.12)', padding: '0 6px' }}>Possibly inactive</span> : null}{o?.partner ? '★ ' : ''}{o?.name}{a.seats ? ` · ${a.seats} seats` : a.sn ? ` · ${a.sn === 'cargo' ? 'Cargo' : 'Aerial work'}` : ''} · {sub ? SUB_LABEL[sub] : classLabel(a.cls)}{dist != null && f.near ? ` · ${Math.round(dist)} km` : ''}{a.f30 ? ` · ${a.f30} flight${a.f30 > 1 ? 's' : ''}/30d` : ''}</span>
                  </span>
                  <span className="fl-row-st" style={{ color: w.tone === TONE.unseen ? 'rgba(60,60,67,0.55)' : w.key === 'ground' ? '#0A63CE' : w.key === 'air' ? '#248A3D' : w.key === 'lost' ? '#B25000' : w.key === 'desk' ? '#9A7A1E' : w.tone }}>
                    {w.label}<small>{[w.line, w.when].filter(Boolean).join(' · ')}</small>
                  </span>
                </button>
              );
            })}
          </div>
          {rows.length > limit && <button type="button" className="w-full py-3 text-[14px] font-semibold text-[#0A63CE] border-t border-[rgba(60,60,67,0.12)]" onClick={() => setLimit(limit + PAGE * 2)}>Show more ({rows.length - limit})</button>}
          {board?.list && <div className="px-4 py-3 text-[11.5px] text-[rgba(60,60,67,0.5)] border-t border-[rgba(60,60,67,0.12)]">DGCA NSOP list as on {new Date(board.list.date).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })} · live positions from adsb.lol (ODbL)</div>}
        </section>
      </div>

      <Suspense fallback={null}>
        {selected && !findOpen && (
          <AircraftSheet key={selected.id} row={selected} op={ops.get(selected.op)} now={now} canManage={!!access?.can_manage} leadId={route.params?.lead}
            trip={{ from: route.params?.tf, to: route.params?.tt }}
            onClose={() => setParams({ ac: undefined, tf: undefined, tt: undefined })} onChanged={() => { load(); loadCb(); }}
            onOperator={(id) => setParams({ op: id })} onOffer={makeOffer} />
        )}
        {findOpen && (
          <FindSheet initial={route.params || {}} now={now} onClose={() => { navigate('fleet', null, {}, { scroll: false }); loadCb(); }}
            onOpen={(id, t) => navigate('fleet', null, { ac: id, lead: route.params?.lead, tf: t?.from, tt: t?.to }, { scroll: false })} onShowOnMap={setFocus} onRefreshed={() => { lastLoad.current = Date.now(); load(); }} />
        )}
        {showFilters && <FilterSheet f={f} set={(n) => setF({ ...n, view: null })} counts={fc} total={rows.length} onClose={() => { setShowFilters(false); freshen(); }} />}
        {route.params?.op && !findOpen && <OperatorSheet key={route.params.op} id={route.params.op} now={now} onClose={() => setParams({ op: undefined })} onOpen={(id) => setParams({ op: undefined, ac: id })} />}
        {showOffers && <OffersSheet start={offerStart} onClose={() => { setShowOffers(false); setOfferStart(null); }} onOpen={(id) => { setShowOffers(false); open(id); }} />}
        {showSettings && <SettingsSheet health={board?.health} list={board?.list} canManage={!!access?.can_manage} isAdmin={!!access?.is_admin} onClose={() => setShowSettings(false)} onChanged={load}
          onOperator={(id) => { setShowSettings(false); setParams({ op: id }); }} />}
      </Suspense>
    </div>
  );
}
