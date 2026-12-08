// MEBAA (sidebar > Growth > MEBAA, #/mebaa): We One Aviation's MEBAA Show 2026 outreach desk.
// 128 international aviation companies, their India Entry Desk emails, follow-ups, replies, show meetings and notes.
// Data: api_mebaa_* (migration 159) and the crm-mebaa Edge Function (sending, Sent copy, replies). No timers: the board is
// loaded once, kept on this device, and refreshed with the Refresh button (which also looks for replies).
import { useCallback, useEffect, useMemo, useState } from 'react';
import { navigate, useRoute, setParams } from '../utils/route';
import { showToast } from '../utils/toast';
import { Segmented } from './ui/AppleControls';
import AppleSelect from './ui/AppleSelect';
import Icon from './icons';
import { Pill, StagePill, Empty } from './mebaa/ui';
import CompanySheet from './mebaa/CompanySheet';
import MeetingSheet from './mebaa/MeetingSheet';
import SendRun from './mebaa/SendRun';
import Settings from './mebaa/Settings';
import {
  rpc, mebaaFn, friendly, saveOrQueue, flushQueue, queued, loadCache, saveCache, STAGES, STAGE, CHIPS, KIND, SHOW_DAYS, GROUPS, industryMap,
  isReplied, todayDubai, todayIst, nowDubaiHM, dayLabel, timeLabel, ago, dueFollowup, canFirst, toCsv, download,
} from './mebaa/kit';
import './mebaa/mebaa.css';

const VIEWS = [
  { value: 'overview', label: 'Overview' }, { value: 'companies', label: 'Companies' }, { value: 'pipeline', label: 'Pipeline' },
  { value: 'meetings', label: 'Meetings' }, { value: 'followups', label: 'Follow-ups' }, { value: 'settings', label: 'Settings' },
];

function useWide(px = 1024) {
  const q = `(min-width: ${px}px)`;
  const [wide, setWide] = useState(() => typeof window !== 'undefined' && window.matchMedia(q).matches);
  useEffect(() => { const m = window.matchMedia(q); const on = () => setWide(m.matches); m.addEventListener('change', on); return () => m.removeEventListener('change', on); }, [q]);
  return wide;
}

