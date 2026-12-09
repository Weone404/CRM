// Tenders (sidebar > Growth > Tenders, #/tenders): live tenders from TenderDetail, pulled once a day (06:07 IST) by the
// tenderdetail-sync Edge Function. Data: api_td_* (migration 161). Filtering, sorting and paging run in the database;
// the page shows what it has at once and refreshes behind it.
//   #/tenders                 list (filters are in the address: ?q=&query=&state=&within=&stage=&assignee=&status=&sort=)
//   #/tenders?tdr=58885457    the same list with that tender open
//   #/tenders/settings        sync health, TenderDetail sign-in, renewal, who can open Tenders
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { navigate, useRoute, setParams } from '../utils/route';
import { showToast } from '../utils/toast';
import { promptDialog, confirmDialog } from './ui/dialogs';
import AppleSelect from './ui/AppleSelect';
import { Segmented } from './ui/AppleControls';
import Icon from './icons';
import { Pill, Empty } from './tenders/ui';
import TenderSheet from './tenders/TenderSheet';
import TenderSettings from './tenders/Settings';
import { rpc, friendly, tdFn, STAGES, STAGE, SORTS, WITHIN, RUN_STATUS, valueLabel, dateLabel, daysLeft, when, toCsv, download } from './tenders/kit';
import './tenders/tenders.css';

const PAGE = 50;
const CACHE = 'td:meta';
const read = (k) => { try { return JSON.parse(localStorage.getItem(k) || 'null'); } catch { return null; } };
const write = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* full or private mode */ } };

function useWide(px = 900) {
  const q = `(min-width: ${px}px)`;
  const [wide, setWide] = useState(() => typeof window !== 'undefined' && window.matchMedia(q).matches);
  useEffect(() => { const m = window.matchMedia(q); const on = () => setWide(m.matches); m.addEventListener('change', on); return () => m.removeEventListener('change', on); }, [q]);
  return wide;
}

// Address params -> api_td_list filters
function filtersFrom(p) {
  return {
    q: p.q || '', query_id: p.query || '', states: p.state ? p.state.split('|') : [], within: p.within || '',
    stages: p.stage ? p.stage.split('|') : [], assignee: p.assignee || '', status: p.status || 'live', sort: p.sort || 'closing',
    value_min: p.vmin || '', value_max: p.vmax || '', new_only: p.new === '1', authority: p.auth || '',
  };
}
function paramsFrom(f) {
  return {
    q: f.q || undefined, query: f.query_id || undefined, state: f.states?.length ? f.states.join('|') : undefined, within: f.within || undefined,
    stage: f.stages?.length ? f.stages.join('|') : undefined, assignee: f.assignee || undefined, status: f.status && f.status !== 'live' ? f.status : undefined,
    sort: f.sort && f.sort !== 'closing' ? f.sort : undefined, vmin: f.value_min || undefined, vmax: f.value_max || undefined,
    new: f.new_only ? '1' : undefined, auth: f.authority || undefined,
  };
}

