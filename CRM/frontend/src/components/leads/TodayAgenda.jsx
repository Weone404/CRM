// Today on Home: every call-back, retry, follow-up and demo the team has today, for every source, in time order.
//   Overdue (red) first, then Today, then Tomorrow's demos so they can be confirmed a day early (migration 152).
//   Done waits 5 seconds with Undo before it is saved; Confirm marks a tomorrow demo as confirmed.
// Rows open the lead: #/leads?lead=<id> (website, JustDial) or #/leads?adlead=<id> (Meta, Google).
import { useCallback, useEffect, useRef, useState } from 'react';
import Icon from '../icons';
import { rpc } from '../adsKit';
import { navigate } from '../../utils/route';
import { showToast } from '../../utils/toast';
import { telHref } from './hub';
import { reminderPermission, askReminders } from './Reminders';
import './leads.css';

const TIME = new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', hour: 'numeric', minute: '2-digit' });
const DAY = new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', weekday: 'short', day: 'numeric', month: 'short' });
const timeOf = (x) => {
  if (x.section === 'overdue') return DAY.format(new Date(x.at));
  if (x.section === 'tomorrow') return x.has_time ? `Tmrw ${TIME.format(new Date(x.at)).toUpperCase()}` : 'Tomorrow';
  return x.has_time ? TIME.format(new Date(x.at)).toUpperCase() : 'Any time';
};
const whatOf = (x) => {
  if (x.type === 'demo') return `Demo ${x.mode === 'online' ? 'online' : 'at the institute'}${x.detail ? ` · ${x.detail}` : ''}${x.confirmed_at ? ' · confirmed' : ''}`;
  return x.detail || 'Call';
};
const dotOf = (x) => (x.section === 'overdue' ? '#E5484D' : x.type === 'demo' ? '#30B653' : /try again|retry/i.test(x.detail || '') ? '#FF9500' : '#0A84FF');

