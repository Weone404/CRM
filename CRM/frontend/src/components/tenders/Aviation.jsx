// Tenders > Aviation auctions (#/tenders?src=av): aircraft, helicopters, engines, APUs, landing gear, avionics and parts sold by
// governments, courts / liquidators, customs, banks and auction houses. Official sources at 6:15 AM + a daily web search on the
// Mac Mini (aviation-auctions Edge Function, migration 165). Filters live in the address:
//   ?src=av&q=&region=&type=&within=&ver=1&stage=&status=&sort=&new=1     list      ?src=av&id=12   one auction open
//   ?src=av&tab=contacts                                                     banks, departments and auctioneers
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { navigate, useRoute, setParams } from '../../utils/route';
import { showToast } from '../../utils/toast';
import { promptDialog, confirmDialog } from '../ui/dialogs';
import AppleSelect from '../ui/AppleSelect';
import Icon from '../icons';
import { Pill, Empty } from './ui';
import { rpc, friendly, avFn, STAGE, WITHIN, when, dateLabel } from './kit';
import { ASSETS, ASSET, REGIONS, SOURCES, AV_SORTS, flag, priceLabel, avDays, isLead } from './av';
import AvSheet from './AvSheet';
import AvContacts from './AvContacts';

const PAGE = 50;
function filtersFrom(p) {
  return {
    q: p.q || '', region: p.region || '', asset_type: p.type || '', within: p.within || '', verified: p.ver === '1', stage: p.stage || '',
    status: p.status || 'live', sort: p.sort || 'closing', new_today: p.new === '1', source: p.source || '', open_only: p.open === '1',
  };
}
function paramsFrom(f) {
  return {
    src: 'av', q: f.q || undefined, region: f.region || undefined, type: f.asset_type || undefined, within: f.within || undefined,
    ver: f.verified ? '1' : undefined, stage: f.stage || undefined, status: f.status !== 'live' ? f.status : undefined,
    sort: f.sort !== 'closing' ? f.sort : undefined, new: f.new_today ? '1' : undefined, source: f.source || undefined, open: f.open_only ? '1' : undefined,
  };
}

