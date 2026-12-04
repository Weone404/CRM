// Fleet > one operator: permit, contacts, every aircraft, the desk's history with them and how often they win.
import { rpc, useLoad, Spinner } from '../adsKit';
import { Sheet, CloseX, ContactRow } from './parts';
import { classLabel, inr, ago, TONE } from './kit';

const NOTE_KIND = { call: ['Called', '#0A63CE'], no_answer: ['No answer', '#8E8E93'], quote: ['Quote', '#B8860B'], won: ['Won', '#248A3D'], lost: ['Lost', '#D70015'], note: ['Note', '#5856D6'] };
const fmt = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }) : '');
const ST = { air: ['Flying', TONE.air], ground: ['Parked', '#0A63CE'], lost: ['Last seen flying', '#B25000'], unseen: ['Not seen yet', '#8E8E93'] };

export default function OperatorSheet({ id, now, onClose, onOpen }) {
  const [o, , err] = useLoad(() => rpc('api_fleet_operator', { p_id: id }), [id]);
  const s = o?.score;
  const decided = s ? Number(s.won) + Number(s.lost) : 0;
  const winRate = decided >= 3 ? Math.round((Number(s.won) / decided) * 100) : null;
  const answerRate = s && Number(s.calls) >= 3 ? Math.round(((Number(s.calls) - Number(s.no_answer)) / Number(s.calls)) * 100) : null;
  const until = o?.aop_until ? new Date(o.aop_until) : null;
  const days = until ? Math.floor((until - Date.now()) / 86400000) : null;
  return (
    <Sheet onClose={onClose} label={o?.name || 'Operator'} head={(
      <div className="flex items-start gap-3">
        <div className="min-w-0 flex-1">
          <div className="text-[22px] font-bold tracking-tight leading-tight">{o ? `${o.partner ? '★ ' : ''}${o.name}` : 'Operator'}</div>
          <div className="text-[13px] text-[rgba(220,235,255,0.65)] mt-0.5">{o ? [o.city, `${o.aircraft.length} aircraft`, o.aop ? `AOP ${o.aop}` : null].filter(Boolean).join(' · ') : ''}</div>
          {until && <div className="text-[12.5px] mt-1.5 font-semibold" style={{ color: days < 0 ? '#FF6B6B' : days < 30 ? '#FFB340' : '#5BE38A' }}>
            {days < 0 ? 'Permit expired' : 'Permit valid till'} {until.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })}</div>}
          {o && o.dgca === false && <div className="text-[12.5px] mt-1 font-semibold text-[#FF6B6B]">Not on the latest DGCA list</div>}
        </div>
        <CloseX onClick={onClose} />
      </div>
    )}>
      {!o ? <div className="py-10 grid place-items-center">{err ? <span className="text-[14px]">{err}</span> : <Spinner size={20} />}</div> : (
        <>
          <div className="fl-card">
            <ContactRow phone={o.desk_phone || o.phones?.[0]} whatsapp={o.desk_whatsapp} email={o.emails?.[0]} waText="Hello, this is Book My Charter." />
            {o.desk_contact && <div className="text-[12.5px] mt-2 text-[rgba(60,60,67,0.75)]">Ask for <b>{o.desk_contact}</b>{o.desk_phone ? ` · ${o.desk_phone}` : ''}</div>}
            {o.phones?.length > 1 && <div className="text-[12px] mt-2 text-[rgba(60,60,67,0.62)]">Other numbers: {o.phones.slice(1).join(', ')}</div>}
            {o.emails?.length > 1 && <div className="text-[12px] mt-1 text-[rgba(60,60,67,0.62)]">Other emails: {o.emails.slice(1).join(', ')}</div>}
            {o.address && <div className="text-[12px] mt-2 text-[rgba(60,60,67,0.62)]">{o.address}</div>}
          </div>

          <div className="fl-card">
            <h4>Working with them</h4>
            <div className="grid grid-cols-4 gap-2 text-center">
              {[['Logged', s.calls], ['Quotes', s.quotes], ['Won', s.won], ['Answered', answerRate != null ? `${answerRate}%` : '—']].map(([l, v]) => (
                <div key={l} className="rounded-xl py-2" style={{ background: 'rgba(118,118,128,0.08)' }}><div className="font-bold text-[17px]">{v}</div><div className="text-[11px] text-[rgba(60,60,67,0.6)]">{l}</div></div>
              ))}
            </div>
            <div className="text-[12.5px] mt-2.5 text-[rgba(60,60,67,0.7)]">
              {winRate != null ? <>Won <b>{winRate}%</b> of decided trips ({s.won} of {decided}). </> : decided ? `${s.won} won, ${s.lost} lost so far. ` : 'No trips decided with them yet. '}
              {s.median_quote != null ? <>Middle quote <b>{inr(s.median_quote)}</b>. </> : null}
              {s.last ? `Last contact ${ago(Math.floor(new Date(s.last) / 1000), now)}.` : ''}
            </div>
          </div>

          <div className="fl-card">
            <h4>Aircraft · {o.aircraft.length}</h4>
            <div className="grid">
              {o.aircraft.map((a, i) => {
                const st = a.inact ? ['Possibly inactive', '#8E8E93'] : a.st === 'air' && a.seen && now - a.seen > 1800 ? ST.lost : ST[a.st] || ST.unseen;
                return (
                  <button key={a.id} type="button" className="flex items-center gap-2 py-2 text-left w-full min-w-0" style={{ borderTop: i ? '1px solid var(--line)' : 'none' }} onClick={() => onOpen(a.id)}>
                    <span className="fl-mono font-bold text-[14px] w-[78px] shrink-0">{a.reg}</span>
                    <span className="min-w-0 flex-1 text-[13px] truncate">{a.model} · {classLabel(a.cls)}{a.seats ? ` · ${a.seats} seats` : ''}{a.at ? <span className="text-[rgba(60,60,67,0.55)]"> · {a.at}</span> : null}</span>
                    <span className="text-[11.5px] font-semibold shrink-0" style={{ color: st[1] }}>{st[0]}{a.seen && !a.inact ? ` · ${ago(a.seen, now)}` : ''}</span>
                  </button>
                );
              })}
            </div>
          </div>

          <div className="fl-card">
            <h4>History</h4>
            {o.notes.length === 0 ? <div className="text-[13px] text-[rgba(60,60,67,0.62)]">Nothing logged yet. Calls, quotes and wins you log on any of their aircraft show up here.</div> : (
              <div className="fl-tl">
                {o.notes.map((n) => (
                  <div key={n.id} style={{ '--dot': NOTE_KIND[n.kind]?.[1] }}>
                    <div className="flex items-center gap-2 text-[12px] flex-wrap">
                      <b style={{ color: NOTE_KIND[n.kind]?.[1] }}>{NOTE_KIND[n.kind]?.[0] || n.kind}</b>
                      {n.amount != null && <b>{inr(n.amount)}</b>}{n.route && <span className="fl-mono">{n.route}</span>}
                      {n.reg && <span className="fl-mono text-[rgba(60,60,67,0.6)]">{n.reg}</span>}
                      <span className="ml-auto text-[rgba(60,60,67,0.5)]">{fmt(n.at)}</span>
                    </div>
                    {n.body && <div className="text-[13.5px] mt-0.5">{n.body}</div>}
                    <div className="text-[11.5px] text-[rgba(60,60,67,0.5)]">{n.by}</div>
                  </div>
                ))}
              </div>
            )}
          </div>
          <div className="px-4 pb-6 text-[11px] text-[rgba(60,60,67,0.5)]">Operator, permit and aircraft: DGCA NSOP list. History: your desk’s own logs.</div>
        </>
      )}
    </Sheet>
  );
}
