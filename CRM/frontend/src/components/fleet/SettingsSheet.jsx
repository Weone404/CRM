// Fleet > Settings: is the live data healthy, how often to check, who can open Fleet, and the DGCA list update.
import { useState } from 'react';
import { rpc, run, useLoad, Spinner } from '../adsKit';
import { confirmDialog } from '../ui/dialogs';
import Icon from '../icons';
import { showToast } from '../../utils/toast';
import { Sheet, CloseX, fleetFn } from './parts';

const fmt = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }) : '—');

export default function SettingsSheet({ health, list, canManage, isAdmin, onClose, onChanged }) {
  const [s, loadS] = useLoad(() => (canManage ? rpc('api_fleet_settings') : Promise.resolve(null)), [canManage]);
  const [people, loadP] = useLoad(() => (isAdmin ? rpc('api_fleet_access_list') : Promise.resolve([])), [isAdmin]);
  const [f, setF] = useState(null);
  const [key, setKey] = useState('');
  const [sweeping, setSweeping] = useState(false);
  const form = f || (s ? { enabled: s.enabled, sweep_minutes: s.sweep_minutes, active_from: s.active_from, active_to: s.active_to, daily_calls: s.daily_calls, source_url: s.source_url,
    jet: s.min_runway?.jet, turboprop: s.min_runway?.turboprop, piston: s.min_runway?.piston } : null);
  const set = (k, v) => setF({ ...form, [k]: v });

  const save = () => run(rpc('api_fleet_settings_save', { p: { enabled: form.enabled, sweep_minutes: Number(form.sweep_minutes), active_from: form.active_from, active_to: form.active_to,
    daily_calls: Number(form.daily_calls), source_url: form.source_url, min_runway: { jet: Number(form.jet), turboprop: Number(form.turboprop), piston: Number(form.piston) },
    ...(key ? { api_key: key } : {}) } }), 'Settings saved').then((r) => { if (r) { setF(null); setKey(''); loadS(); onChanged?.(); } });
  const sweep = async () => { setSweeping(true); const r = await run(fleetFn({ job: 'sweep' })); setSweeping(false);
    if (r) { showToast(r.skipped ? `Not run: ${r.skipped}` : `Checked ${r.calls} areas in ${r.seconds}s: ${r.matched} of our aircraft seen${r.error ? ` (${r.error})` : ''}`, r.skipped || r.error ? 'info' : 'success'); loadS(); onChanged?.(); } };
  const grant = (p, on, manage) => run(rpc('api_fleet_access_set', { p_employee: p.id, p_on: on, p_manage: manage }), on ? `${p.name} can open Fleet` : `${p.name} removed`).then((r) => r && loadP());

  // DGCA list update: JSON made by CRM/tools/fleet/dgca_list.py from the new PDF
  const [rows, setRows] = useState(null); const [preview, setPreview] = useState(null); const [listDate, setListDate] = useState('');
  const readFile = async (file) => {
    try {
      const j = JSON.parse(await file.text());
      const r = Array.isArray(j) ? j : j.operators;
      setRows(r); setListDate(j.list_date || '');
      setPreview(await rpc('api_fleet_import_preview', { p_rows: r }));
    } catch (e) { showToast(`Could not read that file: ${e.message}`, 'error'); }
  };
  const apply = async () => {
    if (!listDate) return;
    if (!(await confirmDialog('Update the DGCA list?', { message: 'Operators and aircraft are updated. Desk notes, statuses and flight history stay. Aircraft no longer on the list are marked, not deleted.', confirmText: 'Update' }))) return;
    run(rpc('api_fleet_import_apply', { p_rows: rows, p_list_date: listDate, p_source: `DGCA List of Non-Scheduled Operators (${listDate})` }), 'DGCA list updated')
      .then((r) => { if (r) { setRows(null); setPreview(null); onChanged?.(); } });
  };

  const okAge = health?.last_ok_at ? (Date.now() - new Date(health.last_ok_at)) / 60000 : null;
  return (
    <Sheet onClose={onClose} label="Fleet settings" head={(
      <div className="flex items-start gap-3">
        <div className="flex-1"><div className="text-[22px] font-bold tracking-tight">Fleet settings</div>
          <div className="text-[13px] text-[rgba(220,235,255,0.65)]">Live data, schedule, access and the DGCA list.</div></div>
        <CloseX onClick={onClose} />
      </div>
    )}>
      <div className="fl-card">
        <h4>Live data</h4>
        <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-[13.5px]">
          <dt className="text-[rgba(60,60,67,0.62)]">Status</dt>
          <dd className="font-semibold" style={{ color: !health?.enabled ? '#8E8E93' : okAge != null && okAge < 120 ? '#248A3D' : '#B25000' }}>
            {!health?.enabled ? 'Paused' : okAge == null ? 'Waiting for the first check' : okAge < 120 ? 'Working' : 'No good check for over 2 hours'}</dd>
          <dt className="text-[rgba(60,60,67,0.62)]">Last check</dt><dd>{fmt(health?.last_sweep_at)}{health?.seen != null ? ` · ${health.matched} of ${health.seen} Indian (VT-) aircraft were ours` : ''}</dd>
          <dt className="text-[rgba(60,60,67,0.62)]">Calls today</dt><dd>{health?.calls_today ?? 0} of {health?.daily_calls}</dd>
          {health?.last_error && <><dt className="text-[rgba(60,60,67,0.62)]">Last problem</dt><dd className="text-[#B25000]">{health.last_error} <span className="text-[rgba(60,60,67,0.5)]">({fmt(health.last_error_at)})</span></dd></>}
          {list && <><dt className="text-[rgba(60,60,67,0.62)]">DGCA list</dt><dd>{new Date(list.date).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })} · {list.operators} operators · {list.aircraft} aircraft</dd></>}
          {s?.counts && <><dt className="text-[rgba(60,60,67,0.62)]">Learned</dt><dd>{s.counts.seen_7d} seen this week · {s.counts.learned_base} bases learned · {s.counts.with_hex} transponders known</dd></>}
        </dl>
        <button type="button" className="fl-btn mt-3" onClick={sweep} disabled={sweeping}>{sweeping ? <Spinner /> : <Icon name="refresh" size={15} />}Check all of India now</button>
        <div className="text-[11.5px] mt-2 text-[rgba(60,60,67,0.5)]">One check = 10 areas of 250 nm (97% of India). Source: adsb.lol, free and open (ODbL); the free limit is about 500 calls a day, so the CRM keeps to the budget below.</div>
      </div>

      {canManage && form && (
        <div className="fl-card grid gap-3">
          <h4>Schedule</h4>
          <label className="flex items-center justify-between gap-3 text-[14px] font-semibold">Live tracking on
            <input type="checkbox" className="w-5 h-5" checked={!!form.enabled} onChange={(e) => set('enabled', e.target.checked)} /></label>
          <div className="grid grid-cols-2 gap-2">
            <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Check every (min)<input className="fl-input mt-1" type="number" min={10} max={240} value={form.sweep_minutes} onChange={(e) => set('sweep_minutes', e.target.value)} /></label>
            <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Calls a day (max)<input className="fl-input mt-1" type="number" min={10} value={form.daily_calls} onChange={(e) => set('daily_calls', e.target.value)} /></label>
            <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">From (IST)<input className="fl-input mt-1" type="time" value={form.active_from} onChange={(e) => set('active_from', e.target.value)} /></label>
            <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">Until (IST)<input className="fl-input mt-1" type="time" value={form.active_to} onChange={(e) => set('active_to', e.target.value)} /></label>
          </div>
          <div className="text-[12px] text-[rgba(60,60,67,0.6)]">≈ {Math.floor(((parseInt(form.active_to, 10) * 60 + parseInt(form.active_to.slice(3), 10)) - (parseInt(form.active_from, 10) * 60 + parseInt(form.active_from.slice(3), 10))) / Math.max(10, form.sweep_minutes)) * (s?.circles || 10)} calls a day on this schedule.</div>
          <h4 className="mt-1">Shortest runway (ft) the desk accepts</h4>
          <div className="grid grid-cols-3 gap-2">
            {['jet', 'turboprop', 'piston'].map((k) => <label key={k} className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)] capitalize">{k}<input className="fl-input mt-1" type="number" value={form[k]} onChange={(e) => set(k, e.target.value)} /></label>)}
          </div>
          <h4 className="mt-1">Data source</h4>
          <input className="fl-input" value={form.source_url} onChange={(e) => set('source_url', e.target.value)} />
          <input className="fl-input" type="password" autoComplete="off" placeholder={s?.has_key ? 'API key saved (•••• ) — type to replace' : 'API key (optional; adsb.lol gives one to receiver owners)'} value={key} onChange={(e) => setKey(e.target.value)} />
          <div className="text-[11.5px] text-[rgba(60,60,67,0.5)]">Later, the office receiver (or any server with the same /v2 API) can go here without a code change.</div>
          <button type="button" className="fl-btn gold" onClick={save}>Save settings</button>
          {s?.log?.length > 0 && (
            <details className="text-[12.5px]"><summary className="cursor-pointer font-semibold text-[#0A63CE]">Last {s.log.length} checks</summary>
              <div className="mt-2 grid gap-1">{s.log.map((l, i) => <div key={i} className="flex gap-2"><span className="w-28 text-[rgba(60,60,67,0.6)]">{fmt(l.at)}</span><span style={{ color: l.ok ? '#248A3D' : '#B25000' }}>{l.ok ? 'OK' : 'Problem'}</span><span>{l.calls} calls · {l.matched}/{l.seen} · {(l.ms / 1000).toFixed(1)}s</span>{l.error && <span className="text-[#B25000] truncate">{l.error}</span>}</div>)}</div>
            </details>
          )}
        </div>
      )}

      {isAdmin && (
        <div className="fl-card">
          <h4>Who can open Fleet</h4>
          <div className="text-[12.5px] text-[rgba(60,60,67,0.62)] mb-2">Admins always can. “Manage” also lets them change settings, bases and hide aircraft.</div>
          {!people ? <Spinner /> : people.length === 0 ? <div className="text-[13px]">No other staff yet.</div> : people.map((p) => (
            <div key={p.id} className="flex items-center gap-2 py-2" style={{ borderTop: '1px solid var(--line)' }}>
              <div className="flex-1 min-w-0"><div className="font-semibold text-[14px] truncate">{p.name}</div><div className="text-[12px] text-[rgba(60,60,67,0.6)]">{p.department}</div></div>
              <button type="button" className="fl-opt" aria-pressed={p.has_access} onClick={() => grant(p, !p.has_access, false)}>{p.has_access ? 'Can open' : 'No access'}</button>
              {p.has_access && <button type="button" className="fl-opt" aria-pressed={p.can_manage} onClick={() => grant(p, true, !p.can_manage)}>Manage</button>}
            </div>
          ))}
        </div>
      )}

      {canManage && (
        <div className="fl-card">
          <h4>Update the DGCA list</h4>
          <div className="text-[12.5px] text-[rgba(60,60,67,0.7)]">When DGCA publishes a new NSOP list: run <span className="fl-mono">tools/fleet/dgca_list.py</span> on the PDF (or ask Claude Code to), then choose the JSON file it makes. You see the changes before anything is saved.</div>
          <input type="file" accept="application/json,.json" className="mt-3 text-[13px]" onChange={(e) => e.target.files?.[0] && readFile(e.target.files[0])} />
          {preview && (
            <div className="mt-3 grid gap-2 text-[13px]">
              <div><b>{preview.operators}</b> operators · <b>{preview.aircraft}</b> aircraft in the new list</div>
              {[['New aircraft', preview.new_aircraft], ['Left the list', preview.gone_aircraft], ['Changed operator', preview.moved_aircraft], ['New operators', preview.new_operators], ['Operators gone', preview.gone_operators]]
                .filter(([, v]) => v?.length).map(([k, v]) => <details key={k}><summary className="cursor-pointer font-semibold">{k} ({v.length})</summary><div className="mt-1 text-[12.5px] text-[rgba(60,60,67,0.75)]">{v.join(', ')}</div></details>)}
              <label className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)]">List date (as printed on the PDF)<input className="fl-input mt-1" type="date" value={listDate} onChange={(e) => setListDate(e.target.value)} /></label>
              <button type="button" className="fl-btn gold" disabled={!listDate} onClick={apply}>Update the list</button>
            </div>
          )}
        </div>
      )}
      <div className="h-6" />
    </Sheet>
  );
}
