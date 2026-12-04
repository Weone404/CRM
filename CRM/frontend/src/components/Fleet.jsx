// Fleet (sidebar > Growth > Fleet, #/fleet). The charter desk's private view of India's non-scheduled fleet:
// a live 3D map, a clean list, and one card per aircraft with who to call. Internal only; never shown to customers.
//   #/fleet                      map + list
//   #/fleet?ac=<id>              one aircraft open
//   #/fleet/find?from&to&pax     Find aircraft (also opened from a Book My Charter lead)
// Data: api_fleet_* (migration 156). Loaded once when opened (no polling, light on the free tiers). Live positions are
// checked once a day at 05:30 IST and whenever someone presses Refresh.
import { lazy, Suspense, useMemo, useState } from 'react';
import { rpc, run, useLoad, Spinner } from './adsKit';
import { showToast } from '../utils/toast';
import { fleetFn } from './fleet/parts';
import Icon from './icons';
import { useRoute, navigate, setParams } from '../utils/route';
import FleetMap from './fleet/FleetMap';
import { CLASSES, TONE, whereOf, mapPos, isSpecial, isLive, ago, classLabel } from './fleet/kit';
import './fleet/fleet.css';

const AircraftSheet = lazy(() => import('./fleet/AircraftSheet'));
const FindSheet = lazy(() => import('./fleet/FindSheet'));
const SettingsSheet = lazy(() => import('./fleet/SettingsSheet'));

