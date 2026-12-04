// Home > Fleet brief: one card for the charter desk each morning. Open charter trips with how many aircraft are near the pickup,
// empty legs to offer, offers waiting, permits running out, and whether the 5:30 am check worked. Fleet users only.
import { rpc, useLoad } from '../adsKit';
import Icon from '../icons';
import { ago } from './kit';
import { DueList, markDone } from './Callbacks';

const dd = (d) => (d ? new Date(`${d}T00:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' }) : '');

export default function FleetBrief({ go }) {
  const [b, load, err] = useLoad(() => rpc('api_fleet_brief'), [], { onFocus: false });
  if (!b) return err ? null : <div className="glass-card p-4 sm:p-5 text-[13px] text-glass-secondary">Fleet brief…</div>;
  const okAt = b.check?.ok_at ? Math.floor(new Date(b.check.ok_at) / 1000) : null;
  const okToday = okAt && Date.now() / 1000 - okAt < 26 * 3600;
  const offers = b.offers || {};
  const waiting = Number(offers.draft || 0) + Number(offers.confirmed || 0);
  const row = 'flex items-center gap-2 py-2 text-left w-full text-[14px] text-glass-primary';
  const line = { borderTop: '1px solid var(--line, rgba(60,60,67,0.12))' };
  return (
    <section className="glass-card p-4 sm:p-5" aria-label="Fleet brief">
      <div className="flex items-center gap-2 mb-1">
        <Icon name="plane" size={17} />
        <h2 className="m-0 text-[16px] font-semibold text-glass-primary flex-1">Fleet brief</h2>
        <span className="text-[12px]" style={{ color: !b.check?.enabled ? '#8E8E93' : okToday ? '#1E7B34' : '#B26A00' }}>
          {!b.check?.enabled ? 'Auto check paused' : okAt ? `Checked ${ago(okAt)}` : 'Not checked yet'}{okToday && b.check?.matched != null ? ` · ${b.check.matched} aircraft seen` : ''}
        </span>
      </div>
      {b.check?.enabled && !okToday && <div className="text-[12.5px] mb-1" style={{ color: '#B26A00' }}>This morning’s check didn’t succeed{b.check.error ? ` (${b.check.error})` : ''}. Press Refresh in Fleet.</div>}

      {b.callbacks?.due?.length > 0 && (
        <div className="mt-1">
          <div className="text-[12px] font-semibold uppercase tracking-wide mt-2" style={{ color: '#A42219' }}>Call back today · {b.callbacks.due.length}</div>
          <DueList light items={b.callbacks.due} onDone={(c) => markDone(c).then((r) => r && load())}
            onOpen={(c) => go('fleet', null, c.aircraft_id ? { ac: c.aircraft_id } : { op: c.operator_id })} />
        </div>
      )}

      {b.leads?.length > 0 && (
        <div className="mt-1">
          <div className="text-[12px] font-semibold uppercase tracking-wide text-glass-secondary mt-2">Open charter trips</div>
          {b.leads.map((l, i) => (
            <button key={l.id} type="button" className={row} style={i ? line : undefined}
              onClick={() => go('fleet', 'find', { from: l.from_code || l.from, to: l.to_code || l.to, pax: l.pax, date: l.date, lead: l.id })}>
              <span className="min-w-0 flex-1 truncate"><b>{l.from || '?'} → {l.to || '?'}</b>{l.date ? ` · ${dd(l.date)}` : ''}{l.pax ? ` · ${l.pax} pax` : ''}</span>
              <span className="text-[12.5px] shrink-0" style={{ color: l.near ? '#1E7B34' : 'var(--label-2)' }}>{l.near == null ? 'Find aircraft' : `${l.near} near pickup`}</span>
              <Icon name="chevronRight" size={14} />
            </button>
          ))}
        </div>
      )}

      {b.empty_legs?.length > 0 && (
        <div className="mt-1">
          <div className="text-[12px] font-semibold uppercase tracking-wide text-glass-secondary mt-2">Empty legs to offer · {b.empty_legs.length}</div>
          {b.empty_legs.slice(0, 4).map((e, i) => (
            <button key={e.aircraft_id} type="button" className={row} style={i ? line : undefined} onClick={() => go('fleet', null, { ac: e.aircraft_id })}>
              <span className="min-w-0 flex-1 truncate"><b>{e.at} → {e.home}</b> · {e.model}{e.seats ? ` · ${e.seats} seats` : ''}</span>
              <Icon name="chevronRight" size={14} />
            </button>
          ))}
        </div>
      )}

      <div className="flex flex-wrap gap-x-4 gap-y-1 mt-2 text-[13px]">
        {waiting > 0 && <button type="button" className="font-semibold" style={{ color: '#0A63CE' }} onClick={() => go('fleet')}>{waiting} offer{waiting > 1 ? 's' : ''} waiting ({offers.confirmed || 0} confirmed)</button>}
        {Number(offers.published || 0) > 0 && <span className="text-glass-secondary">{offers.published} published</span>}
        {b.permits?.length > 0 && <span style={{ color: '#A42219' }}>{b.permits.length} operator permit{b.permits.length > 1 ? 's' : ''} expired or ending within 30 days</span>}
        {!b.leads?.length && !b.empty_legs?.length && !waiting && !b.permits?.length && !b.callbacks?.due?.length && <span className="text-glass-secondary">Nothing needs the charter desk right now.</span>}
        <button type="button" className="font-semibold ml-auto" style={{ color: '#0A63CE' }} onClick={() => go('fleet')}>Open Fleet</button>
      </div>
    </section>
  );
}