export default function Aviation({ access, staff, me }) {
  const route = useRoute();
  const tab = route.params.tab === 'contacts' ? 'contacts' : 'list';
  const f = useMemo(() => filtersFrom(route.params), [route.params]);
  const key = JSON.stringify(f);
  const openId = route.params.id ? Number(route.params.id) : null;
  const [meta, setMeta] = useState(null);
  const [list, setList] = useState({ rows: [], total: 0 });
  const [loading, setLoading] = useState(true);
  const [more, setMore] = useState(false);
  const [err, setErr] = useState('');
  const [search, setSearch] = useState(route.params.q || '');
  const [quickBusy, setQuickBusy] = useState(null);
  const seq = useRef(0);

  const loadMeta = useCallback(() => rpc('api_av_meta').then(setMeta).catch((e) => setErr(friendly(e))), []);
  const load = useCallback(async () => {
    const my = ++seq.current;
    setLoading(true);
    try {
      const r = await rpc('api_av_list', { p: { ...f, limit: PAGE, offset: 0 } });
      if (my === seq.current) { setList(r); setErr(''); }
    } catch (e) { if (my === seq.current) setErr(friendly(e)); } finally { if (my === seq.current) setLoading(false); }
  }, [key]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { loadMeta(); }, [loadMeta]);
  useEffect(() => { if (tab === 'list') load(); }, [load, tab]);
  useEffect(() => { setSearch(route.params.q || ''); }, [route.params.q]);
  useEffect(() => {
    if ((route.params.q || '') === search) return undefined;
    const t = setTimeout(() => setParams({ q: search || undefined }), 350);
    return () => clearTimeout(t);
  }, [search]); // eslint-disable-line react-hooks/exhaustive-deps

  const setF = (patch) => navigate('tenders', null, paramsFrom({ ...f, ...patch }), { replace: true, scroll: false });
  const only = (patch) => navigate('tenders', null, paramsFrom({ ...filtersFrom({}), sort: f.sort, ...patch }), { replace: true, scroll: false });
  const patchRow = (row) => setList((l) => ({ ...l, rows: l.rows.map((r) => (r.id === row.id ? { ...r, ...row } : r)) }));
  const loadMore = async () => {
    setMore(true);
    try {
      const r = await rpc('api_av_list', { p: { ...f, limit: PAGE, offset: list.rows.length } });
      setList((l) => ({ ...r, rows: [...l.rows, ...r.rows] }));
    } catch (e) { showToast(friendly(e), 'error'); } finally { setMore(false); }
  };
  const quick = async (a, what) => {
    let patch;
    if (what === 'interested') patch = { stage: 'interested' };
    else if (what === 'me') patch = { assignee_id: me };
    else {
      const reason = await promptDialog('Why skip this auction?', { placeholder: 'e.g. Wrong type, too far, condition', required: true, confirmText: 'Skip' });
      if (!reason) return;
      patch = { stage: 'skipped', skip_reason: reason };
    }
    setQuickBusy(a.id);
    try {
      const r = await rpc('api_av_save', { p_id: a.id, p_patch: patch });
      patchRow(r);
      showToast(r.task_created ? 'Interested. Reminder added to Tasks 3 days before the deadline.' : what === 'me' ? 'Assigned to you' : what === 'skip' ? 'Skipped' : 'Marked interested', 'success');
      loadMeta();
    } catch (e) { showToast(friendly(e), 'error'); } finally { setQuickBusy(null); }
  };
  const checkNow = async () => {
    if (!(await confirmDialog('Check the official auction sources now?', { message: 'Reads GSA Auctions, IBBI and Heritage Global. Allowed once an hour; takes about a minute. The worldwide web search runs on the Mac Mini once a day.', confirmText: 'Check' }))) return;
    try {
      await avFn('refresh');
      showToast('Checking… new auctions appear in about a minute', 'success');
      setTimeout(() => { loadMeta(); load(); }, 70000);
    } catch (e) { showToast(friendly(e), 'error'); }
  };

  const pills = [
    f.new_today && { k: 'new', label: 'New today', clear: { new_today: false } },
    f.region && { k: 'region', label: f.region, clear: { region: '' } },
    f.asset_type && { k: 'type', label: ASSET[f.asset_type] || f.asset_type, clear: { asset_type: '' } },
    f.within !== '' && { k: 'within', label: WITHIN.find((w) => w.value === String(f.within))?.label || `Within ${f.within} days`, clear: { within: '' } },
    f.verified && { k: 'ver', label: 'Verified only', clear: { verified: false } },
    f.stage && { k: 'stage', label: STAGE[f.stage]?.label || f.stage, clear: { stage: '' } },
    f.source && { k: 'source', label: SOURCES[f.source] || f.source, clear: { source: '' } },
    f.open_only && { k: 'open', label: 'Still open', clear: { open_only: false } },
    f.status !== 'live' && { k: 'status', label: f.status === 'closed' ? 'Closed' : 'Live + closed', clear: { status: 'live' } },
    f.q && { k: 'q', label: `“${f.q}”`, clear: { q: '' } },
  ].filter(Boolean);
  const runs = meta?.runs || [];
  const lastBad = runs.find((r) => r.status !== 'running') ;
  const warn = lastBad && ['error', 'partial'].includes(lastBad.status) ? lastBad : null;

  return (
    <>
      <div className="td-sub mb-3">
        Official sources {meta?.last_official ? `checked ${when(meta.last_official)}` : 'checked daily at 6:15 AM'} ·
        web search {meta?.last_sweep ? when(meta.last_sweep) : 'daily on the Mac Mini (Mon–Sat)'}
        {access.can_manage && tab === 'list' && (
          <button type="button" className="td-btn td-btn-plain td-btn-sm ml-2" onClick={checkNow} title="Check the official sources now (once an hour)"><Icon name="refresh" size={15} />Check now</button>
        )}
      </div>
      {warn && tab === 'list' && (
        <div className="td-banner mb-3"><span className="flex-1">Last check: <b>{warn.status === 'partial' ? 'partly done' : 'failed'}</b>. {warn.error || ''}</span></div>
      )}

      <div className="td-chips mb-3" role="tablist" aria-label="Aviation auctions">
        <button type="button" className="td-chip" role="tab" aria-selected={tab === 'list'} aria-pressed={tab === 'list'} onClick={() => setParams({ tab: undefined })}>Auctions</button>
        <button type="button" className="td-chip" role="tab" aria-selected={tab === 'contacts'} aria-pressed={tab === 'contacts'} onClick={() => setParams({ tab: 'contacts', id: undefined })}>Sellers & contacts</button>
      </div>

      {tab === 'contacts' ? <AvContacts /> : (
        <>
          <div className="td-tiles mb-4">
            <Tile n={meta?.live} l="Live auctions" on={() => only({})} />
            <Tile n={meta?.new_today} l="New today" on={() => only({ new_today: true, status: 'all', sort: 'newest' })} />
            <Tile n={meta?.closing_7} l="Closing in 7 days" tone="#C62828" on={() => only({ within: '7', open_only: true })} />
            <Tile n={meta?.verified} l="Verified" on={() => only({ verified: true })} />
            <Tile n={meta?.interested} l="Interested" on={() => only({ stage: 'interested' })} />
          </div>

          <div className="td-chips mb-2" role="toolbar" aria-label="Regions">
            <button type="button" className="td-chip" aria-pressed={!f.region} onClick={() => setF({ region: '' })}>All regions</button>
            {REGIONS.filter((r) => r !== 'Other' || meta?.by_region?.Other).map((r) => (
              <button key={r} type="button" className="td-chip" aria-pressed={f.region === r} onClick={() => setF({ region: f.region === r ? '' : r })}>
                {r}<span className="td-count">{meta?.by_region?.[r] ?? ''}</span>
              </button>
            ))}
          </div>

          <div className="flex flex-wrap items-center gap-2 mb-3">
            <div className="relative flex-1 min-w-[200px]">
              <input className="td-input" type="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search aircraft, serial, seller or place" aria-label="Search auctions" />
            </div>
            <AppleSelect value={f.asset_type} onChange={(e) => setF({ asset_type: e.target.value })} aria-label="Asset type">
              <option value="">All asset types</option>
              {ASSETS.map((x) => <option key={x.id} value={x.id}>{x.label}{meta?.by_type?.[x.id] ? ` (${meta.by_type[x.id]})` : ''}</option>)}
            </AppleSelect>
            <AppleSelect value={f.within} onChange={(e) => setF({ within: e.target.value })} aria-label="Closing within">
              {WITHIN.map((w) => <option key={w.value} value={w.value}>{w.label}</option>)}
            </AppleSelect>
            <AppleSelect value={f.sort} onChange={(e) => setF({ sort: e.target.value })} aria-label="Sort">
              {AV_SORTS.map((s) => <option key={s.value} value={s.value}>{s.label}</option>)}
            </AppleSelect>
            <AppleSelect value={f.source} onChange={(e) => setF({ source: e.target.value })} aria-label="Found by">
              <option value="">All sources</option>
              {Object.entries(SOURCES).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
            </AppleSelect>
            <button type="button" className="td-chip" aria-pressed={f.verified} onClick={() => setF({ verified: !f.verified })}>Verified only</button>
            <AppleSelect value={f.status} onChange={(e) => setF({ status: e.target.value })} aria-label="Status">
              <option value="live">Live</option><option value="closed">Closed</option><option value="all">All</option>
            </AppleSelect>
          </div>

          {pills.length > 0 && (
            <div className="flex flex-wrap items-center gap-1.5 mb-2" aria-label="Filters on">
              {pills.map((x) => (
                <button key={x.k} type="button" className="td-filter-pill" onClick={() => { if (x.k === 'q') setSearch(''); setF(x.clear); }} aria-label={`Remove filter ${x.label}`}>
                  {x.label}<Icon name="close" size={12} />
                </button>
              ))}
              {pills.length > 1 && <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => { setSearch(''); only({ sort: 'closing' }); }}>Clear all</button>}
            </div>
          )}
          <div className="flex items-center gap-2 mb-2 px-1">
            <span className="td-note whitespace-nowrap">{loading && !list.rows.length ? 'Loading…' : `${list.total} auction${list.total === 1 ? '' : 's'}`}</span>
            <button type="button" className="td-btn td-btn-sm td-btn-plain shrink-0" onClick={() => { loadMeta(); load(); }} disabled={loading} title="Reload the list from the CRM">
              <span className={loading ? 'td-spin' : ''} style={{ display: 'inline-flex' }}><Icon name="refresh" size={15} /></span>Reload
            </button>
          </div>
          {err && <div className="td-banner mb-3"><span className="flex-1">{err}</span><button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={load}>Try again</button></div>}

          {!loading && !list.rows.length && !err ? (
            <Empty title={runs.length ? 'No auctions match' : 'No auctions yet'} icon="plane">
              {runs.length ? (
                <span className="flex flex-col items-center gap-2">
                  <span>{pills.length ? 'Some filters are on.' : 'Nothing live right now.'}</span>
                  {pills.length ? <button type="button" className="td-btn td-btn-sm td-btn-soft" onClick={() => { setSearch(''); only({}); }}>Clear all filters</button> : null}
                </span>
              ) : 'The first check at 6:15 AM fills this list. Managers can press Check now.'}
            </Empty>
          ) : (
            <div className="td-cards" style={{ opacity: loading ? 0.45 : 1, transition: 'opacity .15s ease' }} aria-busy={loading}>
              {list.rows.map((a) => <AvCard key={a.id} a={a} onOpen={(id) => setParams({ id })} onQuick={quick} busy={quickBusy === a.id} canAssignMe={!!me} />)}
            </div>
          )}
          {list.rows.length < list.total && (
            <div className="flex justify-center mt-3">
              <button type="button" className="td-btn td-btn-plain" onClick={loadMore} disabled={more}>{more ? 'Loading…' : `Show more (${list.total - list.rows.length} left)`}</button>
            </div>
          )}
        </>
      )}

      {openId && <AvSheet id={openId} staff={staff} me={me} onClose={() => setParams({ id: undefined })} onChanged={(row) => { patchRow(row); loadMeta(); }} />}
    </>
  );
}