export default function Mebaa({ access: shellAccess }) {
  const route = useRoute();
  const view = VIEWS.some((v) => v.value === route.section) ? route.section : 'overview';
  const go = (v, params) => navigate('mebaa', v === 'overview' ? null : v, params, { scroll: false });

  const [board, setBoard] = useState(() => loadCache());
  const [loading, setLoading] = useState(!board);
  const [err, setErr] = useState('');
  const [pending, setPending] = useState(() => queued().length);
  const [checking, setChecking] = useState(false);
  const [openId, setOpenId] = useState(null);
  const [meeting, setMeeting] = useState(null);           // {meeting?, company?}
  const [run, setRun] = useState(null);                   // {items, title}
  const [rev, setRev] = useState(0);                      // bumps when a meeting changes, so an open company sheet reloads
  const access = board?.access || shellAccess || {};
  const manage = !!access.can_manage;

  const load = useCallback(async ({ quiet } = {}) => {
    if (!quiet) setLoading(true);
    try {
      const f = await flushQueue();
      if (f.sent) showToast(`${f.sent} change${f.sent === 1 ? '' : 's'} made offline synced`, 'success');
      for (const d of f.dropped) showToast(`Not synced: ${d.label} (${d.reason})`, 'error');
      setPending(queued().length);
      const b = await rpc('api_mebaa_board');
      setBoard(b); saveCache(b); setErr('');
    } catch (e) { setErr(friendly(e)); } finally { setLoading(false); }
  }, []);
  useEffect(() => { load({ quiet: !!loadCache() }); }, [load]);
  useEffect(() => { const on = () => load({ quiet: true }); window.addEventListener('online', on); return () => window.removeEventListener('online', on); }, [load]);
  useEffect(() => { const on = () => setPending(queued().length); window.addEventListener('mebaa-queue', on); return () => window.removeEventListener('mebaa-queue', on); }, []);

  // Refresh = sync + reload + look for replies (read-only, 20 companies per call).
  const refresh = async () => {
    await load({ quiet: true });
    if (!board?.settings?.sender?.username || !board?.settings?.password?.set) return;
    if (!(board.companies || []).some((c) => c.first_sent_at)) return;
    setChecking(true);
    try {
      let offset = 0, found = 0;
      for (let k = 0; k < 20 && offset !== null; k++) {
        const r = await mebaaFn('check_replies', { offset });
        found += r.found || 0; offset = r.next;
      }
      if (found) { showToast(`${found} new repl${found === 1 ? 'y' : 'ies'}`, 'success'); await load({ quiet: true }); }
    } catch (e) { showToast(`Replies not checked: ${friendly(e)}`, 'error'); } finally { setChecking(false); }
  };

  // A company changed in a sheet or by sending: update it in place (and the device copy).
  const patchCompany = useCallback((row) => {
    if (!row?.id) return;
    setBoard((b) => { if (!b) return b; const nb = { ...b, companies: b.companies.map((c) => (c.id === row.id ? { ...c, ...row } : c)) }; saveCache(nb); return nb; });
    setPending(queued().length);
  }, []);

  const companies = board?.companies || [];
  const meetings = board?.meetings || [];
  const byId = useMemo(() => new Map(companies.map((c) => [c.id, c])), [companies]);
  const inds = useMemo(() => industryMap(board), [board]);
  const followups = useMemo(() => companies.map((c) => ({ c, kind: dueFollowup(c, todayIst()) })).filter((x) => x.kind), [companies]);
  const dnc = companies.filter((c) => c.dnc_suggested && !c.do_not_contact);
  const throttle = Number(board?.settings?.throttle_seconds ?? 5);

  const startRun = (list, title) => {
    if (!list.length) { showToast('Nothing to send', 'info'); return; }
    setRun({ title, items: list });
  };
  const sendPriorityA = () => startRun(companies.filter((c) => c.priority === 'A' && canFirst(c)).map((c) => ({ id: c.id, kind: 'first', company: c.company, to: c.contact_email })), 'Send to priority A');
  const sendDue = () => startRun(followups.map(({ c, kind }) => ({ id: c.id, kind, company: c.company, to: c.contact_email })), 'Send due follow-ups');

  if (!board && loading) return <div className="mb p-6 mb-note">Loading MEBAA…</div>;
  if (!board) return <div className="mb p-4"><div className="mb-banner"><span>{err || 'MEBAA could not be loaded.'}</span><button type="button" className="mb-btn mb-btn-sm" onClick={() => load()}>Try again</button></div></div>;

  return (
    <div className="mb pb-10">
      <div className="mb-head">
        <div className="min-w-0">
          <h1 className="mb-title">MEBAA</h1>
          <div className="mb-sub">MEBAA Show 2026 · DWC Dubai · 8–10 Dec</div>
        </div>
        <div className="flex items-center gap-2">
          {pending > 0 && <Pill tone="orange" title="Saved on this phone, will sync">{pending} waiting to sync</Pill>}
          <span className="mb-note hidden sm:inline">{board.at ? `Updated ${ago(board.at)}` : ''}</span>
          <button type="button" className="mb-btn mb-btn-plain mb-btn-sm" onClick={refresh} disabled={loading || checking} aria-label="Refresh">
            <Icon name="refresh" size={16} />{checking ? 'Checking replies…' : loading ? 'Refreshing…' : 'Refresh'}
          </button>
        </div>
      </div>
      {err && <div className="mb-banner mb-3"><span>{err}. Showing what this device saved last.</span></div>}
      <div className="overflow-x-auto -mx-1 px-1 mb-4"><div className="min-w-[560px] max-w-[760px]"><Segmented label="MEBAA views" options={VIEWS} value={view} onChange={(v) => go(v)} /></div></div>

      {view === 'overview' && <Overview {...{ companies, meetings, followups, dnc, manage, byId, inds, go, setOpenId, setMeeting, sendPriorityA, sendDue }} />}
      {view === 'companies' && <Companies {...{ companies, inds, manage, route, setOpenId, startRun }} />}
      {view === 'pipeline' && <Pipeline {...{ companies, inds, setOpenId, patchCompany }} />}
      {view === 'meetings' && <Meetings {...{ meetings, byId, route, setMeeting }} />}
      {view === 'followups' && <Followups {...{ followups, manage, setOpenId, startRun, sendDue }} />}
      {view === 'settings' && <Settings access={access} board={board} onChanged={() => load({ quiet: true })} />}

      {openId && <CompanySheet id={openId} rev={rev} board={board} access={access} onClose={() => setOpenId(null)}
        onChanged={(row) => patchCompany(row)} onAddMeeting={(c) => setMeeting({ company: c })} onEditMeeting={(m) => setMeeting({ meeting: { ...m, company_id: openId } })} />}
      {meeting && <MeetingSheet meeting={meeting.meeting} company={meeting.company} companies={companies} onClose={() => setMeeting(null)}
        onSaved={() => { setPending(queued().length); setRev((r) => r + 1); load({ quiet: true }); }} />}
      {run && <SendRun items={run.items} title={run.title} throttle={throttle} onClose={() => { setRun(null); load({ quiet: true }); }} onSent={patchCompany} />}
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------- Overview
function Overview({ companies, meetings, followups, dnc, manage, byId, inds, go, setOpenId, setMeeting, sendPriorityA, sendDue }) {
  const n = (s) => companies.filter((c) => c.stage === s).length;
  const booked = meetings.filter((m) => m.status === 'planned' || m.status === 'done').length;
  const tiles = [
    { label: 'To email', n: n('to_email'), to: () => go('companies', { stage: 'to_email' }) },
    { label: 'Emailed', n: n('emailed'), to: () => go('companies', { stage: 'emailed' }) },
    { label: 'Replied', n: companies.filter(isReplied).length, to: () => go('companies', { chip: 'replied' }) },
    { label: 'Meetings', n: booked, to: () => go('meetings') },
    { label: 'Signed', n: n('signed'), to: () => go('companies', { stage: 'signed' }) },
  ];
  const today = todayDubai();
  const showDay = SHOW_DAYS.includes(today);
  const todays = meetings.filter((m) => m.meet_date === today && m.status !== 'cancelled');
  const now = nowDubaiHM();
  const next = todays.find((m) => m.status === 'planned' && m.start_time >= now);
  const readyA = companies.filter((c) => c.priority === 'A' && canFirst(c)).length;
  const missingA = companies.filter((c) => c.priority === 'A' && !c.contact_email && !c.first_sent_at).length;

  return (
    <div className="flex flex-col gap-3">
      {dnc.length > 0 && (
        <div className="mb-banner">
          <Icon name="alert" size={18} />
          <div className="flex-1 min-w-0">
            <div className="font-semibold">{dnc.length} repl{dnc.length === 1 ? 'y looks' : 'ies look'} like a no</div>
            <div className="mb-note">Open each one and confirm before anything else is sent.</div>
            <div className="flex flex-wrap gap-2 mt-2">{dnc.map((c) => <button key={c.id} type="button" className="mb-chip" onClick={() => setOpenId(c.id)}>{c.company}</button>)}</div>
          </div>
        </div>
      )}
      <div className="mb-tiles">
        {tiles.map((t) => (
          <button key={t.label} type="button" className="mb-tile" onClick={t.to}>
            <span className="mb-tile-n">{t.n}</span><span className="mb-tile-l">{t.label}</span>
          </button>
        ))}
      </div>

      {showDay && (
        <>
          <div className="mb-section-title">Today at MEBAA · {dayLabel(today)} · Dubai time</div>
          {next && (
            <button type="button" className="mb-card mb-card-pad text-left" style={{ borderColor: 'rgba(10,99,206,0.35)' }} onClick={() => setMeeting({ meeting: next })}>
              <div className="text-[13px] font-semibold text-[#0A63CE] uppercase tracking-wide">Next up · {timeLabel(next.start_time)}</div>
              <div className="text-[20px] font-bold mt-1">{next.company}</div>
              <div className="mb-note">{next.duration_min} min{next.location ? ` · ${next.location}` : ''}</div>
            </button>
          )}
          {todays.length ? <MeetingList list={todays} onOpen={(m) => setMeeting({ meeting: m })} byId={byId} />
            : <div className="mb-card mb-card-pad mb-note">No meetings booked today yet.</div>}
        </>
      )}

      <div className="mb-section-title">Next actions</div>
      <div className="grid gap-3 md:grid-cols-2">
        <div className="mb-card mb-card-pad flex flex-col gap-2">
          <div className="font-semibold text-[17px]">Priority A emails</div>
          <div className="mb-note">{readyA} ready to send{missingA ? ` · ${missingA} still need an email address` : ''}.</div>
          <div className="flex gap-2 flex-wrap mt-1">
            {manage && <button type="button" className="mb-btn" disabled={!readyA} onClick={sendPriorityA}>Send {readyA || ''}</button>}
            <button type="button" className="mb-btn mb-btn-plain" onClick={() => go('companies', { chip: 'today' })}>See list</button>
          </div>
        </div>
        <div className="mb-card mb-card-pad flex flex-col gap-2">
          <div className="font-semibold text-[17px]">Follow-ups due</div>
          <div className="mb-note">{followups.length ? `${followups.length} waiting today or earlier.` : 'Nothing due today.'}</div>
          <div className="flex gap-2 flex-wrap mt-1">
            {manage && <button type="button" className="mb-btn" disabled={!followups.length} onClick={sendDue}>Send {followups.length || ''}</button>}
            <button type="button" className="mb-btn mb-btn-plain" onClick={() => go('followups')}>See list</button>
          </div>
        </div>
      </div>
      <div><button type="button" className="mb-btn mb-btn-soft" onClick={() => setMeeting({})}><Icon name="plus" size={16} />Add meeting</button></div>
      <ByIndustry companies={companies} inds={inds} go={go} />
    </div>
  );
}

// Overview card: companies per group (Setup / Sell via us / Support / Relationship) and how far each group got.
function ByIndustry({ companies, inds, go }) {
  const tierOf = (c) => inds.get(c.industry)?.tier || c.tier;
  const check = companies.filter((c) => c.industry_checked === false).length;
  const rows = GROUPS.map((g) => {
    const list = companies.filter((c) => tierOf(c) === g.tier);
    const n = (f) => list.filter(f).length;
    return { ...g, total: list.length, toEmail: n((c) => c.stage === 'to_email'), emailed: n((c) => c.stage === 'emailed'),
      replied: n((c) => isReplied(c)), meetings: n((c) => ['meeting', 'proposal', 'signed'].includes(c.stage)) };
  });
  return (
    <>
      <div className="mb-section-title">By industry group</div>
      <div className="mb-card">
        <div className="mb-list" style={{ border: 0 }}>
          {rows.map((r) => (
            <button key={r.tier} type="button" className="mb-row" onClick={() => go('companies', { ind: `g:${r.tier[0]}` })}>
              <div className="mb-row-main">
                <div className="mb-row-title">{r.label} <span className="font-normal text-[#6C6C72] text-[13px]">· {r.total}</span></div>
                <div className="mb-row-sub">{r.toEmail} to email · {r.emailed} emailed · {r.replied} replied · {r.meetings} meeting or later</div>
              </div>
              <Icon name="chevronRight" size={16} />
            </button>
          ))}
        </div>
      </div>
      {check > 0 && <button type="button" className="mb-btn mb-btn-plain self-start" onClick={() => go('companies', { chip: 'check' })}>{check} industries to check</button>}
    </>
  );
}

// ---------------------------------------------------------------------------------------------------- Companies
function Companies({ companies, inds, manage, route, setOpenId, startRun }) {
  const chip = CHIPS.some((c) => c.id === route.params.chip) ? route.params.chip : 'all';
  const stage = STAGE[route.params.stage] ? route.params.stage : '';
  const ind = route.params.ind && (inds.has(route.params.ind) || /^g:[A-D]$/.test(route.params.ind)) ? route.params.ind : '';
  const tierOf = (c) => inds.get(c.industry)?.tier || c.tier || '';
  const indTest = (c) => !ind || (ind.startsWith('g:') ? tierOf(c)[0] === ind[2] : c.industry === ind);
  const indCount = useMemo(() => { const m = new Map(); for (const c of companies) m.set(c.industry, (m.get(c.industry) || 0) + 1); return m; }, [companies]);
  const [q, setQ] = useState(route.params.q || '');
  useEffect(() => { const t = setTimeout(() => { if ((route.params.q || '') !== q) setParams({ q }); }, 300); return () => clearTimeout(t); }, [q]); // eslint-disable-line react-hooks/exhaustive-deps
  const counts = useMemo(() => Object.fromEntries(CHIPS.map((c) => [c.id, companies.filter(c.test).length])), [companies]);
  const list = useMemo(() => {
    const t = q.trim().toLowerCase();
    const test = CHIPS.find((c) => c.id === chip).test;
    return companies.filter((c) => test(c) && (!stage || c.stage === stage) && indTest(c)
      && (!t || `${c.company} ${c.category} ${inds.get(c.industry)?.label || ''} ${c.country || ''} ${c.contact_name || ''} ${c.contact_email || ''} ${c.list_no}`.toLowerCase().includes(t)));
  }, [companies, chip, stage, q, ind, inds]); // eslint-disable-line react-hooks/exhaustive-deps
  const sendable = list.filter(canFirst);

  const exportCsv = () => download(`mebaa-companies-${todayIst()}.csv`, toCsv(list, [
    { label: 'No', get: (c) => c.list_no }, { label: 'Company', get: (c) => c.company }, { label: 'Category', get: (c) => c.category },
    { label: 'Industry', get: (c) => inds.get(c.industry)?.label }, { label: 'Country', get: (c) => c.country }, { label: 'Website', get: (c) => c.website },
    { label: 'Group', get: (c) => c.tier }, { label: 'Priority', get: (c) => c.priority }, { label: 'Stage', get: (c) => STAGE[c.stage]?.label },
    { label: 'Contact', get: (c) => c.contact_name }, { label: 'Email', get: (c) => c.contact_email }, { label: 'Phone', get: (c) => c.contact_phone },
    { label: 'Stand', get: (c) => c.stand }, { label: 'First email', get: (c) => c.first_sent_at }, { label: 'Last reply', get: (c) => c.last_reply_at },
    { label: 'Next step', get: (c) => c.next_step }, { label: 'Do not contact', get: (c) => (c.do_not_contact ? 'yes' : '') },
  ]));

  return (
    <div className="flex flex-col gap-3">
      <div className="flex gap-2">
        <div className="relative flex-1">
          <span className="absolute left-3 top-1/2 -translate-y-1/2 text-[#6C6C72]"><Icon name="search" size={16} /></span>
          <input className="mb-input" style={{ paddingLeft: 36 }} type="search" placeholder="Search companies, categories, contacts" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search companies" />
        </div>
        <button type="button" className="mb-btn mb-btn-plain" onClick={exportCsv} title="Download the list as CSV"><Icon name="external" size={16} /><span className="hidden sm:inline">CSV</span></button>
      </div>
      <div className="mb-chips" role="group" aria-label="Filter">
        {CHIPS.map((c) => (
          <button key={c.id} type="button" className="mb-chip" aria-pressed={chip === c.id} onClick={() => setParams({ chip: c.id === 'all' ? '' : c.id, stage: '' })}>
            {c.label}<span className="mb-count">{counts[c.id]}</span>
          </button>
        ))}
      </div>
      <div className="flex items-center gap-2 flex-wrap">
        <AppleSelect variant="capsule" menuWidth={320} aria-label="Industry" value={ind} onChange={(e) => setParams({ ind: e.target.value })}>
          <option value="">All industries · {companies.length}</option>
          {GROUPS.map((g) => <option key={g.tier} value={`g:${g.tier[0]}`}>{g.label} (all) · {companies.filter((c) => tierOf(c) === g.tier).length}</option>)}
          {GROUPS.map((g) => [...inds.values()].filter((i) => i.tier === g.tier).map((i) => <option key={i.key} value={i.key}>{i.label} · {indCount.get(i.key) || 0}</option>))}
        </AppleSelect>
        {ind && <button type="button" className="mb-btn mb-btn-sm mb-btn-plain" onClick={() => setParams({ ind: '' })}>Clear</button>}
        {ind && !ind.startsWith('g:') && inds.get(ind)?.offer && <span className="mb-note">{inds.get(ind).offer}</span>}
      </div>
      {stage && <div className="flex items-center gap-2"><span className="mb-note">Stage:</span><StagePill stage={stage} /><button type="button" className="mb-btn mb-btn-sm mb-btn-plain" onClick={() => setParams({ stage: '' })}>Clear</button></div>}
      {manage && chip === 'today' && sendable.length > 0 && (
        <div className="mb-card mb-card-pad flex flex-wrap items-center justify-between gap-2">
          <div><div className="font-semibold">{sendable.length} ready to send</div><div className="mb-note">Priority A with an email address, not sent yet.</div></div>
          <button type="button" className="mb-btn" onClick={() => startRun(sendable.map((c) => ({ id: c.id, kind: 'first', company: c.company, to: c.contact_email })), 'Send to priority A')}>Send {sendable.length}</button>
        </div>
      )}
      {list.length ? (
        <div className="mb-list">
          {list.map((c) => <CompanyRow key={c.id} c={c} ind={inds.get(c.industry)} onOpen={() => setOpenId(c.id)} />)}
        </div>
      ) : <Empty title="No companies here" icon="search">Try another filter or search.</Empty>}
    </div>
  );
}

function CompanyRow({ c, ind, onOpen }) {
  return (
    <button type="button" className="mb-row" onClick={onOpen}>
      <span className="text-[13px] text-[#6C6C72] w-7 shrink-0 tabular-nums">{c.list_no}</span>
      <div className="mb-row-main">
        <div className="mb-row-title">{c.company}</div>
        <div className="mb-row-sub">{ind?.label || c.category}{c.country ? ` · ${c.country}` : ''}{c.contact_name ? ` · ${c.contact_name}` : ''}</div>
      </div>
      <div className="flex items-center gap-1.5 shrink-0">
        {c.industry_checked === false && <span className="mb-dot" title="Industry guessed: check it" aria-label="Industry to check" />}
        {!c.contact_email && <Pill tone="orange">No email</Pill>}
        {c.do_not_contact && <Pill tone="red">Do not contact</Pill>}
        {c.dnc_suggested && !c.do_not_contact && <Pill tone="red">Looks like a no</Pill>}
        <StagePill stage={c.stage} />
      </div>
    </button>
  );
}

// ---------------------------------------------------------------------------------------------------- Pipeline
function Pipeline({ companies, inds, setOpenId, patchCompany }) {
  const wide = useWide();
  const [stage, setStage] = useState('emailed');
  const [over, setOver] = useState('');
  const move = async (id, to) => {
    const c = companies.find((x) => x.id === id);
    if (!c || c.stage === to) return;
    patchCompany({ id, stage: to });
    try {
      const r = await saveOrQueue({ fn: 'api_mebaa_company_save', args: { p_id: id, p_patch: { stage: to }, p_expected: c.updated_at }, label: `${c.company}: stage ${STAGE[to].label}` });
      if (r.queued) showToast('Saved on phone, will sync', 'info'); else { patchCompany(r.data); showToast(`${c.company}: ${STAGE[to].label}`, 'success'); }
    } catch (e) { patchCompany({ id, stage: c.stage }); showToast(friendly(e), 'error'); }
  };
  if (!wide) {
    const list = companies.filter((c) => c.stage === stage);
    return (
      <div className="flex flex-col gap-3">
        <div className="mb-chips">
          {STAGES.map((s) => <button key={s.id} type="button" className="mb-chip" aria-pressed={stage === s.id} onClick={() => setStage(s.id)}>{s.label}<span className="mb-count">{companies.filter((c) => c.stage === s.id).length}</span></button>)}
        </div>
        {list.length ? <div className="mb-list">{list.map((c) => <CompanyRow key={c.id} c={c} ind={inds.get(c.industry)} onOpen={() => setOpenId(c.id)} />)}</div>
          : <Empty title={`Nobody at ${STAGE[stage].label}`} icon="list" />}
        <div className="mb-note px-1">Open a company to change its stage.</div>
      </div>
    );
  }
  return (
    <div className="mb-board" role="list">
      {STAGES.map((s) => {
        const list = companies.filter((c) => c.stage === s.id);
        return (
          <div key={s.id} role="listitem" className={`mb-col ${over === s.id ? 'is-over' : ''}`}
            onDragOver={(e) => { e.preventDefault(); setOver(s.id); }} onDragLeave={() => setOver('')}
            onDrop={(e) => { e.preventDefault(); setOver(''); move(Number(e.dataTransfer.getData('text/plain')), s.id); }}>
            <div className="flex items-center justify-between px-1"><StagePill stage={s.id} /><span className="mb-note tabular-nums">{list.length}</span></div>
            {list.map((c) => (
              <button key={c.id} type="button" draggable className="mb-col-card" onDragStart={(e) => { e.dataTransfer.setData('text/plain', String(c.id)); e.dataTransfer.effectAllowed = 'move'; }}
                onClick={() => setOpenId(c.id)}>
                <div className="text-[14px] font-semibold truncate">{c.company}</div>
                <div className="text-[12px] text-[#6C6C72] truncate">{c.next_step || c.category}</div>
              </button>
            ))}
          </div>
        );
      })}
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------- Meetings
function MeetingList({ list, onOpen }) {
  return (
    <div className="mb-list">
      {list.map((m) => (
        <button key={m.id} type="button" className="mb-row" onClick={() => onOpen(m)}>
          <div className="w-[74px] shrink-0"><div className="text-[16px] font-semibold tabular-nums">{timeLabel(m.start_time)}</div><div className="mb-note">{m.duration_min} min</div></div>
          <div className="mb-row-main"><div className="mb-row-title">{m.company || 'Company'}</div><div className="mb-row-sub">{m.location || 'No place yet'}{m.notes ? ` · ${m.notes}` : ''}</div></div>
          <Pill tone={{ planned: 'blue', done: 'green', missed: 'orange', cancelled: 'gray' }[m.status]}>{m.status[0].toUpperCase() + m.status.slice(1)}</Pill>
        </button>
      ))}
    </div>
  );
}

function Meetings({ meetings, byId, route, setMeeting }) {
  const segs = [...SHOW_DAYS.map((d) => ({ value: d, label: dayLabel(d).replace(/^\w+ /, '') })), { value: 'later', label: 'Later' }];
  const def = SHOW_DAYS.includes(todayDubai()) ? todayDubai() : SHOW_DAYS[0];
  const day = segs.some((s) => s.value === route.params.day) ? route.params.day : def;
  const list = day === 'later' ? meetings.filter((m) => !SHOW_DAYS.includes(m.meet_date)) : meetings.filter((m) => m.meet_date === day);
  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="w-full sm:w-[420px]"><Segmented label="Day" options={segs} value={day} onChange={(v) => setParams({ day: v })} /></div>
        <button type="button" className="mb-btn" onClick={() => setMeeting({})}><Icon name="plus" size={16} />Add meeting</button>
      </div>
      <div className="mb-note px-1">Times are Dubai time (UTC+4).</div>
      {list.length ? (day === 'later'
        ? Object.entries(list.reduce((a, m) => { (a[m.meet_date] ||= []).push(m); return a; }, {})).map(([d, ms]) => (
          <div key={d}><div className="mb-section-title">{dayLabel(d)}</div><MeetingList list={ms} onOpen={(m) => setMeeting({ meeting: m })} byId={byId} /></div>))
        : <MeetingList list={list} onOpen={(m) => setMeeting({ meeting: m })} byId={byId} />)
        : <Empty title="No meetings" icon="calendar">Book one with “Add meeting”.</Empty>}
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------- Follow-ups
function Followups({ followups, manage, setOpenId, startRun, sendDue }) {
  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="mb-note px-1">Follow-up 1 is due 3 days after the first email, follow-up 2 after 10 days, while there is no reply.</div>
        {manage && followups.length > 0 && <button type="button" className="mb-btn" onClick={sendDue}>Send all {followups.length}</button>}
      </div>
      {followups.length ? (
        <div className="mb-list">
          {followups.map(({ c, kind }) => (
            <div key={c.id} className="mb-row">
              <button type="button" className="mb-row-main text-left" onClick={() => setOpenId(c.id)}>
                <div className="mb-row-title">{c.company}</div>
                <div className="mb-row-sub">{KIND[kind]} · due {dayLabel(kind === 'followup1' ? c.followup1_due : c.followup2_due)} · {c.contact_email}</div>
              </button>
              {manage && <button type="button" className="mb-btn mb-btn-sm" onClick={() => startRun([{ id: c.id, kind, company: c.company, to: c.contact_email }], `Send ${KIND[kind].toLowerCase()}`)}>Send</button>}
            </div>
          ))}
        </div>
      ) : <Empty title="Nothing due" icon="checkCircle">Follow-ups show up here on the day they are due.</Empty>}
    </div>
  );
}
