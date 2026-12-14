// Leads: one list for every source (website, JustDial, walk-in, Book My Charter, Meta, Google, legalgroup.in).
//   Pilot Training | Charter on top, four number tiles that filter the list, search, source chips, status chips.
//   Every card shows one status line (what the lead is now and what happens next, red when overdue) with Call,
//   WhatsApp and Open. Website/JustDial leads open the lead window (LeadDetail); Meta/Google leads open AdsLeadWindow.
// Filters live in the address (#/leads?status=now&source=meta), so Home's tiles and Back/Forward work.
import { lazy, Suspense, useEffect, useMemo, useState } from 'react';
import Icon from '../icons';
import { setParams, useRoute } from '../../utils/route';
import { useLeadsHub, statusLine, rank, TONES, isTodayIst, digits, showPhone, telHref, waHref } from './hub';
import './leads.css';

const AdsLeadWindow = lazy(() => import('../AdsLeads').then((m) => ({ default: m.AdsLeadWindow })));

const SOURCES = [['all', 'All'], ['website', 'Website'], ['justdial', 'JustDial'], ['walkin', 'Walk-in'], ['manual', 'Added by team'], ['meta', 'Meta'], ['google', 'Google']];
const SOURCE_NAME = Object.fromEntries(SOURCES);
const STATUS_NAME = { active: 'Active', tocall: 'To call', followups: 'Follow-ups', interested: 'Interested', unreachable: 'Unreachable', closed: 'Closed', invalid: 'Invalid', quarantine: 'Quarantine', now: 'To call now', today: 'Due later today', newtoday: 'New today' };
const STATUSES = [['active', 'Active'], ['all', 'All'], ['tocall', 'To call'], ['followups', 'Follow-ups'], ['interested', 'Interested'],
  ['unreachable', 'Unreachable'], ['closed', 'Closed'], ['invalid', 'Invalid'], ['quarantine', 'Quarantine']];
const SPECIAL = { now: 'To call now', today: 'Due later today', newtoday: 'New today' };
const LEGACY = { pending: 'tocall', all: 'active', interested: 'interested', justdial: 'active' };
const PAGE = 60;

const ago = (iso) => {
  const m = Math.max(0, Math.round((Date.now() - Date.parse(iso)) / 60000));
  return m < 60 ? `${m} min ago` : m < 1440 ? `${Math.round(m / 60)} h ago` : `${Math.round(m / 1440)} d ago`;
};
const srcLabel = (r) => (r.source === 'justdial' ? 'JustDial' : r.source === 'walkin' ? 'Walk-in'
  : r.source === 'manual' ? `${r.source_label || 'Added'} · by team`
  : r.source === 'website' ? (/^website$/i.test(r.source_label || '') ? 'Website' : r.source_label) : r.source_label);

function inStatus(r, s, line) {
  if (s === 'all') return true;
  if (s === 'active') return ['tocall', 'followups', 'interested'].includes(r.bucket);
  if (s === 'now') return !r.quarantined && (line.overdue || (r.state === 'new') || (r.state === 'not_reachable' && (!line.nextIso || Date.parse(line.nextIso) <= Date.now())));
  if (s === 'today') return line.dueToday && !line.overdue;
  if (s === 'newtoday') return isTodayIst(r.created_at) && !r.quarantined;
  return r.bucket === s;
}

