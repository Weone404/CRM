// Fleet > Settings > Data checks: small gaps in the DGCA data that cost the desk time, each with a one-tap fix.
import { useState } from 'react';
import { rpc, run, useLoad, Spinner } from '../adsKit';

export default function DataChecks({ canManage, onOperator }) {
  const [q, load] = useLoad(() => rpc('api_fleet_quality'), []);
  const [open, setOpen] = useState(null);
  const [pos, setPos] = useState({});
  if (!q) return <div className="fl-card"><h4>Data checks</h4><Spinner /></div>;
  const savePlace = (p) => {
    const m = String(pos[p.ident] || '').match(/(-?\d+(?:\.\d+)?)\s*[, ]\s*(-?\d+(?:\.\d+)?)/);
    if (!m) { run(Promise.reject(new Error('Paste the position as “latitude, longitude” (from Google Maps)'))); return; }
    run(rpc('api_fleet_place_save', { p_ident: p.ident, p_lat: Number(m[1]), p_lon: Number(m[2]) }), 'Position saved').then((r) => { if (r) { setPos({ ...pos, [p.ident]: '' }); load(); } });
  };
  const items = [
    ['no_mobile', `${q.no_mobile.length} operators have no mobile number`, 'WhatsApp can’t reach them. Open one and add the number of the person who answers.'],
    ['shared_phone', `${q.shared_phone.length} numbers are listed for more than one operator`, 'Usually a shared office or agent: check who answers before quoting.'],
    ['moved', `${q.moved.length} aircraft changed operator in the last list update`, 'Old notes stay with the previous operator.'],
    ['approx_places', `${q.approx_places.length} helipads have a guessed position`, canManage ? 'Paste the exact position from Google Maps to fix distances.' : 'A Fleet manager can fix these.'],
  ].filter(([k]) => q[k]?.length);
  return (
    <div className="fl-card">
      <h4>Data checks</h4>
      {!items.length && <div className="text-[13px] text-[rgba(60,60,67,0.62)]">Nothing to fix.</div>}
      {items.map(([k, title, hint]) => (
        <div key={k} className="py-2" style={{ borderTop: '1px solid var(--line)' }}>
          <button type="button" className="w-full text-left" onClick={() => setOpen(open === k ? null : k)} aria-expanded={open === k}>
            <div className="text-[14px] font-semibold">{title} <span className="text-[#0A63CE] text-[12.5px]">{open === k ? 'Hide' : 'Show'}</span></div>
            <div className="text-[12px] text-[rgba(60,60,67,0.6)]">{hint}</div>
          </button>
          {open === k && (
            <div className="grid gap-1 mt-2 max-h-[320px] overflow-auto text-[13px]">
              {k === 'no_mobile' && q.no_mobile.map((o) => (
                <button key={o.id} type="button" className="flex gap-2 text-left py-1" onClick={() => onOperator(o.id)}>
                  <span className="flex-1 min-w-0 truncate font-semibold text-[#0A63CE]">{o.name}</span><span className="text-[rgba(60,60,67,0.55)] shrink-0">{o.city}{o.phone ? ` · ${o.phone}` : ''}</span>
                </button>
              ))}
              {k === 'shared_phone' && q.shared_phone.map((x) => <div key={x.phone} className="py-1"><span className="fl-mono">{x.phone}</span>: {x.operators.join(', ')}</div>)}
              {k === 'moved' && q.moved.map((x, i) => <div key={i} className="py-1">{typeof x === 'string' ? x : <><span className="fl-mono">{x.reg}</span>: {x.from} → {x.to}</>}</div>)}
              {k === 'approx_places' && q.approx_places.map((p) => (
                <div key={p.ident} className="py-1">
                  <div className="font-semibold">{p.name}{p.city ? ` · ${p.city}` : ''} <span className="fl-mono text-[11.5px] text-[rgba(60,60,67,0.55)]">{p.lat.toFixed(3)}, {p.lon.toFixed(3)}</span></div>
                  {canManage && (
                    <div className="flex gap-2 mt-1">
                      <input className="fl-input" placeholder="30.7346, 79.0669" value={pos[p.ident] || ''} onChange={(e) => setPos({ ...pos, [p.ident]: e.target.value })} aria-label={`Exact position of ${p.name}`} />
                      <button type="button" className="fl-btn shrink-0" onClick={() => savePlace(p)}>Save</button>
                    </div>
                  )}
                </div>
              ))}
            </div>
          )}
        </div>
      ))}
      <div className="text-[12px] text-[rgba(60,60,67,0.6)] pt-2" style={{ borderTop: items.length ? '1px solid var(--line)' : 'none' }}>
        {q.inactive} aircraft not seen for 60+ days are marked “Possibly inactive” and ranked lower{q.tracking_since ? ` (tracking since ${new Date(q.tracking_since).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })})` : ''}.
      </div>
    </div>
  );
}