function AvCard({ a, onOpen, onQuick, busy, canAssignMe }) {
  const d = avDays(a);
  return (
    <div className="td-tcard" data-av={a.id}>
      <button type="button" className="td-tcard-main" onClick={() => onOpen(a.id)} aria-label={`Open auction ${a.title}`}>
        {a.image_url ? <img className="td-thumb" src={a.image_url} alt="" loading="lazy" referrerPolicy="no-referrer" onError={(e) => { e.currentTarget.style.display = 'none'; }} /> : null}
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-1.5 mb-1">
            <span className={`td-count-chip ${d.cls}`}>{a.live ? d.text : 'Closed'}</span>
            <span className="td-pill" title={a.country || 'Country not stated'} style={{ background: 'rgba(118,118,128,0.10)' }}>{flag(a.country)} {a.country || 'Intl'}</span>
            <Pill tone="teal">{ASSET[a.asset_type] || a.asset_type}</Pill>
            {a.verified ? <Pill tone="green" title={a.verify_note || ''}>Verified</Pill>
              : isLead(a) ? <Pill tone="red" title={a.verify_note || ''}>Unverified lead</Pill>
                : <Pill tone="orange" title={a.verify_note || ''}>Needs check</Pill>}
            {a.is_new && <Pill tone="blue">New</Pill>}
            {a.also_listed > 0 && <Pill tone="purple" title="The same asset was found on other sites">Also listed {a.also_listed}×</Pill>}
            {a.stage !== 'new' && <Pill tone={STAGE[a.stage]?.tone}>{STAGE[a.stage]?.label}</Pill>}
          </div>
          <div className="td-tcard-title">{a.title.split('\n')[0]}</div>
          <div className="td-facts">
            <span className="td-fact-strong">{a.seller || 'Seller in notice'}</span>
            {a.location && <span>{a.location}</span>}
            <span>{priceLabel(a)}</span>
            {a.deposit_deadline && <span>Deposit by {dateLabel(a.deposit_deadline)}</span>}
            {a.closes_on && <span>Closes {dateLabel(a.closes_on)}</span>}
          </div>
          {a.assignee && <div className="td-note mt-1">· {a.assignee}</div>}
        </div>
      </button>
      <div className="td-quick" role="group" aria-label="Quick actions">
        {a.stage === 'new' || a.stage === 'reviewing' ? <button type="button" className="td-btn td-btn-sm td-btn-soft" disabled={busy} onClick={() => onQuick(a, 'interested')}>Interested</button> : null}
        {!a.assignee_id && canAssignMe && <button type="button" className="td-btn td-btn-sm td-btn-plain" disabled={busy} onClick={() => onQuick(a, 'me')}>Assign to me</button>}
        {a.stage !== 'skipped' && <button type="button" className="td-btn td-btn-sm td-btn-plain" disabled={busy} onClick={() => onQuick(a, 'skip')}>Skip</button>}
        <a className="td-btn td-btn-sm td-btn-plain" href={a.official_url} target="_blank" rel="noopener noreferrer"><Icon name="external" size={14} />Official page</a>
      </div>
    </div>
  );
}

function Tile({ n, l, on, tone }) {
  return (
    <button type="button" className="td-tile" onClick={on}>
      <span className="td-tile-n" style={tone && n ? { color: tone } : undefined}>{n ?? '–'}</span>
      <span className="td-tile-l">{l}</span>
    </button>
  );
}