function Card({ r, line, onOpen }) {
  const t = TONES[line.tone];
  const tel = telHref(r.phone); const wa = waHref(r.phone);
  return (
    <article className="lh-card" data-testid="lh-card" data-kind={r.kind}>
      <button type="button" className="lh-main" onClick={() => onOpen(r)} aria-label={`Open ${r.name || 'lead'}`}>
        <span className="lh-top">
          <span className="min-w-0 flex-1">
            <span className="lh-name">{r.name || 'No name'}</span>
            <span className="lh-sub">{[showPhone(r.phone), r.city && r.city.length <= 40 ? r.city : null].filter(Boolean).join(' · ') || 'No phone'}</span>
          </span>
          <span className="lh-src">{srcLabel(r)}</span>
        </span>
        <span className="lh-status" style={{ background: t.bg }} data-testid="lh-status">
          <span className="lh-dot" style={{ background: line.overdue ? TONES.red.dot : t.dot }} aria-hidden="true" />
          <span className="min-w-0">
            <span className="lh-st-title" style={{ color: t.ink }}>{line.title}</span>
            <span className="lh-st-sub" style={line.overdue ? { color: TONES.red.ink, fontWeight: 600 } : undefined}>{line.overdue ? 'Overdue · ' : ''}{line.sub}</span>
          </span>
        </span>
      </button>
      <div className="lh-foot">
        <span className="lh-meta">{r.owner || 'Unassigned'} · {ago(r.created_at)}</span>
        {tel ? <a className="lh-ico lh-ico-call" href={tel} aria-label={`Call ${r.name || ''}`}><Icon name="phone" size={18} /></a>
          : <span className="lh-ico lh-ico-off" aria-label="No phone number"><Icon name="phone" size={18} /></span>}
        {wa && <a className="lh-ico lh-ico-wa" href={wa} target="_blank" rel="noreferrer noopener" aria-label={`WhatsApp ${r.name || ''}`}><Icon name="send" size={18} /></a>}
        <button type="button" className="lh-open" onClick={() => onOpen(r)}>Open</button>
      </div>
    </article>
  );
}