export default function Tenders({ access: shellAccess }) {
  const route = useRoute();
  const wide = useWide();
  const view = route.section === 'settings' ? 'settings' : 'list';
  const [meta, setMeta] = useState(() => read(CACHE));
  const [list, setList] = useState({ rows: [], total: 0 });
  const [loading, setLoading] = useState(true);
  const [more, setMore] = useState(false);
  const [err, setErr] = useState('');
  const [showFilters, setShowFilters] = useState(false);
  const [search, setSearch] = useState(route.params.q || '');
  const access = meta?.access || shellAccess || {};
  const f = useMemo(() => filtersFrom(route.params), [route.params]);
  const key = JSON.stringify(f);
  const openTdr = route.params.tdr ? Number(route.params.tdr) : null;
  const seq = useRef(0);

  const loadMeta = useCallback(() => rpc('api_td_meta').then((m) => { setMeta(m); write(CACHE, m); }).catch((e) => setErr(friendly(e))), []);
  const load = useCallback(async () => {
    const my = ++seq.current;
    setLoading(true);
    try {
      const r = await rpc('api_td_list', { p: { ...f, limit: PAGE, offset: 0 } });
      if (my === seq.current) { setList(r); setErr(''); }
    } catch (e) { if (my === seq.current) setErr(friendly(e)); } finally { if (my === seq.current) setLoading(false); }
  }, [key]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { loadMeta(); }, [loadMeta]);
  useEffect(() => { if (view === 'list') load(); }, [load, view]);
  useEffect(() => { setSearch(route.params.q || ''); }, [route.params.q]);
  // Search waits for a short pause in typing.
  useEffect(() => {
    if ((route.params.q || '') === search) return undefined;
    const t = setTimeout(() => setParams({ q: search || undefined }), 350);
    return () => clearTimeout(t);
  }, [search]); // eslint-disable-line react-hooks/exhaustive-deps

  const loadMore = async () => {
    setMore(true);
    try {
      const r = await rpc('api_td_list', { p: { ...f, limit: PAGE, offset: list.rows.length } });
      setList((l) => ({ ...r, rows: [...l.rows, ...r.rows] }));
    } catch (e) { showToast(friendly(e), 'error'); } finally { setMore(false); }
  };
  const setF = (patch) => navigate('tenders', null, paramsFrom({ ...f, ...patch }), { replace: true, scroll: false });
  const open = (tdr) => setParams({ tdr });
  const close = () => setParams({ tdr: undefined });
  const patchRow = (row) => setList((l) => ({ ...l, rows: l.rows.map((r) => (r.tdr === row.tdr ? { ...r, ...row } : r)) }));

  const refreshNow = async () => {
    if (!(await confirmDialog('Refresh from TenderDetail now?', { message: 'Signs in once and reads your saved queries. Allowed once an hour; takes about a minute.', confirmText: 'Refresh' }))) return;
    try {
      await tdFn('refresh');
      showToast('Refreshing from TenderDetail… new tenders appear in about a minute', 'success');
      setTimeout(() => { loadMeta(); load(); }, 75000);
    } catch (e) { showToast(friendly(e), 'error'); }
  };
  const saveView = async () => {
    const name = await promptDialog('Save this view', { placeholder: 'e.g. Punjab, closing this week', required: true, confirmText: 'Save' });
    if (!name) return;
    try { await rpc('api_td_view_save', { p_name: name, p_filters: f }); showToast('View saved', 'success'); loadMeta(); }
    catch (e) { showToast(friendly(e), 'error'); }
  };
  const exportCsv = async () => {
    try {
      const r = await rpc('api_td_list', { p: { ...f, limit: 200, offset: 0 } });
      let rows = r.rows;
      for (let off = 200; off < r.total && off < 2000; off += 200) rows = rows.concat((await rpc('api_td_list', { p: { ...f, limit: 200, offset: off } })).rows);
      download(`Tenders-${new Date().toISOString().slice(0, 10)}.csv`, toCsv(rows));
      showToast(`${rows.length} tender${rows.length === 1 ? '' : 's'} exported`, 'success');
    } catch (e) { showToast(friendly(e), 'error'); }
  };

  const counts = meta?.counts || {};
  const lastRun = meta?.last_run;
  const runBad = lastRun && ['login_failed', 'parser_error', 'blocked', 'error'].includes(lastRun.status);
  const activeFilters = [f.states.length, f.within, f.stages.length, f.assignee, f.value_min, f.value_max, f.authority, f.new_only, f.status !== 'live'].filter(Boolean).length;

  return (
    <div className="td pb-10">
      <div className="td-head">
        <div className="min-w-0">
          <h1 className="td-title">Tenders</h1>
          <div className="td-sub">
            From TenderDetail · {lastRun?.finished_at ? `synced ${when(lastRun.finished_at)}` : 'syncs daily at 6:07 AM'}
          </div>
        </div>
        <div className="flex items-center gap-2">
          {access.can_manage && view === 'list' && (
            <button type="button" className="td-btn td-btn-plain td-btn-sm" onClick={refreshNow}><Icon name="refresh" size={16} />Refresh now</button>
          )}
          <button type="button" className="td-btn td-btn-plain td-btn-sm" onClick={() => navigate('tenders', view === 'settings' ? null : 'settings')}>
            <Icon name={view === 'settings' ? 'list' : 'settings'} size={16} />{view === 'settings' ? 'Tenders' : 'Settings'}
          </button>
        </div>
      </div>

      {runBad && view === 'list' && (
        <div className="td-banner mb-3">
          <span className="flex-1">Last sync: <b>{RUN_STATUS[lastRun.status]?.[0]}</b>. {lastRun.error || ''}</span>
          <button type="button" className="td-btn td-btn-sm td-btn-soft" onClick={() => navigate('tenders', 'settings')}>Open Settings</button>
        </div>
      )}

      {view === 'settings' ? <TenderSettings access={access} onChanged={() => { loadMeta(); }} /> : (
        <>
          <div className="td-tiles mb-4">
            <Tile n={counts.live} l="Live tenders" on={() => setF({ status: 'live', within: '', new_only: false, stages: [] })} />
            <Tile n={counts.new_today} l="New today" on={() => setF({ sort: 'newest', status: 'live' })} />
            <Tile n={counts.unseen} l="Not opened yet" on={() => setF({ new_only: true, status: 'live' })} />
            <Tile n={counts.closing_48h} l="Closing in 48h" tone="#C62828" on={() => setF({ within: '2', status: 'live' })} />
            <Tile n={counts.in_progress} l="In progress" on={() => setF({ stages: ['reviewing', 'interested', 'preparing_bid'], status: 'live' })} />
          </div>

          <div className="td-chips mb-2" role="toolbar" aria-label="Saved queries">
            <button type="button" className="td-chip" aria-pressed={!f.query_id} onClick={() => setF({ query_id: '' })}>All queries</button>
            {(meta?.queries || []).map((q) => (
              <button key={q.id} type="button" className="td-chip" aria-pressed={String(f.query_id) === String(q.id)} onClick={() => setF({ query_id: String(q.id) })}>
                {q.name}<span className="td-count">{q.live_count ?? ''}</span>
              </button>
            ))}
            {(meta?.views || []).map((v) => (
              <button key={v.id} type="button" className="td-chip" onClick={() => navigate('tenders', null, paramsFrom(v.filters), { replace: true, scroll: false })}
                onContextMenu={async (e) => { e.preventDefault(); if (await confirmDialog(`Delete the view "${v.name}"?`, { danger: true, confirmText: 'Delete' })) { await rpc('api_td_view_delete', { p_id: v.id }).catch(() => {}); loadMeta(); } }}
                title="Saved view (right-click to delete)">★ {v.name}</button>
            ))}
          </div>

          <div className="flex flex-wrap items-center gap-2 mb-3">
            <div className="relative flex-1 min-w-[200px]">
              <input className="td-input" type="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search title, authority, tender no or TDR" aria-label="Search tenders" />
            </div>
            <AppleSelect value={f.sort} onChange={(e) => setF({ sort: e.target.value })} aria-label="Sort">
              {SORTS.map((s) => <option key={s.value} value={s.value}>{s.label}</option>)}
            </AppleSelect>
            <button type="button" className="td-btn td-btn-plain td-btn-sm" onClick={() => setShowFilters((v) => !v)} aria-expanded={showFilters}>
              <Icon name="funnel" size={16} />Filters{activeFilters ? ` (${activeFilters})` : ''}
            </button>
          </div>

          {showFilters && (
            <div className="td-card td-card-pad mb-3">
              <div className="td-filters">
                <label><span className="td-label">State / city</span>
                  <AppleSelect value={f.states[0] || ''} onChange={(e) => setF({ states: e.target.value ? [e.target.value] : [] })} aria-label="State">
                    <option value="">All states</option>
                    {(meta?.states || []).map((s) => <option key={s} value={s}>{s}</option>)}
                  </AppleSelect></label>
                <label><span className="td-label">Closing</span>
                  <AppleSelect value={f.within} onChange={(e) => setF({ within: e.target.value })} aria-label="Closing within">
                    {WITHIN.map((w) => <option key={w.value} value={w.value}>{w.label}</option>)}
                  </AppleSelect></label>
                <label><span className="td-label">Stage</span>
                  <AppleSelect value={f.stages[0] || ''} onChange={(e) => setF({ stages: e.target.value ? [e.target.value] : [] })} aria-label="Stage">
                    <option value="">Any stage</option>
                    {STAGES.map((s) => <option key={s.id} value={s.id}>{s.label}</option>)}
                  </AppleSelect></label>
                <label><span className="td-label">Assigned to</span>
                  <AppleSelect value={f.assignee} onChange={(e) => setF({ assignee: e.target.value })} aria-label="Assigned to">
                    <option value="">Anyone</option><option value="me">Me</option><option value="none">Nobody yet</option>
                    {(meta?.staff || []).map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
                  </AppleSelect></label>
                <label><span className="td-label">Status</span>
                  <AppleSelect value={f.status} onChange={(e) => setF({ status: e.target.value })} aria-label="Status">
                    <option value="live">Live</option><option value="closed">Closed</option><option value="all">All</option>
                  </AppleSelect></label>
                <label><span className="td-label">Authority</span>
                  <input className="td-input" defaultValue={f.authority} onBlur={(e) => setF({ authority: e.target.value.trim() })} placeholder="e.g. Indian Air Force" /></label>
                <label><span className="td-label">Value from (₹)</span>
                  <input className="td-input" inputMode="numeric" defaultValue={f.value_min} onBlur={(e) => setF({ value_min: e.target.value.replace(/\D/g, '') })} placeholder="0" /></label>
                <label><span className="td-label">Value up to (₹)</span>
                  <input className="td-input" inputMode="numeric" defaultValue={f.value_max} onBlur={(e) => setF({ value_max: e.target.value.replace(/\D/g, '') })} placeholder="Any" /></label>
              </div>
              <div className="td-note mt-2">Value filters only match tenders whose value is published; most say "in documents".</div>
              <div className="flex flex-wrap gap-2 mt-3">
                <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => navigate('tenders', null, {}, { replace: true, scroll: false })}>Clear all</button>
                <button type="button" className="td-btn td-btn-sm td-btn-soft" onClick={saveView}>Save this view</button>
              </div>
            </div>
          )}

          <div className="flex items-center justify-between mb-2 px-1">
            <span className="td-note">{loading && !list.rows.length ? 'Loading…' : `${list.total} tender${list.total === 1 ? '' : 's'}${loading ? ' · updating…' : ''}`}</span>
            <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={exportCsv} disabled={!list.total}><Icon name="outbox" size={16} />Export to Excel</button>
          </div>
          {err && <div className="td-banner mb-3"><span className="flex-1">{err}</span><button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={load}>Try again</button></div>}

          {!loading && !list.rows.length && !err ? (
            <Empty title={lastRun ? 'No tenders match' : 'No tenders yet'} icon="search">
              {lastRun ? 'Try fewer filters.' : 'The first sync fills this list. Admin: save the TenderDetail sign-in in Settings, then press Refresh now.'}
            </Empty>
          ) : wide ? (
            <div className="td-card overflow-hidden">
              <table className="td-table">
                <thead><tr><th>Tender</th><th>Location</th><th>Value</th><th>Closing</th><th>Stage</th></tr></thead>
                <tbody>
                  {list.rows.map((t) => {
                    const d = daysLeft(t);
                    return (
                      <tr key={t.tdr} onClick={() => open(t.tdr)} tabIndex={0} onKeyDown={(e) => { if (e.key === 'Enter') open(t.tdr); }}>
                        <td style={{ maxWidth: 520 }}>
                          <div className="flex gap-2">
                            {t.is_new ? <span className="td-new" title="Not opened yet" /> : <span style={{ width: 8 }} />}
                            <div className="min-w-0">
                              <div className="font-semibold td-clamp">{t.title}</div>
                              <div className="td-note mt-0.5">{t.authority || '—'} · TDR {t.tdr}{t.corrigendum ? ' · Corrigendum' : ''}</div>
                            </div>
                          </div>
                        </td>
                        <td className="whitespace-nowrap">{[t.city, t.state].filter(Boolean).join(', ') || '—'}</td>
                        <td className="whitespace-nowrap">{valueLabel(t)}</td>
                        <td><div className="whitespace-nowrap">{dateLabel(t.closing_date) || '—'}</div><div className={`td-days text-[13px] ${d.cls}`}>{d.text}</div></td>
                        <td><Pill tone={STAGE[t.stage]?.tone}>{STAGE[t.stage]?.label}</Pill>{t.assignee ? <div className="td-note mt-1">{t.assignee}</div> : null}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          ) : (
            <div className="td-list">
              {list.rows.map((t) => {
                const d = daysLeft(t);
                return (
                  <button key={t.tdr} type="button" className="td-row items-start" onClick={() => open(t.tdr)}>
                    {t.is_new ? <span className="td-new" title="Not opened yet" /> : <span style={{ width: 8 }} />}
                    <div className="td-row-main">
                      <div className="font-semibold td-clamp text-[15px]">{t.title}</div>
                      <div className="td-row-sub">{t.authority || '—'}{t.state ? ` · ${t.state}` : ''}</div>
                      <div className="flex flex-wrap items-center gap-2 mt-1.5">
                        <span className={`td-days text-[13px] ${d.cls}`}>{d.text}</span>
                        <span className="td-note">{valueLabel(t)}</span>
                        <Pill tone={STAGE[t.stage]?.tone}>{STAGE[t.stage]?.label}</Pill>
                      </div>
                    </div>
                  </button>
                );
              })}
            </div>
          )}
          {list.rows.length < list.total && (
            <div className="flex justify-center mt-3">
              <button type="button" className="td-btn td-btn-plain" onClick={loadMore} disabled={more}>{more ? 'Loading…' : `Show more (${list.total - list.rows.length} left)`}</button>
            </div>
          )}
        </>
      )}

      {openTdr && <TenderSheet tdr={openTdr} staff={meta?.staff || []} onClose={close} onChanged={(row) => { patchRow(row); loadMeta(); }} />}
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