const STATUS = [['all', 'All'], ['air', 'Flying'], ['ground', 'Parked'], ['lost', 'Last seen flying'], ['desk', 'Confirmed'], ['unseen', 'Not seen yet']];
const SEATS = [0, 4, 6, 8, 12];
const ORDER = { air: 0, desk: 1, ground: 2, lost: 3, unseen: 4 };
const PAGE = 60;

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
  const [board, load, error] = useLoad(() => rpc('api_fleet_board').then(hydrate), [], { onFocus: false });
  const [refreshing, setRefreshing] = useState(false);
  const refresh = async () => {
    setRefreshing(true);
    const r = await run(fleetFn({ job: 'sweep' }));
    setRefreshing(false);
    if (r?.skipped) showToast(r.skipped === 'daily budget used' ? 'Today’s refresh limit is used up. It resets at midnight.' : `Not refreshed: ${r.skipped}`, 'info');
    else if (r) showToast(`Refreshed: ${r.matched ?? 0} of our aircraft seen now${r.error ? ` (${r.error})` : ''}`, r.error ? 'info' : 'success');
    load();
  };
  const now = board?.now || Math.floor(Date.now() / 1000);
  const [view, setView] = useState('map');                  // phones: map | list
  const [q, setQ] = useState('');
  const [cls, setCls] = useState([]);
  const [status, setStatus] = useState('all');
  const [seats, setSeats] = useState(0);
  const [special, setSpecial] = useState(false);
  const [place, setPlace] = useState(null);                 // airport group picked on the map
  const [focus, setFocus] = useState(null);
  const [limit, setLimit] = useState(PAGE);
  const [showSettings, setShowSettings] = useState(false);

  const ops = useMemo(() => new Map((board?.operators || []).map((o) => [o.id, o])), [board]);
  const all = useMemo(() => (board?.aircraft || []).filter((a) => !a.hid), [board]);
  const rows = useMemo(() => {
    const term = q.trim().toLowerCase();
    return all.map((a) => ({ a, w: whereOf(a, now) })).filter(({ a, w }) => {
      if (!special && isSpecial(a)) return false;
      if (cls.length && !cls.includes(a.cls)) return false;
      if (seats && !(a.seats >= seats)) return false;
      if (status !== 'all' && w.key !== status) return false;
      if (place && !place.ids.has(a.id)) return false;
      if (!term) return true;
      const o = ops.get(a.op);
      return `${a.reg} ${a.reg.replace('-', '')} ${a.model} ${o?.name || ''} ${o?.city || ''} ${a.pl?.city || ''} ${a.pl?.c || ''} ${a.home?.city || ''}`.toLowerCase().includes(term);
    }).sort((x, y) => (ORDER[x.w.key] - ORDER[y.w.key]) || ((y.a.seen || 0) - (x.a.seen || 0)) || x.a.reg.localeCompare(y.a.reg));
  }, [all, ops, q, cls, status, seats, special, place, now]);

  const counts = useMemo(() => {
    const c = { air: 0, ground: 0, today: 0, total: 0 };
    for (const a of all) {
      if (!special && isSpecial(a)) continue;
      c.total++;
      if (isLive(a, now)) c.air++;
      if (a.st === 'ground') c.ground++;
      if (a.seen && now - a.seen < 86400) c.today++;
    }
    return c;
  }, [all, special, now]);

  const selectedId = route.params?.ac || null;
  const selected = selectedId ? all.find((a) => a.id === selectedId) || (board?.aircraft || []).find((a) => a.id === selectedId) : null;
  const open = (id) => {
    setParams({ ac: id });
    const a = all.find((x) => x.id === id), p = a && mapPos(a, now);
    if (p) setFocus({ lat: p.lat, lon: p.lon, zoom: 2.6, key: `${id}-${Date.now()}` });
  };
  const findOpen = route.section === 'find';
  const openFind = () => navigate('fleet', 'find', {}, { scroll: false });

  const h = board?.health;
  const okMin = h?.last_ok_at ? (Date.now() - new Date(h.last_ok_at)) / 60000 : null;
  const healthy = h?.enabled && okMin != null && okMin < 26 * 60;
  const healthText = !h ? '' : !h.enabled ? 'Auto check paused' : okMin == null ? 'Not checked yet: press Refresh' : `Checked ${ago(Math.floor(new Date(h.last_ok_at) / 1000))}`;
  const alerts = board?.alerts || [];

  const kpis = [
    ['air', 'Flying now', counts.air, TONE.air],
    ['ground', 'Parked', counts.ground, TONE.ground],
    ['today', 'Seen 24 h', counts.today, '#BF5AF2'],
    ['all', special ? 'All aircraft' : 'Charter fleet', counts.total, '#AEAEB2'],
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
            <button type="button" className="fl-hbtn ghost" onClick={() => setShowSettings(true)} aria-label="Fleet settings"><Icon name="settings" size={16} /></button>
            <button type="button" className="fl-hbtn" onClick={openFind}><Icon name="search" size={16} />Find aircraft</button>
          </div>
        </div>
        <div className="fl-kpis">
          {kpis.map(([k, label, n, col]) => (
            <button key={k} type="button" className="fl-kpi" aria-pressed={(k === 'air' || k === 'ground') && status === k}
              onClick={() => { setStatus(k === 'air' || k === 'ground' ? (status === k ? 'all' : k) : 'all'); setView('list'); }}>
              <b>{board ? n : '—'}</b><small><i style={{ background: col }} />{label}</small>
            </button>
          ))}
        </div>
      </section>

      {error && !board && <div className="fl-panel p-4 text-[14px]">{error} <button type="button" className="text-[#0A63CE] font-semibold ml-2" onClick={load}>Try again</button></div>}
      {error && board && <div className="text-[12.5px] text-[#B25000] px-1">Couldn’t load the latest; showing the last data. <button type="button" className="font-semibold underline" onClick={load}>Try again</button></div>}

      {/* alerts: possible empty legs, permits running out */}
      {alerts.length > 0 && (
        <div className="fl-alerts" aria-label="Needs attention">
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
            onSelect={open} onPlace={(g) => { setPlace({ key: g.key, ids: new Set(g.list.map((a) => a.id)) }); setView('list'); }} />
        </div>

        <section className={`fl-panel ${view === 'list' ? '' : 'hidden lg:block'}`} aria-label="Aircraft">
          <div className="p-3 grid gap-2.5">
            <div className="fl-search"><Icon name="search" size={16} />
              <input value={q} onChange={(e) => { setQ(e.target.value); setLimit(PAGE); }} placeholder="Registration, operator, model or city" aria-label="Search aircraft" />
              {q && <button type="button" onClick={() => setQ('')} aria-label="Clear search"><Icon name="close" size={15} /></button>}
            </div>
            <div className="fl-chips">
              {CLASSES.map((c) => <button key={c.id} type="button" className="fl-chip" aria-pressed={cls.includes(c.id)} onClick={() => { setCls(cls.includes(c.id) ? cls.filter((x) => x !== c.id) : [...cls, c.id]); setLimit(PAGE); }}>{c.label}</button>)}
              <button type="button" className="fl-chip" aria-pressed={special} onClick={() => setSpecial(!special)} title="Cargo, aerial work and balloons">Cargo & special</button>
            </div>
            <div className="fl-chips">
              {STATUS.map(([k, l]) => <button key={k} type="button" className="fl-chip" aria-pressed={status === k} onClick={() => { setStatus(k); setLimit(PAGE); }}>{l}</button>)}
              <span className="w-px bg-[rgba(60,60,67,0.15)] mx-0.5" />
              {SEATS.map((n) => <button key={n} type="button" className="fl-chip" aria-pressed={seats === n} onClick={() => setSeats(n)}>{n ? `${n}+ seats` : 'Any seats'}</button>)}
            </div>
            {place && (
              <div className="flex items-center gap-2 text-[13px] font-semibold px-1">
                <Icon name="pin" size={14} />{place.ids.size} aircraft at {place.key}
                <button type="button" className="ml-auto text-[#0A63CE]" onClick={() => setPlace(null)}>Show all</button>
              </div>
            )}
          </div>
          {!board && !error && Array.from({ length: 6 }).map((_, i) => <div key={i} className="fl-row"><div className="fl-row-icon" style={{ opacity: 0.25 }} /><div className="h-3 rounded bg-[rgba(118,118,128,0.15)] w-2/3" /><div /></div>)}
          {board && rows.length === 0 && <div className="p-8 text-center text-[14px] text-[rgba(60,60,67,0.62)]">No aircraft match these filters.</div>}
          <div>
            {rows.slice(0, limit).map(({ a, w }, i) => {
              const o = ops.get(a.op);
              return (
                <button key={a.id} type="button" className={`fl-row ${i < 14 ? 'fl-in' : ''}`} style={i < 14 ? { animationDelay: `${i * 22}ms` } : undefined}
                  aria-current={a.id === selectedId} onClick={() => open(a.id)}>
                  <span className="fl-row-icon" aria-hidden="true"><Icon name={a.cls === 'helicopter' ? 'heli' : 'plane'} size={18} /><i style={{ background: w.tone }} /></span>
                  <span className="min-w-0">
                    <span className="flex items-baseline gap-2"><span className="fl-mono fl-row-reg whitespace-nowrap">{a.reg}</span><span className="text-[12.5px] text-[rgba(60,60,67,0.7)] truncate">{a.model}</span></span>
                    <span className="block fl-row-sub">{o?.partner ? '★ ' : ''}{o?.name}{a.seats ? ` · ${a.seats} seats` : a.sn ? ` · ${a.sn === 'cargo' ? 'Cargo' : 'Aerial work'}` : ''} · {classLabel(a.cls)}</span>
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
            onClose={() => setParams({ ac: undefined })} onChanged={load} />
        )}
        {findOpen && (
          <FindSheet initial={route.params || {}} now={now} onClose={() => navigate('fleet', null, {}, { scroll: false })}
            onOpen={(id) => navigate('fleet', null, { ac: id, lead: route.params?.lead }, { scroll: false })} onShowOnMap={setFocus} />
        )}
        {showSettings && <SettingsSheet health={board?.health} list={board?.list} canManage={!!access?.can_manage} isAdmin={!!access?.is_admin} onClose={() => setShowSettings(false)} onChanged={load} />}
      </Suspense>
    </div>
  );
}
