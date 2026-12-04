// Fleet > Filters: location (Region > City > Area), near a place, category > size, seats, status, freshness, trust.
// Every option shows how many aircraft it would give, so nobody picks a filter that returns nothing.
import { Sheet, CloseX, PlacePicker } from './parts';
import { CATS, SEAT_BANDS, STATUS, FRESH, DESK, REGIONS, EMPTY, SORTS } from './filters';

function Opt({ on, n, children, onClick, disabled }) {
  const off = !on && (disabled || n === 0);
  return (
    <button type="button" className="fl-opt fl-fopt" aria-pressed={!!on} onClick={onClick} disabled={off} style={off ? { opacity: 0.38 } : undefined}>
      {children}{n != null && <span className="fl-fn">{n}</span>}
    </button>
  );
}
function Sec({ title, hint, children }) {
  return (
    <div className="fl-card">
      <h4>{title}</h4>
      {hint && <div className="text-[12px] text-[rgba(60,60,67,0.6)] -mt-1.5 mb-2.5">{hint}</div>}
      <div className="flex flex-wrap gap-2">{children}</div>
    </div>
  );
}

export default function FilterSheet({ f, set, counts, total, onClose }) {
  const tog = (k, v) => set({ ...f, [k]: f[k] === v ? (k === 'status' ? 'all' : null) : v });
  const togCat = (t) => {
    const [c, s] = t.split(':');
    let cats = f.cats.includes(t) ? f.cats.filter((x) => x !== t) : [...f.cats, t];
    if (s) cats = cats.filter((x) => x !== c);                    // a size replaces "all jets"
    else cats = cats.filter((x) => !x.startsWith(`${c}:`));       // "all jets" replaces sizes
    set({ ...f, cats });
  };
  const groups = Object.entries(counts.group).filter(([g]) => g).sort((a, b) => b[1] - a[1]);
  const areas = Object.entries(counts.area).sort((a, b) => b[1] - a[1]);
  const showAreas = f.mode !== 'office' && (f.group || f.region);
  const RAD = [25, 50, 100, 300, 500, 1000];

  return (
    <Sheet onClose={onClose} label="Filters" head={(
      <div className="flex items-start gap-3">
        <div className="flex-1"><div className="text-[22px] font-bold tracking-tight">Filters</div>
          <div className="text-[13px] text-[rgba(220,235,255,0.65)]">{total} aircraft match</div></div>
        <CloseX onClick={onClose} />
      </div>
    )}>
      <Sec title="Location" hint="Region, then city, then the airfield. Counts update as you pick.">
        <div className="fl-tabs w-full" role="tablist" aria-label="Location means">
          {[['now', 'Now (best known)'], ['base', 'Usual base'], ['office', 'Operator office']].map(([k, l]) => (
            <button key={k} type="button" role="tab" aria-selected={f.mode === k} onClick={() => set({ ...f, mode: k, area: k === 'office' ? null : f.area })}>{l}</button>
          ))}
        </div>
        <div className="w-full text-[11.5px] text-[rgba(60,60,67,0.55)]">
          {f.mode === 'now' ? 'Best known position: confirmed by your desk, else last seen parked, else its usual base.' : f.mode === 'base' ? 'Where it usually stays (learned from sightings; the operator’s city until then).' : 'The operator’s office city on the DGCA list.'}
        </div>
        <div className="w-full text-[12px] font-semibold text-[rgba(60,60,67,0.62)] mt-1">Region</div>
        {REGIONS.map((r) => <Opt key={r} on={f.region === r} n={counts.region[r] || 0} onClick={() => set({ ...f, region: f.region === r ? null : r, group: null, area: null })}>{r}</Opt>)}
        {groups.length > 0 && <div className="w-full text-[12px] font-semibold text-[rgba(60,60,67,0.62)] mt-1">City</div>}
        {groups.slice(0, f.region ? 40 : 14).map(([g, n]) => <Opt key={g} on={f.group === g} n={n} onClick={() => set({ ...f, group: f.group === g ? null : g, area: null })}>{g}</Opt>)}
        {showAreas && areas.length > 0 && <div className="w-full text-[12px] font-semibold text-[rgba(60,60,67,0.62)] mt-1">Area (airport / helipad)</div>}
        {showAreas && areas.map(([code, n]) => {
          const p = counts.areaNames[code];
          return <Opt key={code} on={f.area === code} n={n} onClick={() => set({ ...f, area: f.area === code ? null : code, areaLabel: p?.n || code })}>{p?.n ? p.n.replace(/ Airport.*$/, '').replace(/ \/ .*$/, '') : code}</Opt>;
        })}
      </Sec>

      <div className="fl-card">
        <h4>Near a place</h4>
        <PlacePicker localities value={f.near ? { ident: f.near.code || `geo:${f.near.lat},${f.near.lon}`, code: f.near.code, name: f.near.name, city: f.near.city, kind: f.near.kind, lat: f.near.lat } : null}
          onChange={(p) => set({ ...f, near: p ? { code: p.code, name: p.name, city: p.city, lat: p.lat, lon: p.lon, kind: p.kind === 'locality' ? 'locality' : undefined,
            air: p.nearest?.airport ? `${p.nearest.airport.iata || p.nearest.airport.code} ${p.nearest.airport.km} km` : undefined } : null, sort: p ? 'smart' : f.sort })}
          placeholder="Area, city, airport or helipad" />
        {f.near?.kind === 'locality' && f.near.air && <div className="text-[12px] text-[rgba(60,60,67,0.6)] mt-1.5">Nearest airport: {f.near.air}</div>}
        <div className="flex flex-wrap gap-2 mt-2.5">
          {RAD.map((r) => <Opt key={r} on={f.radius === r} disabled={!f.near} onClick={() => set({ ...f, radius: r })}>{r} km</Opt>)}
          {f.near && <button type="button" className="text-[13px] font-semibold text-[#0A63CE] ml-1" onClick={() => set({ ...f, near: null })}>Clear</button>}
        </div>
      </div>

      <Sec title="Category">
        {CATS.map((c) => (
          <div key={c.id} className="w-full">
            <div className="flex flex-wrap gap-2">
              <Opt on={f.cats.includes(c.id)} n={counts.cats[c.id] || 0} onClick={() => togCat(c.id)}>{c.label}</Opt>
              {c.subs.map(([s, l]) => <Opt key={s} on={f.cats.includes(`${c.id}:${s}`)} n={counts.cats[`${c.id}:${s}`] || 0} onClick={() => togCat(`${c.id}:${s}`)}>{l}</Opt>)}
            </div>
          </div>
        ))}
        <Opt on={f.special} n={counts.special} onClick={() => set({ ...f, special: !f.special })}>Include cargo & special</Opt>
      </Sec>

      <Sec title="Seats">
        {SEAT_BANDS.map(([k, l]) => <Opt key={k} on={f.seats === k} n={counts.seats[k] || 0} onClick={() => tog('seats', k)}>{l}</Opt>)}
      </Sec>

      <Sec title="Status">
        {STATUS.map(([k, l]) => <Opt key={k} on={f.status === k} n={counts.status[k] || 0} onClick={() => tog('status', k)}>{l}</Opt>)}
      </Sec>

      <Sec title="Freshness & trust">
        {FRESH.map(([k, l]) => <Opt key={k} on={f.fresh === k} n={counts.fresh[k] || 0} onClick={() => tog('fresh', k)}>{l}</Opt>)}
        {DESK.map(([k, l]) => <Opt key={k} on={f.desk === k} n={counts.desk[k] || 0} onClick={() => tog('desk', k)}>{l}</Opt>)}
        <Opt on={f.partner} onClick={() => set({ ...f, partner: !f.partner })}>★ Partners only</Opt>
        <Opt on={f.permit} onClick={() => set({ ...f, permit: !f.permit })}>Permit valid</Opt>
      </Sec>

      <Sec title="Sort">
        {SORTS.map(([k, l]) => <Opt key={k} on={f.sort === k} disabled={k === 'nearest' && !f.near} onClick={() => set({ ...f, sort: k })}>{l}</Opt>)}
      </Sec>

      <div className="sticky bottom-0 p-3 flex gap-2" style={{ background: 'linear-gradient(180deg, rgba(247,248,250,0), #F7F8FA 30%)' }}>
        <button type="button" className="fl-btn soft flex-1" onClick={() => set({ ...EMPTY, sort: f.sort })}>Clear all</button>
        <button type="button" className="fl-btn gold flex-[2]" onClick={onClose}>Show {total} aircraft</button>
      </div>
    </Sheet>
  );
}