export default function LeadsHub({ leads, segment, setSegment, onOpenLead, onAddQuery, onSync, refreshKey, adsAccess, footer }) {
  const route = useRoute();
  const { data, error, reload } = useLeadsHub(refreshKey);
  const [q, setQ] = useState('');
  const [shown, setShown] = useState(PAGE);
  const [ad, setAd] = useState(null);   // { id, pipeline } of an open Meta/Google lead
  const seg = segment === 'charter' || segment === 'legal' ? segment : 'aviation';
  const status = route.params.status || LEGACY[route.params.filter] || 'active';
  const source = route.params.source || 'all';
  // Newest enquiry first by default, so cards stay in one steady order; "Due first" puts overdue and due-today on top.
  const sort = route.params.sort || (status === 'now' || status === 'today' ? 'due' : 'newest');
  const max = data?.max || 3;

  // #/leads?adlead=<id> (Home's Today, a WhatsApp chat) opens that Meta/Google lead.
  useEffect(() => {
    const want = route.params.adlead;
    if (!want) return;
    const r = data?.rows?.find((x) => x.id === want);
    if (r || data) { setAd({ id: want, pipeline: r?.pipeline || 'pilot_training' }); setParams({ adlead: undefined }); }
  }, [route.params.adlead, data]);
  useEffect(() => { setShown(PAGE); }, [status, source, seg, q]);

  const all = useMemo(() => (data?.rows || []).filter((r) => r.segment === seg).map((r) => ({ r, line: statusLine(r, max) })), [data, seg, max]);
  const searched = useMemo(() => {
    const t = q.trim().toLowerCase(); const d = digits(q);
    if (!t) return all;
    return all.filter(({ r }) => (r.name || '').toLowerCase().includes(t) || (r.city || '').toLowerCase().includes(t)
      || (r.course || '').toLowerCase().includes(t) || srcLabel(r).toLowerCase().includes(t) || (d.length >= 3 && digits(r.phone).includes(d.replace(/^(91|0)(?=\d{10}$)/, ''))));
  }, [all, q]);
  const count = (s, src) => searched.filter(({ r, line }) => (src === 'all' || r.source === src) && inStatus(r, s, line)).length;
  const rows = useMemo(() => searched.filter(({ r, line }) => (source === 'all' || r.source === source) && inStatus(r, status, line))
    .sort(sort === 'due'
      ? (a, b) => { const x = rank(a.r, a.line); const y = rank(b.r, b.line); return x[0] - y[0] || x[1] - y[1] || String(a.r.id).localeCompare(String(b.r.id)); }
      : (a, b) => (Date.parse(b.r.created_at) || 0) - (Date.parse(a.r.created_at) || 0) || String(a.r.id).localeCompare(String(b.r.id))),
  [searched, source, status, sort]);

  const tiles = [
    ['now', 'To call now', count('now', 'all'), 'red'],
    ['today', 'Due later today', count('today', 'all'), 'blue'],
    ['interested', 'Interested', count('interested', 'all'), 'green'],
    ['newtoday', 'New today', count('newtoday', 'all'), 'amber'],
  ];
  const pick = (patch) => setParams(patch);
  const open = (r) => {
    if (r.kind === 'ads') { setAd({ id: r.id, pipeline: r.pipeline }); return; }
    const l = (leads || []).find((x) => x.id === r.id);
    const queue = rows.filter((x) => x.r.kind === 'lead').map((x) => (leads || []).find((l2) => l2.id === x.r.id)).filter(Boolean);
    if (l) onOpenLead(l, queue); else setParams({ lead: r.id });
  };
  const segCount = (s) => (data?.rows || []).filter((r) => r.segment === s && ['tocall', 'followups', 'interested'].includes(r.bucket)).length;

  return (
    <div className="space-y-4" data-testid="leads-hub">
      <div className="lh-seg" role="tablist" aria-label="Business">
        {[['aviation', 'Pilot Training'], ['charter', 'Charter'], ['legal', 'Legal Group']].map(([k, l]) => (
          <button key={k} type="button" role="tab" aria-selected={seg === k} className="lh-seg-btn" onClick={() => setSegment(k)}>
            {l}<span className="lh-seg-n">{data ? segCount(k) : ''}</span>
          </button>
        ))}
      </div>

      <div className="lh-tiles">
        {tiles.map(([k, l, n, tone]) => (
          <button key={k} type="button" className="lh-tile" aria-pressed={status === k} onClick={() => pick({ status: status === k ? undefined : k, filter: undefined })} data-testid={`lh-tile-${k}`}>
            <span className="lh-tile-l">{l}</span>
            <span className="lh-tile-n" style={{ color: n ? TONES[tone].ink : undefined }}>{data ? n : '…'}</span>
          </button>
        ))}
      </div>

      <div className="flex flex-wrap items-center gap-2">
        <label className="lh-search">
          <Icon name="search" size={16} />
          <span className="sr-only">Search leads</span>
          <input type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Name, phone, city or course" data-testid="lh-search" />
        </label>
        {seg !== 'legal' && <button type="button" className="lh-btn lh-btn-primary" onClick={onAddQuery}><Icon name="plus" size={16} />{seg === 'charter' ? 'Add enquiry' : 'Add lead'}</button>}
        <button type="button" className="lh-btn" onClick={() => { onSync?.(); reload(true); }} aria-label="Refresh"><Icon name="refresh" size={16} /><span className="hidden sm:inline">Refresh</span></button>
      </div>

      <div className="lh-chips" role="group" aria-label="Source">
        {SOURCES.filter(([k]) => k === 'all' || k === source || ['website', 'meta'].includes(k) || searched.some(({ r }) => r.source === k)).map(([k, l]) => (
          <button key={k} type="button" className="lh-chip" aria-pressed={source === k} onClick={() => pick({ source: k === 'all' ? undefined : k })}>
            {l}<span className="lh-chip-n">{count(status, k)}</span>
          </button>
        ))}
      </div>
      <div className="lh-chips lh-chips-sm" role="group" aria-label="Status">
        {SPECIAL[status] && (
          <button type="button" className="lh-chip" aria-pressed="true" onClick={() => pick({ status: undefined })}>
            {SPECIAL[status]}<span className="lh-chip-n">{rows.length}</span><Icon name="close" size={14} />
          </button>
        )}
        {STATUSES.filter(([k]) => k !== 'quarantine' || count('quarantine', source) > 0 || status === 'quarantine').map(([k, l]) => (
          <button key={k} type="button" className="lh-chip" aria-pressed={status === k} onClick={() => pick({ status: k === 'active' ? undefined : k, filter: undefined })}>
            {l}<span className="lh-chip-n">{count(k, source)}</span>
          </button>
        ))}
      </div>

      <div className="flex items-center justify-between gap-2 flex-wrap">
        <span className="text-[13px] text-glass-secondary" data-testid="lh-count">{data ? `${rows.length} lead${rows.length === 1 ? '' : 's'}` : ''}
          {data && (source !== 'all' || status !== 'active') && <> · {[source !== 'all' && SOURCE_NAME[source], status !== 'active' && STATUS_NAME[status]].filter(Boolean).join(' · ')}
            {' '}<button type="button" className="ta-more" style={{ minHeight: 0 }} onClick={() => pick({ status: undefined, source: undefined })}>Clear</button></>}</span>
        <div className="lh-seg lh-sort" role="group" aria-label="Sort">
          {[['newest', 'Newest first'], ['due', 'Due first']].map(([k, l]) => (
            <button key={k} type="button" className="lh-seg-btn" aria-pressed={sort === k} aria-selected={sort === k} onClick={() => pick({ sort: k })}>{l}</button>
          ))}
        </div>
      </div>

      {error && !data && (
        <div className="glass-card p-5 text-center">
          <p className="text-sm text-red-700 mb-3">{error}</p>
          <button type="button" className="lh-btn lh-btn-primary" onClick={() => reload(true)}>Try again</button>
        </div>
      )}
      {!data && !error && <div className="lh-grid">{[0, 1, 2, 3, 4, 5].map((i) => <div key={i} className="lh-card lh-skel" aria-hidden="true" />)}</div>}
      {data && rows.length === 0 && (
        <div className="glass-card p-6 text-center" data-testid="lh-empty">
          <p className="text-[15px] font-semibold text-glass-primary mb-1">
            {q ? `No leads match "${q}"` : source !== 'all' && status !== 'active' ? `No ${SOURCE_NAME[source] || source} leads in ${STATUS_NAME[status] || status}`
              : status === 'now' ? 'Nobody to call right now' : 'No leads here'}
          </p>
          <p className="text-sm text-glass-secondary mb-3">
            {q ? 'Check the spelling, or search by phone number.'
              : source !== 'all' && count('all', source) > 0 ? `There ${count('all', source) === 1 ? 'is' : 'are'} ${count('all', source)} ${SOURCE_NAME[source]} lead${count('all', source) === 1 ? '' : 's'} with other statuses.` : 'Try another filter.'}
          </p>
          <div className="flex justify-center gap-2 flex-wrap">
            {q && <button type="button" className="lh-btn" onClick={() => setQ('')}>Clear search</button>}
            {source !== 'all' && status !== 'all' && count('all', source) > 0 && <button type="button" className="lh-btn lh-btn-primary" onClick={() => pick({ status: 'all' })}>See all {count('all', source)} {SOURCE_NAME[source]} leads</button>}
            {(status !== 'active' || source !== 'all') && <button type="button" className="lh-btn" onClick={() => pick({ status: undefined, source: undefined })}>Clear filters</button>}
          </div>
        </div>
      )}
      {data && rows.length > 0 && (
        <div className="lh-grid">
          {rows.slice(0, shown).map(({ r, line }) => <Card key={`${r.kind}-${r.id}`} r={r} line={line} onOpen={open} />)}
        </div>
      )}
      {rows.length > shown && (
        <div className="text-center"><button type="button" className="lh-btn" onClick={() => setShown(shown + PAGE)}>Show {Math.min(PAGE, rows.length - shown)} more of {rows.length - shown}</button></div>
      )}

      {footer}

      {ad && (
        <Suspense fallback={null}>
          <AdsLeadWindow id={ad.id} pipeline={ad.pipeline} access={adsAccess} onClose={() => { setAd(null); reload(true); }} onChanged={() => reload(true)} />
        </Suspense>
      )}
    </div>
  );
}