export default function TodayAgenda({ onCount }) {
  const [items, setItems] = useState(null);
  const [hidden, setHidden] = useState({});        // Done pressed, waiting 5 s for Undo
  const [allOverdue, setAllOverdue] = useState(false);
  const [perm, setPerm] = useState(reminderPermission());
  const timers = useRef({});
  const load = useCallback(() => rpc('api_leads_today').then((x) => setItems(Array.isArray(x) ? x : []), () => setItems((v) => v || [])), []);
  useEffect(() => {
    load();
    const i = setInterval(() => { if (!document.hidden) load(); }, 60000);
    window.addEventListener('focus', load);
    return () => { clearInterval(i); window.removeEventListener('focus', load); };
  }, [load]);
  // leaving Home saves any Done still waiting for Undo
  useEffect(() => () => { Object.values(timers.current).forEach((t) => { clearTimeout(t.timer); t.commit(); }); }, []);

  const live = (items || []).filter((x) => !hidden[x.id]);
  const overdue = live.filter((x) => x.section === 'overdue');
  const today = live.filter((x) => x.section === 'today');
  const tomorrow = live.filter((x) => x.section === 'tomorrow');
  useEffect(() => { onCount?.(overdue.length + today.length); }, [overdue.length, today.length]); // eslint-disable-line react-hooks/exhaustive-deps

  const open = (x) => navigate('leads', '', x.kind === 'ads' ? { adlead: x.lead_id } : { lead: x.lead_id });
  const done = (x) => {
    const commit = () => rpc('api_lead_ws_followup_done', { p_followup: x.id }).then(() => { delete timers.current[x.id]; load(); },
      (e) => { delete timers.current[x.id]; setHidden((h) => ({ ...h, [x.id]: false })); showToast(e.message, 'error'); });
    setHidden((h) => ({ ...h, [x.id]: true }));
    timers.current[x.id] = { commit, timer: setTimeout(commit, 5000), x };
  };
  const undo = (id) => { const t = timers.current[id]; if (t) { clearTimeout(t.timer); delete timers.current[id]; } setHidden((h) => ({ ...h, [id]: false })); };
  const confirm = async (x) => {
    try { await rpc('api_demo_confirm', { p_id: x.id, p_confirmed: !x.confirmed_at }); showToast(x.confirmed_at ? 'Marked not confirmed' : `${x.name}: demo confirmed`, 'success'); load(); }
    catch (e) { showToast(e.message, 'error'); }
  };
  const pending = Object.values(timers.current).filter((t) => hidden[t.x.id]);

  const Row = ({ x }) => {
    const tel = telHref(x.phone);
    return (
      <li className="ta-row" data-testid="ta-row" data-section={x.section}>
        <button type="button" className="ta-row-main" onClick={() => open(x)} aria-label={`Open ${x.name}`}>
          <span className="ta-time" style={{ color: x.section === 'overdue' ? '#C42B1C' : x.section === 'tomorrow' ? '#1E7B34' : '#1D1D1F' }}>{timeOf(x)}</span>
          <span className="min-w-0">
            <span className="ta-name"><span className="lh-dot" style={{ background: dotOf(x) }} aria-hidden="true" /><span>{x.name || 'No name'}</span><span className="ta-tag">{x.source}</span></span>
            <span className="ta-what">{whatOf(x)}{x.owner ? ` · ${x.owner}` : ''}</span>
          </span>
        </button>
        {tel && <a className="ta-btn ta-btn-call" href={tel} aria-label={`Call ${x.name}`}><Icon name="phone" size={18} /></a>}
        {x.type === 'demo' && x.mode === 'online' && x.meet_link && x.section !== 'tomorrow' && (
          <a className="ta-btn ta-btn-green" href={x.meet_link} target="_blank" rel="noreferrer noopener">Join</a>)}
        {x.type === 'call' && <button type="button" className="ta-btn" onClick={() => done(x)}>Done</button>}
        {x.type === 'demo' && x.section === 'tomorrow' && (
          <button type="button" className={`ta-btn ${x.confirmed_at ? 'ta-btn-green' : ''}`} onClick={() => confirm(x)} aria-pressed={Boolean(x.confirmed_at)}>{x.confirmed_at ? 'Confirmed' : 'Confirm'}</button>)}
      </li>
    );
  };

  const left = overdue.length + today.length;
  return (
    <section className="ta" aria-label="Today" data-testid="today-agenda">
      <div className="ta-head">
        <div className="flex-1 min-w-[180px]">
          <h2 className="m-0 text-[20px] font-bold text-glass-primary">Today</h2>
          <p className="m-0 text-[13px] text-glass-secondary" data-testid="ta-summary">
            {items == null ? 'Loading…' : left === 0 && tomorrow.length === 0 ? 'All clear' : [
              `${today.length} to do`, overdue.length && `${overdue.length} overdue`, tomorrow.length && `${tomorrow.length} demo${tomorrow.length === 1 ? '' : 's'} tomorrow`,
            ].filter(Boolean).join(' · ')}
          </p>
        </div>
        {perm === 'default' && <button type="button" className="ta-btn" onClick={async () => setPerm(await askReminders())}><Icon name="clock" size={16} />&nbsp;Turn on reminders</button>}
        {perm === 'denied' && <span className="ta-hint">Browser alerts are off: reminders show inside the CRM</span>}
      </div>

      {pending.length > 0 && (
        <div role="status" className="flex items-center gap-2 py-2 text-[13px]">
          <span className="flex-1">{pending.length === 1 ? `${pending[0].x.name}: marked done` : `${pending.length} marked done`}</span>
          <button type="button" className="ta-more" onClick={() => pending.forEach((t) => undo(t.x.id))}>Undo</button>
        </div>
      )}

      {items != null && left === 0 && tomorrow.length === 0 && (
        <div className="py-6 text-center">
          <p className="m-0 text-[15px] font-semibold text-glass-primary">Nothing due today</p>
          <p className="m-0 mt-1 text-[13px] text-glass-secondary">Call new leads while it's quiet.</p>
          <button type="button" className="ta-btn mt-3" onClick={() => navigate('leads', '', { status: 'now' })}>Open leads to call</button>
        </div>
      )}

      {overdue.length > 0 && <>
        <div className="ta-sec" style={{ color: '#C42B1C' }}>Overdue <small>do these first</small></div>
        <ul className="m-0 p-0 list-none">{(allOverdue ? overdue : overdue.slice(0, 5)).map((x) => <Row key={`${x.type}-${x.id}`} x={x} />)}</ul>
        {overdue.length > 5 && <button type="button" className="ta-more" onClick={() => setAllOverdue(!allOverdue)}>{allOverdue ? 'Show fewer' : `Show all ${overdue.length} overdue`}</button>}
      </>}
      {today.length > 0 && <>
        <div className="ta-sec" style={{ color: '#1D1D1F' }}>Today <small>in time order</small></div>
        <ul className="m-0 p-0 list-none">{today.map((x) => <Row key={`${x.type}-${x.id}`} x={x} />)}</ul>
      </>}
      {tomorrow.length > 0 && <>
        <div className="ta-sec" style={{ color: '#1E7B34' }}>Tomorrow · demos <small>confirm with them today</small></div>
        <ul className="m-0 p-0 list-none">{tomorrow.map((x) => <Row key={`${x.type}-${x.id}`} x={x} />)}</ul>
      </>}
    </section>
  );
}
