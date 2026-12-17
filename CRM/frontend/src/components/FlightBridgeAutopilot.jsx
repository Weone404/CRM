import { useState, useEffect, useCallback, useRef } from 'react';
import { apiFetch } from '../api';
import { showToast } from '../utils/toast';
import Icon from './icons';
import { countryName } from '../utils/country';
import { confirmDialog } from './ui/dialogs';
import { modalProps } from './ui/overlay';
import { CloseButton } from './ui/QuickActions';
import AppleSelect from './ui/AppleSelect';
import { Switch } from './ui/AppleControls';
import GlassPopover from './ui/GlassPopover';
import LinkTile, { GoLink } from './ui/LinkTile';
import { useRoute, setParams, navigate } from '../utils/route';
import { livePoll } from '../utils/liveGate';

// Email Auto-Pilot and the outreach Pipeline.
// The engine on the Mac Mini does the sending (flightbridge/autosend.py): this screen only stores the owner's choices
// and shows what the engine reports. Every email still passes the compliance gates, the kill switch and DRY_RUN.

async function call(path, opts = {}) {
  const token = localStorage.getItem('token');
  const res = await apiFetch(`/api/flightbridge${path}`, { token, ...opts, headers: { 'Content-Type': 'application/json', ...(opts.headers || {}) } });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.detail || `HTTP ${res.status}`);
  return data;
}

const ago = (iso) => {
  if (!iso) return '';
  const s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} d ago`;
};
const when = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }) : '');
const day = (iso) => (iso ? new Date(iso).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' }) : '');

const TONE = {
  green: { bg: 'rgba(52,199,89,0.12)', fg: '#1E7B34', dot: '#34C759' },
  blue: { bg: 'rgba(0,122,255,0.10)', fg: '#0058C2', dot: '#007AFF' },
  orange: { bg: 'rgba(255,149,0,0.14)', fg: '#A35A00', dot: '#FF9500' },
  red: { bg: 'rgba(255,59,48,0.10)', fg: '#C4261D', dot: '#FF3B30' },
  grey: { bg: 'rgba(118,118,128,0.12)', fg: '#3C3C43', dot: '#8E8E93' },
};

// The Mac Mini's own on-hours (owner's setting 'mac_hours', e.g. Mon-Sat 10:30-17:30 IST). Outside them the Mac being
// offline is expected, not a fault: sending simply resumes when it wakes.
const hm = (t) => { const [h, m] = t.split(':').map(Number); return `${((h + 11) % 12) + 1}:${String(m).padStart(2, '0')} ${h < 12 ? 'AM' : 'PM'}`; };
export function macWindow(cfg) {
  const m = cfg?.mac_hours;
  if (!m?.from || !m?.to) return null;
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: m.tz || 'Asia/Kolkata', weekday: 'short',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date()).map((x) => [x.type, x.value]));
  const day = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(p.weekday) || 7;     // Mon=1 ... Sun=7
  const mins = Number(p.hour) * 60 + Number(p.minute);
  const [fh, fm] = m.from.split(':').map(Number);
  const [th, tm] = m.to.split(':').map(Number);
  const days = m.days || [1, 2, 3, 4, 5];
  const on = days.includes(day) && mins >= fh * 60 + fm && mins < th * 60 + tm;
  const span = days.length === 6 && days[5] === 6 ? 'Mon–Sat' : days.length === 5 ? 'Mon–Fri' : 'its days';
  return { on, label: `${span}, ${hm(m.from)} – ${hm(m.to)} IST` };
}

// Everything that stops Auto-Pilot from sending right now, each with its fix (and a one-tap action where there is one).
// Live facts (kill switch, the Mac's DRY_RUN, a pause) come first; the rest from the Mac's latest pre-flight check.
export function autopilotIssues(d) {
  if (!d) return [];
  const cfg = d.config || {};
  const st = d.state || {};
  const out = [];
  if (st.paused_at && !(cfg.resume_at && cfg.resume_at > st.paused_at)) {
    out.push({ id: 'paused', label: 'Paused for safety', fix: st.pause_reason || 'Check the latest emails, then resume.', action: 'resume' });
  }
  // the cloud sender (GitHub Actions) covers school hours when the Mac is off
  const cloud = d.cloud_ready && d.cloud?.may_send;
  const mw = macWindow(cfg);
  if (!d.engine_online && !cloud && (!mw || mw.on)) out.push({ id: 'offline', label: 'The Mac Mini is not reporting', fix: `Last heard ${when(d.engine?.at) || 'never'}. It should be on now (${mw ? mw.label : 'its usual hours'}): wake it and check it's online.` });
  if (d.engine && d.engine_online && !(d.engine.dry_run === false && d.engine.outbound_enabled)) {
    out.push({ id: 'server', label: 'Sending is switched off on the Mac (DRY_RUN)', fix: 'In ~/FlightBridgeEngine/.env set these two lines, then run install.sh:', code: 'DRY_RUN=false\nOUTBOUND_ENABLED=true' });
  }
  if (d.kill_switch_engaged) out.push({ id: 'kill_switch', label: 'The kill switch is on', fix: 'It blocks every email.', action: 'kill' });
  if (!d.templates?.initial) out.push({ id: 'template_initial', label: 'No first email approved', fix: 'Approve a version in Email templates.', to: ['partnerships', 'templates'] });
  for (const c of st.preflight?.checks || []) {
    if (c.status === 'fail' && !['server', 'kill_switch', 'template_initial'].includes(c.id)) out.push({ id: c.id, label: c.label, fix: c.fix || c.detail, detail: c.detail });
  }
  return out;
}

// What the engine reported, in plain words
function statusLine(d) {
  const cfg = d.config || {};
  const st = d.state || {};
  if (!cfg.enabled) return { tone: 'grey', title: 'Off', text: 'Nothing is sent automatically. Turn it on when the checklist is green.' };
  const issues = autopilotIssues(d);
  if (issues.length) {
    return { tone: 'red', title: `On · not sending: ${issues.length} to fix`, issues,
      text: 'Auto-Pilot starts by itself the moment these are fixed. Nothing has been sent.' };
  }
  const mw = macWindow(cfg);
  if (!d.engine_online && !(d.cloud_ready && d.cloud?.may_send) && mw && !mw.on) {
    return { tone: 'grey', title: 'Mac Mini asleep', text: `Sending resumes by itself when it wakes (${mw.label}). Nothing is lost.` };
  }
  if (!d.engine_online && !(d.cloud_ready && d.cloud?.may_send)) return { tone: 'orange', title: 'Waiting for the Mac Mini', text: `The engine hasn't reported since ${when(d.engine?.at) || 'it was installed'}. Wake the Mac or open it.` };
  if (st.paused_at && !(cfg.resume_at && cfg.resume_at > st.paused_at)) return { tone: 'red', title: 'Paused for safety', text: st.pause_reason, paused: true };
  const detail = st.status_detail || '';
  switch (st.status) {
    case 'blocked': return { tone: 'red', title: 'Not sending yet', text: detail || 'Fix the red items in the checklist.' };
    case 'waiting': return { tone: 'orange', title: 'Waiting', text: detail };
    case 'done_today': return { tone: 'green', title: 'Done for today', text: `${detail}. Continues tomorrow.` };
    case 'gap': return { tone: 'green', title: 'Running', text: `Next email after ${when(st.next_send_at)} (random gap between emails).` };
    case 'waiting_hours': return { tone: 'blue', title: 'Running', text: detail };
    case 'idle': return { tone: 'blue', title: 'Running', text: detail || 'No school is waiting for an email.' };
    case 'drafted': case 'sent': case 'busy': case 'skipped': return { tone: 'green', title: 'Running', text: st.last ? `Last email ${ago(st.last.at)}.` : 'Sending.' };
    case 'off': return { tone: 'blue', title: 'Starting', text: 'The Mac Mini picks this up within a minute.' };
    default: return { tone: 'blue', title: 'Starting', text: 'The Mac Mini picks this up within a minute.' };
  }
}

function Stat({ label, value, sub, children, to, title }) {
  return (
    <LinkTile to={to} title={title} className="glass-subtle rounded-2xl p-3 min-w-0">
      <div className="text-[12px] text-glass-muted">{label}</div>
      <div className="text-xl font-bold text-glass-primary tabular-nums">{value}</div>
      {children}
      {sub && <div className="text-[11px] text-glass-muted mt-0.5">{sub}</div>}
    </LinkTile>
  );
}

const CHECK_ICON = { pass: ['checkCircle', '#34C759'], warn: ['alert', '#FF9500'], fail: ['xCircle', '#FF3B30'] };

function Checklist({ pre, isAdmin, busy, onCheck, onWriteFollowups }) {
  const checks = pre?.checks || [];
  const fails = checks.filter((c) => c.status === 'fail').length;
  return (
    <div className="glass-card p-4 space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <div className="font-semibold text-glass-primary">Pre-flight checklist</div>
          <div className="text-xs text-glass-muted">
            {pre?.at ? `Checked ${ago(pre.at)} by the Mac Mini · ` : 'Not checked yet · '}
            {checks.length ? (fails ? `${fails} to fix before sending` : 'Ready to send') : 'press Check now'}
          </div>
        </div>
        {isAdmin && <button className="glass-btn px-3 py-2 text-sm inline-flex items-center gap-2" disabled={busy} onClick={onCheck}><Icon name="refresh" size={15} />Check now</button>}
      </div>
      {checks.length === 0 && <div className="text-sm text-glass-muted">The engine checks your domain's SPF, DKIM and DMARC records, reverse DNS, spam blocklists, the mailbox login and your templates.</div>}
      <ul className="divide-y" style={{ borderColor: 'rgba(0,0,0,0.06)' }}>
        {checks.map((c) => {
          const [ic, col] = CHECK_ICON[c.status] || CHECK_ICON.warn;
          return (
            <li key={c.id} className="py-2.5 flex gap-3">
              <span style={{ color: col }} className="mt-0.5"><Icon name={ic} size={20} /></span>
              <div className="min-w-0 flex-1">
                <div className="text-sm font-medium text-glass-primary">{c.label}</div>
                <div className="text-[13px] text-glass-secondary break-words">{c.detail}</div>
                {c.fix && <div className="text-[12px] mt-0.5 break-words" style={{ color: c.status === 'fail' ? '#C4261D' : '#A35A00' }}>Fix: {c.fix}</div>}
                {c.id === 'template_followups' && c.status !== 'pass' && isAdmin && (
                  <button className="mt-1.5 text-[13px] inline-flex items-center gap-1.5 font-medium" style={{ color: '#007AFF' }} onClick={onWriteFollowups}>
                    <Icon name="sparkles" size={15} />Write the follow-ups with AI
                  </button>
                )}
              </div>
            </li>
          );
        })}
      </ul>
    </div>
  );
}

function FollowupWriter({ days, onClose, onDone }) {
  const [busy, setBusy] = useState(true);
  const [list, setList] = useState(null);
  const [err, setErr] = useState(null);
  const [saving, setSaving] = useState(false);
  const [page, setPage] = useState(0);
  const pager = useRef(null);
  const run = useCallback(async () => {
    setBusy(true); setErr(null);
    try { setList((await call('/templates/followups', { method: 'POST', body: '{}' })).followups); setPage(0); } catch (e) { setErr(e.message); }
    setBusy(false);
  }, []);
  useEffect(() => { run(); }, [run]);
  const edit = (i, k, v) => setList((l) => l.map((f, j) => (j === i ? { ...f, [k]: v } : f)));
  const go = (i) => { const el = pager.current?.children[i]; el?.scrollIntoView({ behavior: 'smooth', inline: 'center', block: 'nearest' }); };
  const onScroll = () => {
    const el = pager.current;
    if (!el) return;
    const mid = el.scrollLeft + el.clientWidth / 2;
    let best = 0, dist = Infinity;
    [...el.children].forEach((c, i) => { const d = Math.abs(c.offsetLeft + c.clientWidth / 2 - mid); if (d < dist) { dist = d; best = i; } });
    setPage(best);
  };
  const approveAll = async () => {
    setSaving(true);
    try {
      for (const f of list) {
        const r = await call('/templates', { method: 'POST', body: JSON.stringify({ kind: `followup_${f.step}`, subject: f.subject, body: f.body }) });
        if (!r.validation.ok) throw new Error(`Follow-up ${f.step}: ${r.validation.errors.join('; ')}`);
        await call(`/templates/${r.id}/approve`, { method: 'POST' });
      }
      showToast(`${list.length} follow-ups approved`, 'success'); onDone();
    } catch (e) { showToast(e.message, 'error'); } finally { setSaving(false); }
  };
  const bad = (list || []).filter((f) => f.check?.errors?.length).length;
  return (
    <div className="fixed inset-0 glass-overlay flex items-center justify-center p-4 z-50" {...modalProps(onClose, { guard: true })}>
      <div className="apple-card max-w-3xl w-full p-5 sm:p-6 max-h-[92vh] overflow-y-auto animate-glass-in">
        <div className="flex justify-between items-start gap-3">
          <div className="min-w-0">
            <div className="text-[12px] font-semibold uppercase tracking-wide" style={{ color: '#007AFF' }}>Follow-up sequence</div>
            <h2 className="text-[22px] font-bold text-glass-primary leading-tight mt-0.5">Written for your first email</h2>
            <p className="text-sm text-glass-secondary mt-1">Each one goes only if the school hasn't replied. Swipe to read and edit.</p>
          </div>
          <CloseButton onClick={onClose} />
        </div>

        {/* the sequence as a timeline; tap a step to jump to it */}
        <div className="flex items-center gap-1.5 overflow-x-auto mt-4 pb-1" role="tablist" aria-label="Follow-ups">
          <span className="shrink-0 px-3 py-1.5 rounded-full text-[12px] font-medium" style={{ background: 'rgba(118,118,128,0.12)' }}>First email · day 0</span>
          {days.map((d, i) => (
            <span key={d} className="contents">
              <span className="shrink-0 w-4 h-px" style={{ background: 'rgba(60,60,67,0.25)' }} />
              <button type="button" role="tab" aria-selected={page === i} onClick={() => go(i)}
                className="shrink-0 px-3 py-1.5 rounded-full text-[12px] font-semibold transition"
                style={page === i ? { background: '#007AFF', color: '#fff' } : { background: 'rgba(0,122,255,0.10)', color: '#0058C2' }}>
                Follow-up {i + 1} · day {d}
              </button>
            </span>
          ))}
        </div>

        {busy && (
          <div className="py-14 grid place-items-center gap-3 text-glass-muted text-sm">
            <span className="w-8 h-8 rounded-full border-[3px] border-blue-500/25 border-t-blue-500 animate-spin" aria-hidden="true" />
            Writing {days.length} follow-ups…
          </div>
        )}
        {err && <div className="mt-4 p-3 rounded-2xl text-sm" style={{ background: TONE.red.bg, color: TONE.red.fg }}>{err} <button className="underline ml-1" onClick={run}>Try again</button></div>}
        {list && !busy && (
          <>
            <div ref={pager} className="apple-pager mt-4 -mx-1" onScroll={onScroll}>
              {list.map((f, i) => (
                <section key={f.step} className="apple-card p-4 space-y-3" aria-label={`Follow-up ${f.step}`}>
                  <div className="flex items-center justify-between gap-2">
                    <div className="flex items-center gap-2">
                      <span className="w-7 h-7 rounded-full grid place-items-center text-[13px] font-bold text-white" style={{ background: '#007AFF' }}>{f.step}</span>
                      <div className="leading-tight">
                        <div className="text-sm font-semibold text-glass-primary">Day {f.day}</div>
                        <div className="text-[11px] text-glass-muted">if no reply yet</div>
                      </div>
                    </div>
                    {f.check?.errors?.length
                      ? <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold" style={{ background: TONE.red.bg, color: TONE.red.fg }}>{f.check.errors.length} to fix</span>
                      : <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold inline-flex items-center gap-1" style={{ background: TONE.green.bg, color: TONE.green.fg }}><Icon name="check" size={12} />Checks passed</span>}
                  </div>
                  <label className="block">
                    <span className="text-[11px] font-semibold uppercase tracking-wide text-glass-muted">Subject</span>
                    <input className="glass-input w-full px-3 py-2 mt-1 text-[15px] rounded-xl" value={f.subject} maxLength={150} onChange={(e) => edit(i, 'subject', e.target.value)} />
                  </label>
                  <label className="block">
                    <span className="text-[11px] font-semibold uppercase tracking-wide text-glass-muted">Email</span>
                    <textarea className="glass-input w-full px-3 py-2.5 mt-1 text-[15px] leading-relaxed rounded-xl" rows={9} value={f.body} onChange={(e) => edit(i, 'body', e.target.value)} />
                  </label>
                  <div className="text-[11px] text-glass-muted">{f.body.split(/\s+/).filter(Boolean).length} words · placeholders like {'{{school_name}}'} are filled for each school</div>
                  {f.check?.errors?.length > 0 && <ul className="text-[12px] list-disc pl-5" style={{ color: '#C4261D' }}>{f.check.errors.map((x) => <li key={x}>{x}</li>)}</ul>}
                </section>
              ))}
            </div>
            <div className="apple-dots mt-1" role="tablist" aria-label="Pages">
              {list.map((f, i) => <button key={f.step} type="button" aria-label={`Follow-up ${f.step}`} aria-current={page === i} onClick={() => go(i)} />)}
            </div>
            <div className="flex flex-wrap items-center gap-2 justify-between pt-4">
              <span className="text-[12px] text-glass-muted">{bad ? `${bad} need a fix before approving` : 'All checks passed'}</span>
              <div className="flex gap-2">
                <button className="px-4 py-2.5 rounded-full text-sm font-medium" style={{ background: 'rgba(118,118,128,0.12)' }} onClick={run} disabled={saving}>Write again</button>
                <button className="px-5 py-2.5 rounded-full text-sm font-semibold text-white" style={{ background: '#34C759', boxShadow: '0 6px 16px rgba(52,199,89,0.35)' }}
                  onClick={approveAll} disabled={saving}>{saving ? 'Approving…' : `Approve all ${list.length}`}</button>
              </div>
            </div>
          </>
        )}
      </div>
    </div>
  );
}

// ----------------------------------------------------------------------------- email wording: versions + preview
const KIND_NAME = (k) => (k === 'initial' ? 'First email' : `Follow-up ${k.split('_')[1]}`);
const SAMPLE = { school_name: 'Lone Star Aviation', city: 'Austin', state: 'Texas', country: 'the United States', credential: 'FAA Part 141 certification' };
const fill = (t) => (t || '').replace(/\{\{\s*([a-z_]+)\s*\}\}/g, (m, k) => SAMPLE[k] ?? m);

// One drop list per email: every saved version, the one in use ticked. Choosing another switches every email that
// hasn't gone out yet (Auto-Pilot always uses the version approved at the moment it sends).
function VersionPicker({ kind, templates, isAdmin, onChanged, onPreview }) {
  const list = templates.filter((t) => t.kind === kind).sort((a, b) => b.version - a.version);
  const cur = list.find((t) => t.status === 'approved');
  if (!list.length) return <span className="text-[12px] text-glass-muted">No wording yet</span>;
  const pick = async (e) => {
    const t = list.find((x) => String(x.id) === e.target.value);
    if (!t || t.status === 'approved') return;
    if (!(await confirmDialog(`Use version ${t.version} for the ${KIND_NAME(kind).toLowerCase()}?`, {
      message: 'Every email that hasn\'t gone out yet will use this wording.', confirmText: `Use v${t.version}` }))) return;
    try { await call(`/templates/${t.id}/approve`, { method: 'POST' }); showToast(`${KIND_NAME(kind)}: version ${t.version} in use`, 'success'); onChanged(); }
    catch (err) { showToast(err.message, 'error'); }
  };
  return (
    <span className="inline-flex items-center gap-1.5 shrink-0">
      <AppleSelect variant="capsule" menuWidth={280} value={cur ? String(cur.id) : ''} placeholder="Choose" disabled={!isAdmin}
        aria-label={`${KIND_NAME(kind)} version`} onChange={pick} display={(o) => (o ? `v${list.find((t) => String(t.id) === o.value)?.version}` : 'Choose')}>
        {list.map((t) => (
          <option key={t.id} value={String(t.id)} disabled={t.status !== 'approved' && t.validation && t.validation.ok === false}
            data-hint={`${t.status === 'approved' ? 'In use · ' : t.validation?.ok === false ? 'Needs fixes · ' : ''}${t.subject}`}>
            {`Version ${t.version}`}
          </option>
        ))}
      </AppleSelect>
      <button type="button" className="glass-capsule" style={{ padding: '6px 10px' }} aria-label={`Preview the ${KIND_NAME(kind).toLowerCase()}`}
        title="Preview" disabled={!cur} onClick={() => onPreview(cur)}>
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z" /><circle cx="12" cy="12" r="3" /></svg>
      </button>
    </span>
  );
}

const PENCIL = <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M12 20h9" /><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z" /></svg>;
const BIN = <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M3 6h18" /><path d="M8 6V4h8v2" /><path d="M19 6l-1 14H6L5 6" /></svg>;
export const EditIcon = () => PENCIL;
export const DeleteIcon = () => BIN;

// Delete one saved version (asks first). The version in use stops being used: Auto-Pilot then waits for another.
export async function deleteTemplate(t, onDone) {
  const inUse = t.status === 'approved';
  const ok = await confirmDialog(`Delete version ${t.version} of the ${KIND_NAME(t.kind).toLowerCase()}?`, {
    message: inUse ? 'This version is in use. Until you choose another, Auto-Pilot won\'t send this email.' : 'This can\'t be undone.',
    confirmText: 'Delete', danger: true });
  if (!ok) return;
  try { await call(`/templates/${t.id}`, { method: 'DELETE' }); showToast(`Version ${t.version} deleted`, 'success'); onDone?.(); }
  catch (e) { showToast(e.message, 'error'); }
}

// Edit a saved version. Saving makes a new version, so the history stays; "Save and use" also puts it in use, and every
// email that hasn't gone out yet takes the new wording.
export function TemplateEditor({ t, onClose, onSaved }) {
  const [subject, setSubject] = useState(t.subject);
  const [body, setBody] = useState(t.body);
  const [errs, setErrs] = useState(null);
  const [busy, setBusy] = useState(false);
  const changed = subject.trim() !== t.subject.trim() || body.trim() !== t.body.trim();
  const save = async (use) => {
    setBusy(true); setErrs(null);
    try {
      const r = await call('/templates', { method: 'POST', body: JSON.stringify({ kind: t.kind, subject, body }) });
      if (!r.validation.ok) {
        setErrs(r.validation.errors);
        showToast(`Saved as version ${r.version}, but it needs a fix before it can be used`, 'warning');
        onSaved?.(); return;
      }
      if (use) await call(`/templates/${r.id}/approve`, { method: 'POST' });
      showToast(use ? `${KIND_NAME(t.kind)}: version ${r.version} saved and in use` : `Saved as version ${r.version}`, 'success');
      onSaved?.(); onClose();
    } catch (e) { setErrs([e.message]); } finally { setBusy(false); }
  };
  const words = body.split(/\s+/).filter(Boolean).length;
  return (
    <div className="fixed inset-0 glass-overlay flex items-center justify-center p-4 z-50" {...modalProps(onClose, { guard: true })}>
      <div className="apple-card max-w-2xl w-full max-h-[92vh] overflow-y-auto">
        <div className="sticky top-0 z-10 px-5 pt-4 pb-3" style={{ background: 'rgba(255,255,255,0.82)', WebkitBackdropFilter: 'blur(20px)', backdropFilter: 'blur(20px)', borderBottom: '0.5px solid var(--hairline)' }}>
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0">
              <div className="text-[12px] font-semibold uppercase tracking-wide" style={{ color: '#007AFF' }}>{KIND_NAME(t.kind)} · editing version {t.version}</div>
              <h2 className="text-[19px] font-bold text-glass-primary leading-snug mt-0.5">Modify wording</h2>
            </div>
            <CloseButton onClick={onClose} />
          </div>
        </div>
        <div className="px-5 py-4 space-y-3" style={{ background: 'rgba(255,255,255,0.92)' }}>
          <label className="block">
            <span className="text-[11px] font-semibold uppercase tracking-wide text-glass-muted">Subject</span>
            <input className="glass-input w-full px-3 py-2 mt-1 text-[15px] rounded-xl" value={subject} maxLength={150} onChange={(e) => setSubject(e.target.value)} />
          </label>
          <label className="block">
            <span className="text-[11px] font-semibold uppercase tracking-wide text-glass-muted">Email</span>
            <textarea className="glass-input w-full px-3 py-2.5 mt-1 text-[15px] leading-relaxed rounded-xl" rows={16} value={body} onChange={(e) => setBody(e.target.value)} />
          </label>
          <div className="text-[11px] text-glass-muted">{words} words · placeholders like {'{{school_name}}'} are filled for each school · the legal footer is added automatically</div>
          {errs?.length > 0 && <ul className="text-[12px] list-disc pl-5" style={{ color: '#C4261D' }}>{errs.map((x) => <li key={x}>{x}</li>)}</ul>}
          <div className="flex flex-wrap items-center gap-2 justify-end pt-1">
            <button className="px-4 py-2.5 rounded-full text-sm font-medium" style={{ background: 'rgba(118,118,128,0.12)' }}
              onClick={() => save(false)} disabled={busy || !changed}>Save as new version</button>
            <button className="px-5 py-2.5 rounded-full text-sm font-semibold text-white" style={{ background: '#34C759', boxShadow: '0 6px 16px rgba(52,199,89,0.35)', opacity: busy || !changed ? 0.5 : 1 }}
              onClick={() => save(true)} disabled={busy || !changed}>{busy ? 'Saving…' : 'Save and use'}</button>
          </div>
        </div>
      </div>
    </div>
  );
}

// How the email reads in a school's inbox (an example school fills the placeholders)
function EmailPreview({ t, from, onClose, onModify }) {
  return (
    <div className="fixed inset-0 glass-overlay flex items-center justify-center p-4 z-50" {...modalProps(onClose)}>
      <div className="apple-card max-w-2xl w-full max-h-[90vh] overflow-y-auto">
        <div className="sticky top-0 z-10 px-5 pt-4 pb-3" style={{ background: 'rgba(255,255,255,0.82)', WebkitBackdropFilter: 'blur(20px)', backdropFilter: 'blur(20px)', borderBottom: '0.5px solid var(--hairline)' }}>
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0">
              <div className="text-[12px] font-semibold uppercase tracking-wide" style={{ color: '#007AFF' }}>{KIND_NAME(t.kind)} · version {t.version}</div>
              <h2 className="text-[19px] font-bold text-glass-primary leading-snug mt-0.5">{fill(t.subject)}</h2>
            </div>
            <div className="flex items-center gap-2 shrink-0">
              {onModify && <button type="button" className="px-3.5 py-1.5 rounded-full text-[13px] font-semibold inline-flex items-center gap-1.5"
                style={{ background: 'rgba(0,122,255,0.12)', color: '#007AFF' }} onClick={() => onModify(t)}>{PENCIL}Modify</button>}
              <CloseButton onClick={onClose} />
            </div>
          </div>
          <div className="mt-2 grid grid-cols-[44px_1fr] gap-y-0.5 text-[13px]">
            <span className="text-glass-muted">From</span><span className="text-glass-primary truncate">We One Aviation &lt;{from || 'your sending mailbox'}&gt;</span>
            <span className="text-glass-muted">To</span><span className="text-glass-primary truncate">{SAMPLE.school_name} (example school)</span>
          </div>
        </div>
        <div className="px-5 py-4 text-[15px] leading-relaxed text-glass-primary whitespace-pre-wrap break-words" style={{ background: 'rgba(255,255,255,0.92)' }}>{fill(t.body)}</div>
        <div className="px-5 py-3 text-[12px] text-glass-muted" style={{ background: 'rgba(255,255,255,0.92)' }}>The legal footer, the unsubscribe line and a reference number are added below automatically.</div>
      </div>
    </div>
  );
}

export function AutoPilot({ isAdmin }) {
  const [d, setD] = useState(null);
  const [busy, setBusy] = useState(false);
  const [form, setForm] = useState(null);
  const [writer, setWriter] = useState(false);
  const [fuOpen, setFuOpen] = useState(false);
  const [templates, setTemplates] = useState([]);
  const [preview, setPreview] = useState(null);
  const [editing, setEditing] = useState(null);
  const fuBtn = useRef(null);
  const dirty = useRef(false);

  const loaded = useRef(false);
  const seen = useRef([]);
  const load = useCallback(async (quiet) => {
    try {
      const [x, tpls] = await Promise.all([call('/send-autopilot'), call('/templates').catch(() => null)]);
      if (tpls) setTemplates(tpls);
      // something new went wrong while Auto-Pilot is on: say so at once (the status card lists the fix)
      const ids = x.config?.enabled ? autopilotIssues(x).map((it) => it.id) : [];
      if (loaded.current) {
        const fresh = ids.filter((i) => !seen.current.includes(i));
        if (fresh.length) {
          const it = autopilotIssues(x).find((v) => v.id === fresh[0]);
          showToast(`Auto-Pilot stopped: ${it.label}`, 'error');
        }
      }
      seen.current = ids;
      loaded.current = true;
      setD(x);
      if (!dirty.current) {
        setForm({ daily_limit: x.config.daily_limit ?? 40, warmup: x.config.warmup !== false,
          followups: (x.followup_days || []).length, days: [...(x.followup_days || [])] });
      }
    } catch (e) { if (!quiet || !loaded.current) showToast(e.message, 'error'); }    // background refresh stays quiet
  }, []);
  useEffect(() => { load(); return livePoll(() => load(true), 30000); }, [load]);

  const save = async (patch, ok) => {
    setBusy(true);
    try { await call('/send-autopilot', { method: 'POST', body: JSON.stringify(patch) }); if (ok) showToast(ok, 'success'); dirty.current = false; await load(); }
    catch (e) { showToast(e.message, 'error'); } finally { setBusy(false); }
  };

  if (!d || !form) return <div className="glass-card p-6 text-glass-muted text-sm">Loading Auto-Pilot…</div>;
  const cfg = d.config || {};
  const st = d.state || {};
  const line = statusLine(d);
  const tone = TONE[line.tone];
  const today = st.today && st.today.date === new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' }) ? st.today : null;
  const limit = today?.limit ?? (cfg.warmup !== false ? Math.min(10, cfg.daily_limit || 40) : cfg.daily_limit || 40);
  const sent = today?.sent ?? 0;
  const mailboxes = d.mailboxes || [];
  const sel = mailboxes.find((m) => m.selected);

  const toggle = async (on) => {
    if (on) {
      const issues = autopilotIssues(d);
      const yes = await confirmDialog(issues.length ? `Turn on? ${issues.length} thing${issues.length > 1 ? 's' : ''} to fix first` : 'Turn on Email Auto-Pilot?', {
        message: issues.length
          ? `Nothing will be sent until these are fixed: ${issues.map((it, i) => `${i + 1}) ${it.label}`).join('  ')}. Auto-Pilot then starts by itself.`
          : `It will email Eligible schools by itself with your approved templates from ${sel?.address || 'the chosen mailbox'}, up to ${limit} today${cfg.warmup !== false ? ' (warm-up)' : ''}, on school weekdays, timed to reach each school between midnight and noon its local time, so it's waiting when they start work. You can turn it off any time.`,
        confirmText: issues.length ? 'Turn on and wait' : 'Turn on' });
      if (!yes) return;
    }
    save({ enabled: on }, on ? 'Auto-Pilot is on' : 'Auto-Pilot is off');
  };
  const releaseKill = async () => {
    if (!(await confirmDialog('Release the kill switch?', { message: 'Emails can then go out once the Mac also allows sending and Auto-Pilot is on.', confirmText: 'Release', danger: true }))) return;
    try { await call('/kill-switch', { method: 'POST', body: JSON.stringify({ engaged: false }) }); showToast('Kill switch released', 'success'); load(); }
    catch (e) { showToast(e.message, 'error'); }
  };
  const setDays = (n) => {
    dirty.current = true;
    const base = [4, 9, 16, 25, 40];
    setForm((f) => {
      const days = [];
      for (let i = 0; i < n; i++) days.push(Math.max(f.days[i] ?? base[i], i ? days[i - 1] + 1 : 2));
      return { ...f, followups: n, days };
    });
  };
  const daysOk = form.days.every((v, i) => Number.isInteger(v) && v >= 2 && v <= 90 && (i === 0 || v > form.days[i - 1]));
  const changed = form.daily_limit !== (cfg.daily_limit ?? 40) || form.warmup !== (cfg.warmup !== false)
    || JSON.stringify(form.days) !== JSON.stringify(d.followup_days || []);

  return (
    <div className="space-y-4">
      {/* status + switch */}
      <div className="glass-card p-4 sm:p-5 space-y-4">
        <div className="flex items-start gap-4">
          <div className="w-12 h-12 rounded-2xl grid place-items-center shrink-0" style={{ background: tone.bg, color: tone.dot }}><Icon name="rocket" size={24} /></div>
          <div className="min-w-0 flex-1">
            <h3 className="text-lg font-bold text-glass-primary leading-tight">Email Auto-Pilot</h3>
            <div className="mt-1 inline-flex items-center gap-2 px-2.5 py-1 rounded-full text-[13px] font-medium" style={{ background: tone.bg, color: tone.fg }}>
              <span className="w-2 h-2 rounded-full" style={{ background: tone.dot }} />{line.title}
            </div>
            {line.text && <p className="text-sm text-glass-secondary mt-1.5 break-words">{line.text}</p>}
            {line.paused && isAdmin && (
              <button className="glass-btn px-3 py-1.5 text-sm mt-2 inline-flex items-center gap-1.5" disabled={busy} onClick={() => save({ resume: true }, 'Resumed')}><Icon name="play" size={14} />Resume</button>
            )}
            {line.issues && (
              <ol className="mt-3 liquid-well divide-y fb-fade" style={{ borderColor: 'var(--hairline)' }} aria-label="What to fix">
                {line.issues.map((it, i) => (
                  <li key={it.id} className="flex gap-3 px-3.5 py-3">
                    <span className="w-6 h-6 rounded-full grid place-items-center text-[12px] font-bold text-white shrink-0 mt-0.5" style={{ background: '#FF3B30' }}>{i + 1}</span>
                    <div className="min-w-0 flex-1">
                      <div className="text-[14px] font-semibold text-glass-primary">{it.label}</div>
                      <div className="text-[13px] text-glass-secondary break-words">{it.fix}</div>
                      {it.code && (
                        <div className="mt-1.5 flex items-start gap-2">
                          <pre className="text-[12px] px-3 py-2 rounded-xl overflow-x-auto flex-1" style={{ background: 'rgba(0,0,0,0.06)' }}>{it.code}</pre>
                          <button type="button" className="glass-capsule" style={{ padding: '6px 12px' }}
                            onClick={() => navigator.clipboard?.writeText(it.code).then(() => showToast('Copied', 'success'), () => showToast('Could not copy', 'error'))}>Copy</button>
                        </div>
                      )}
                    </div>
                    {isAdmin && it.action === 'kill' && <button type="button" className="glass-capsule glass-capsule-blue shrink-0 self-center" disabled={busy} onClick={releaseKill}>Release</button>}
                    {it.to && <LinkTile to={it.to} chevron={false} className="glass-capsule glass-capsule-blue shrink-0 self-center">Open</LinkTile>}
                    {isAdmin && it.action === 'resume' && <button type="button" className="glass-capsule glass-capsule-blue shrink-0 self-center" disabled={busy} onClick={() => save({ resume: true }, 'Resumed')}>Resume</button>}
                  </li>
                ))}
              </ol>
            )}
          </div>
          <Switch on={!!cfg.enabled} disabled={!isAdmin || busy} onChange={toggle} label="Email Auto-Pilot" />
        </div>
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
          <Stat label="Sent today" to={['partnerships', 'pipeline', { stage: 'sent' }]} title="Open Pipeline > Sent" value={`${sent} / ${limit}`} sub={today?.warmup_week ? `Warm-up week ${today.warmup_week}` : (cfg.warmup !== false ? 'Warm-up' : 'Fixed pace')}>
            <div className="h-1.5 rounded-full mt-1.5 overflow-hidden" style={{ background: 'rgba(120,120,128,0.18)' }}>
              <div className="h-full rounded-full" style={{ width: `${Math.min(100, (sent / Math.max(limit, 1)) * 100)}%`, background: '#34C759' }} />
            </div>
          </Stat>
          <Stat label="Ready to send" to={['partnerships', 'pipeline', { stage: 'queued' }]} title="Open Pipeline > Queued" value={d.ready} sub={`${d.eligible_with_email} Eligible schools have an email`} />
          <Stat label="Follow-ups due" to={['partnerships', 'pipeline', { stage: 'followup' }]} title="Open Pipeline > Follow-up" value={d.followups_waiting} sub="Sent when the school hasn't replied" />
          <Stat label="Sent so far" to={['partnerships', 'outbound', { show: 'sent' }]} title="Open every email sent" value={d.sent_total} sub={d.enabled_by && cfg.enabled ? `On since ${day(cfg.since)} · ${d.enabled_by}` : ' '} />
        </div>
        <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[12px] text-glass-muted">
          <span className="inline-flex items-center gap-1.5"><span className="w-2 h-2 rounded-full" style={{ background: d.engine_online ? '#34C759' : '#FF9500' }} />Mac Mini {d.engine_online ? 'online' : 'offline'}{d.engine?.at ? ` · ${ago(d.engine.at)}` : ''}</span>
          {d.cloud_ready && <span className="inline-flex items-center gap-1.5"><span className="w-2 h-2 rounded-full" style={{ background: d.cloud_online ? '#34C759' : '#007AFF' }} />Cloud sender: {d.cloud_online ? (d.engine_online ? 'standing by' : 'sending') : 'ready'}{d.cloud?.at ? ` · ${ago(d.cloud.at)}` : ''}</span>}
          {macWindow(cfg) && <span>Mac on: {macWindow(cfg).label}</span>}
          <span>Server sending: {d.engine?.dry_run === false && d.engine?.outbound_enabled ? 'on' : 'off (DRY_RUN)'}</span>
          <span>Kill switch: {d.kill_switch_engaged ? 'on' : 'released'}</span>
        </div>
      </div>

      {/* settings */}
      <div className="glass-card p-4 sm:p-5 space-y-5">
        <div className="text-[13px] font-semibold uppercase tracking-wide text-glass-muted">Settings</div>

        <section>
          <div className="text-sm font-semibold text-glass-primary mb-1.5">Send emails from</div>
          <AppleSelect className="w-full" value={sel?.id || ''} disabled={!isAdmin || busy} aria-label="Send emails from"
            onChange={(e) => save({ send_from: e.target.value }, 'Sending mailbox changed')}>
            {mailboxes.map((m) => (
              <option key={m.id} value={m.id} disabled={!m.connected && !m.selected}
                data-hint={`${m.provider}${m.connected ? ' · connected' : ' · not connected yet'}`}>{m.address}</option>
            ))}
          </AppleSelect>
          <p className="text-[12px] text-glass-muted mt-1.5">Only connected mailboxes can be chosen. Connect another in Settings › Email.</p>
        </section>

        <section>
          <div className="text-sm font-semibold text-glass-primary mb-1.5">Email wording</div>
          <div className="apple-group">
            <div className="apple-row">
              <span className="w-8 h-8 rounded-lg grid place-items-center text-white shrink-0" style={{ background: '#007AFF' }}><Icon name="mail" size={15} /></span>
              <div className="min-w-0 flex-1">
                <div className="text-[15px] text-glass-primary">First email</div>
                <div className="text-[12px] text-glass-muted truncate">{templates.find((t) => t.kind === 'initial' && t.status === 'approved')?.subject || 'Not approved yet: Email templates'}</div>
              </div>
              <VersionPicker kind="initial" templates={templates} isAdmin={isAdmin} onChanged={() => load()} onPreview={setPreview} />
            </div>
          </div>
        </section>

        <section>
          <div className="text-sm font-semibold text-glass-primary mb-1.5">Daily pace</div>
          <div className="apple-group">
            <div className="apple-row">
              <span className="w-8 h-8 rounded-lg grid place-items-center text-white shrink-0" style={{ background: '#34C759' }}><Icon name="chart" size={16} /></span>
              <div className="min-w-0 flex-1">
                <div className="text-[15px] text-glass-primary">Warm-up</div>
                <div className="text-[12px] text-glass-muted">Safest for a domain new to outreach</div>
              </div>
              <Switch size="sm" on={form.warmup} disabled={!isAdmin} label="Warm-up"
                onChange={(v) => { dirty.current = true; setForm({ ...form, warmup: v }); }} />
            </div>
            <div className="apple-row">
              <span className="w-8 h-8 rounded-lg grid place-items-center text-white shrink-0" style={{ background: '#007AFF' }}><Icon name="send" size={15} /></span>
              <div className="min-w-0 flex-1">
                <div className="text-[15px] text-glass-primary">{form.warmup ? 'Up to' : 'Every day'}</div>
                <div className="text-[12px] text-glass-muted">emails a day</div>
              </div>
              <AppleSelect variant="capsule" menuWidth={150} value={form.daily_limit} disabled={!isAdmin} aria-label="Emails a day"
                onChange={(e) => { dirty.current = true; setForm({ ...form, daily_limit: Number(e.target.value) }); }}>
                {[...new Set([5, 10, 15, 20, 25, 30, 40, 50, 60, 75, 100, form.daily_limit])].sort((x, y) => x - y)
                  .map((n) => <option key={n} value={n} data-hint={form.warmup && n > 10 ? `reached in week ${Math.ceil(n / 10)}` : undefined}>{String(n)}</option>)}
              </AppleSelect>
            </div>
          </div>
          <p className="text-[12px] text-glass-muted mt-1.5 px-1">
            {form.warmup ? `Week 1: ${Math.min(10, form.daily_limit)} a day, then +10 each week until ${form.daily_limit}.` : `${form.daily_limit} a day from the start.`}
            {' '}Weekdays only, in each school's 9 am – 5 pm, with random 4–11 minute gaps.
          </p>
        </section>

        <section>
          <div className="text-sm font-semibold text-glass-primary mb-1.5">Follow-ups</div>
          <div className="apple-group">
            <div className="apple-row">
              <span className="w-8 h-8 rounded-lg grid place-items-center text-white shrink-0" style={{ background: '#FF9500' }}><Icon name="refresh" size={15} /></span>
              <div className="min-w-0 flex-1">
                <div className="text-[15px] text-glass-primary">When there's no reply</div>
                <div className="text-[12px] text-glass-muted">Stops the moment the school replies</div>
              </div>
              <AppleSelect variant="capsule" menuWidth={170} value={form.followups} disabled={!isAdmin} aria-label="Number of follow-ups"
                display={(o) => <span className="text-[17px] font-semibold tabular-nums">{o?.value ?? form.followups}</span>}
                onChange={(e) => setDays(Number(e.target.value))}>
                {[0, 1, 2, 3, 4, 5].map((n) => (
                  <option key={n} value={n} data-hint={n === 0 ? 'First email only' : n > 3 ? 'More can feel pushy' : n === 3 ? 'Recommended' : undefined}>
                    {String(n)}
                  </option>
                ))}
              </AppleSelect>
            </div>
            {form.followups > 0 && (
              <div className="apple-row">
                <span className="w-8 h-8 rounded-lg grid place-items-center text-white shrink-0" style={{ background: '#5856D6' }}><Icon name="calendar" size={15} /></span>
                <div className="min-w-0 flex-1">
                  <div className="text-[15px] text-glass-primary">Schedule</div>
                  <div className="text-[12px] text-glass-muted truncate">
                    Wording {form.days.filter((_, i) => d.templates?.[`followup_${i + 1}`]).length} of {form.followups} approved
                  </div>
                </div>
                <button ref={fuBtn} type="button" className="glass-capsule" aria-haspopup="dialog" aria-expanded={fuOpen}
                  aria-label="Follow-up schedule" onClick={() => setFuOpen((o) => !o)}>
                  <span className="tabular-nums">Day {form.days.join(' · ')}</span>
                  <svg width="10" height="14" viewBox="0 0 12 16" aria-hidden="true" className="opacity-60"><path d="M3 6l3-3 3 3M3 10l3 3 3-3" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" /></svg>
                </button>
              </div>
            )}
          </div>
          <GlassPopover anchor={fuBtn} open={fuOpen && form.followups > 0} onClose={() => setFuOpen(false)} label="Follow-up schedule" width={380}>
            {(close) => (
              <div className="p-4 space-y-3">
                <div className="flex items-center justify-between">
                  <div>
                    <div className="text-[17px] font-semibold text-glass-primary">Schedule</div>
                    <div className="text-[12px] text-glass-muted">Days after the first email</div>
                  </div>
                  <button type="button" className="glass-capsule glass-capsule-blue" onClick={close}>Done</button>
                </div>
                <ol className="liquid-well divide-y" style={{ borderColor: 'var(--hairline)' }}>
                  <li className="flex items-center gap-3 px-3.5 py-2.5">
                    <span className="w-7 h-7 rounded-full grid place-items-center text-white shrink-0" style={{ background: '#8E8E93' }}><Icon name="mail" size={13} /></span>
                    <div className="flex-1 min-w-0"><div className="text-[14px] text-glass-primary">First email</div>
                      <div className="text-[11px] text-glass-muted">{d.templates?.initial ? 'Wording approved' : 'Wording not approved yet'}</div></div>
                    <span className="text-[13px] text-glass-muted tabular-nums pr-1">Day 0</span>
                  </li>
                  {form.days.map((v, i) => {
                    const ready = d.templates?.[`followup_${i + 1}`];
                    const lo = i ? form.days[i - 1] + 1 : 2;
                    const hi = i < form.days.length - 1 ? form.days[i + 1] - 1 : 90;
                    const choices = [...new Set([2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 16, 18, 21, 25, 28, 30, 35, 40, 45, 60, 90, v])]
                      .filter((n) => n >= lo && n <= hi).sort((x, y) => x - y);
                    return (
                      <li key={i} className="flex items-center gap-3 px-3.5 py-2.5 fb-fade">
                        <span className="w-7 h-7 rounded-full grid place-items-center text-[12px] font-bold text-white shrink-0" style={{ background: '#007AFF' }}>{i + 1}</span>
                        <div className="flex-1 min-w-0">
                          <div className="text-[14px] text-glass-primary">Follow-up {i + 1}</div>
                          <div className="text-[11px]" style={{ color: ready ? '#1E7B34' : '#A35A00' }}>{ready ? 'Wording approved' : 'Wording not approved yet'}</div>
                        </div>
                        {templates.some((t) => t.kind === `followup_${i + 1}`) && (
                          <VersionPicker kind={`followup_${i + 1}`} templates={templates} isAdmin={isAdmin} onChanged={() => load()} onPreview={setPreview} />
                        )}
                        <AppleSelect variant="capsule" menuWidth={190} value={v} disabled={!isAdmin} aria-label={`Follow-up ${i + 1} day`}
                          display={(o) => `Day ${o?.value ?? v}`}
                          onChange={(e) => { dirty.current = true; const days = [...form.days]; days[i] = Number(e.target.value); setForm({ ...form, days }); }}>
                          {choices.map((n) => <option key={n} value={n} data-hint={`${n - (i ? form.days[i - 1] : 0)} day${n - (i ? form.days[i - 1] : 0) === 1 ? '' : 's'} after the ${i ? 'last one' : 'first email'}`}>{String(n)}</option>)}
                        </AppleSelect>
                      </li>
                    );
                  })}
                </ol>
                {isAdmin && form.days.some((_, i) => !d.templates?.[`followup_${i + 1}`]) && (
                  <button className="w-full glass-capsule justify-center gap-1.5" style={{ color: '#007AFF' }} onClick={() => { close(); setWriter(true); }}>
                    <Icon name="sparkles" size={15} />Write the follow-up wording with AI
                  </button>
                )}
              </div>
            )}
          </GlassPopover>
        </section>

        {isAdmin && (
          <div className="flex justify-end gap-2 pt-1">
            {changed && <button className="px-4 py-2.5 rounded-full text-sm font-medium" style={{ background: 'rgba(118,118,128,0.12)' }} onClick={() => { dirty.current = false; load(); }}>Undo</button>}
            <button className="px-5 py-2.5 rounded-full text-sm font-semibold text-white transition disabled:opacity-40" style={{ background: '#007AFF' }}
              disabled={!changed || !daysOk || busy}
              onClick={() => save({ daily_limit: form.daily_limit, warmup: form.warmup, followup_days: form.days }, 'Settings saved')}>Save settings</button>
          </div>
        )}
      </div>

      <Checklist pre={st.preflight} isAdmin={isAdmin} busy={busy} onCheck={() => save({ check_now: true }, 'The Mac Mini will check within a minute')}
        onWriteFollowups={() => setWriter(true)} />

      {(d.recent || []).length > 0 && (
        <div className="glass-card p-4">
          <div className="font-semibold text-glass-primary mb-2">Latest Auto-Pilot emails</div>
          <ul className="divide-y" style={{ borderColor: 'rgba(0,0,0,0.06)' }}>
            {d.recent.map((r) => (
              <li key={r.id} className="py-2 flex items-center gap-3 text-sm">
                <span style={{ color: r.status === 'sent' ? '#34C759' : r.status === 'failed' ? '#FF3B30' : '#FF9500' }}><Icon name={r.status === 'sent' ? 'send' : 'alert'} size={16} /></span>
                <div className="min-w-0 flex-1">
                  <div className="truncate text-glass-primary"><GoLink to={['partnerships', 'pipeline', { q: r.name }]} title="Open in the Pipeline">{r.name}</GoLink> <span className="text-glass-muted">· {countryName(r.country)}</span></div>
                  <div className="truncate text-[12px] text-glass-muted">{r.kind === 'followup' ? 'Follow-up' : 'First email'} · {r.subject}</div>
                </div>
                <span className="text-[12px] text-glass-muted shrink-0">{when(r.at)}</span>
              </li>
            ))}
          </ul>
        </div>
      )}
      {preview && <EmailPreview t={preview} from={sel?.address} onClose={() => setPreview(null)}
        onModify={isAdmin ? (t) => { setPreview(null); setEditing(t); } : undefined} />}
      {editing && <TemplateEditor t={editing} onClose={() => setEditing(null)} onSaved={() => load()} />}
      {writer && <FollowupWriter days={d.followup_days || []} onClose={() => setWriter(false)} onDone={() => { setWriter(false); save({ check_now: true }); }} />}
    </div>
  );
}

// ------------------------------------------------------------------------------------------------ pipeline
const STAGES = [
  ['queued', 'Queued', 'grey'], ['sent', 'Sent', 'blue'], ['followup', 'Follow-up', 'blue'], ['replied', 'Replied', 'green'],
  ['meeting', 'Meeting', 'orange'], ['partner', 'Partner', 'green'], ['closed', 'Closed', 'grey'],
];
const STAGE_OF = Object.fromEntries(STAGES.map(([k, l, t]) => [k, { label: l, tone: t }]));

// ----------------------------------------------------------------------------- the emails sent to one school
const MSG_LABEL = { initial: 'First email', followup: 'Follow-up', reply: 'Reply', auto_reply: 'Automatic reply', bounce: 'Bounced' };
const OUT_STATE = { sent: null, send_unknown: 'Delivery not confirmed', failed: 'Not delivered', sending: 'Sending…', authorized: 'About to send' };
const full = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '');

// Opens from a Pipeline card (#/partnerships/pipeline?...&email=<school id>): every email exactly as the school got it,
// with any replies, oldest first, so the whole conversation reads top to bottom like a mail thread.
function EmailThread({ orgId, onClose }) {
  const [d, setD] = useState(null);
  const [err, setErr] = useState('');
  const [from, setFrom] = useState('');
  useEffect(() => {
    let live = true;
    call(`/pipeline/${orgId}/thread`).then((x) => live && setD(x), (e) => live && setErr(e.message));
    call('/send-autopilot').then((x) => live && setFrom((x.mailboxes || []).find((m) => m.selected)?.address || ''), () => {});
    return () => { live = false; };
  }, [orgId]);
  const msgs = d?.messages || [];
  let fu = 0;
  return (
    <div className="fixed inset-0 glass-overlay flex items-center justify-center p-4 z-50" {...modalProps(onClose)}>
      <div className="apple-card max-w-2xl w-full max-h-[90vh] overflow-y-auto">
        <div className="sticky top-0 z-10 px-5 pt-4 pb-3" style={{ background: 'rgba(255,255,255,0.82)', WebkitBackdropFilter: 'blur(20px)', backdropFilter: 'blur(20px)', borderBottom: '0.5px solid var(--hairline)' }}>
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0">
              <div className="text-[12px] font-semibold uppercase tracking-wide" style={{ color: '#007AFF' }}>
                {d ? `${msgs.filter((m) => m.direction === 'out').length} sent · ${msgs.filter((m) => m.direction === 'in').length} received` : 'Emails'}
              </div>
              <h2 className="text-[19px] font-bold text-glass-primary leading-snug mt-0.5 truncate">{d?.school?.name || 'Loading…'}</h2>
              {d?.school && <div className="text-[13px] text-glass-muted truncate">{[d.school.city, countryName(d.school.country)].filter(Boolean).join(', ')}{d.school.website ? ` · ${d.school.website}` : ''}</div>}
            </div>
            <div className="flex items-center gap-2 shrink-0">
              {d?.school && <GoLink to={['partnerships', 'schools', { q: d.school.name, school: d.school.id }]} className="px-3.5 py-1.5 rounded-full text-[13px] font-semibold"
                style={{ background: 'rgba(0,122,255,0.12)', color: '#007AFF', textDecoration: 'none' }}>School</GoLink>}
              <CloseButton onClick={onClose} />
            </div>
          </div>
        </div>
        <div className="px-4 sm:px-5 py-4 space-y-3" style={{ background: 'rgba(242,242,247,0.9)' }}>
          {err && <div className="text-sm" style={{ color: '#C4261D' }}>{err}</div>}
          {!d && !err && <div className="text-sm text-glass-muted py-6 text-center">Loading the emails…</div>}
          {d && msgs.length === 0 && <div className="text-sm text-glass-muted py-6 text-center">No email has gone to this school yet.</div>}
          {msgs.map((m) => {
            const out = m.direction === 'out';
            const label = m.kind === 'followup' ? `Follow-up ${++fu}` : MSG_LABEL[m.kind] || 'Email';
            const warn = out ? OUT_STATE[m.status] : m.kind === 'bounce' ? 'The email bounced' : null;
            return (
              <article key={m.id} className="rounded-2xl overflow-hidden fb-fade" style={{ background: out ? '#fff' : 'rgba(52,199,89,0.10)', boxShadow: '0 1px 3px rgba(0,0,0,0.06), inset 0 0 0 0.5px rgba(0,0,0,0.06)' }}>
                <header className="px-4 pt-3 pb-2" style={{ borderBottom: '0.5px solid var(--hairline)' }}>
                  <div className="flex flex-wrap items-center gap-2 text-[12px]">
                    <span className="px-2 py-0.5 rounded-full font-semibold" style={out ? { background: TONE.blue.bg, color: TONE.blue.fg } : { background: TONE.green.bg, color: TONE.green.fg }}>{label}</span>
                    {m.via === 'autopilot' && <span className="text-glass-muted inline-flex items-center gap-1"><Icon name="rocket" size={12} />Auto-Pilot</span>}
                    {warn && <span className="px-2 py-0.5 rounded-full font-semibold" style={{ background: TONE.orange.bg, color: TONE.orange.fg }}>{warn}</span>}
                    <span className="text-glass-muted ml-auto">{full(m.at)}</span>
                  </div>
                  <div className="mt-1.5 grid grid-cols-[44px_1fr] gap-y-0.5 text-[13px]">
                    <span className="text-glass-muted">{out ? 'From' : 'From'}</span><span className="text-glass-primary truncate">{out ? `We One Aviation <${from || 'your mailbox'}>` : m.address}</span>
                    {out && <><span className="text-glass-muted">To</span><span className="text-glass-primary truncate">{m.address}</span></>}
                  </div>
                  <div className="font-semibold text-[15px] text-glass-primary mt-1.5 break-words">{m.subject}</div>
                </header>
                <div className="px-4 py-3 text-[14.5px] leading-relaxed text-glass-primary whitespace-pre-wrap break-words">{m.body}</div>
                {m.ref_token && <div className="px-4 pb-3 text-[11px] text-glass-muted">Reference {m.ref_token}</div>}
              </article>
            );
          })}
        </div>
      </div>
    </div>
  );
}

function PipelineRow({ r, onMove, onOpen }) {
  const t = TONE[STAGE_OF[r.stage]?.tone || 'grey'];
  const steps = [];
  if (r.sent_at) steps.push(`First email ${day(r.sent_at)}`);
  if (r.followups_planned) steps.push(`${r.followups_sent} of ${r.followups_planned} follow-ups`);
  if (r.next_followup_at && !r.reply_at) steps.push(`next ${day(r.next_followup_at)}`);
  if (r.reply_at) steps.push(`replied ${day(r.reply_at)}`);
  return (
    <li className={`glass-card p-3 sm:p-4 ${r.sent_at ? 'tile-link' : ''}`} {...(r.sent_at ? {
      role: 'button', tabIndex: 0, title: 'See the email sent', 'aria-label': `See the emails sent to ${r.name}`,
      onClick: (e) => { if (!e.target.closest('a,button')) onOpen(r); },
      onKeyDown: (e) => { if ((e.key === 'Enter' || e.key === ' ') && e.target === e.currentTarget) { e.preventDefault(); onOpen(r); } },
    } : {})}>
      <div className="flex items-start gap-3">
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-2">
            <GoLink to={['partnerships', 'schools', { q: r.name, school: r.org_id }]} className="font-semibold text-glass-primary truncate" title="Open the school's details">{r.name}</GoLink>
            <span className="px-2 py-0.5 rounded-full text-[12px] font-medium" style={{ background: t.bg, color: t.fg }}>{r.note}</span>
            {r.via === 'autopilot' && <span className="text-[11px] text-glass-muted inline-flex items-center gap-1"><Icon name="rocket" size={12} />Auto-Pilot</span>}
          </div>
          <div className="text-[13px] text-glass-secondary truncate">{[r.city, countryName(r.country)].filter(Boolean).join(', ')}{r.email ? ` · ${r.email}` : ''}</div>
          {steps.length > 0 && <div className="text-[12px] text-glass-muted mt-0.5">{steps.join(' · ')}</div>}
          {r.reply_snippet && <LinkTile to={['partnerships', 'inbox']} chevron={false} title="Open the Inbox" className="text-[13px] mt-1.5 p-2 rounded-xl glass-subtle text-glass-secondary line-clamp-2">“{r.reply_snippet}”</LinkTile>}
        </div>
      </div>
      <div className="flex flex-wrap gap-1.5 mt-2.5">
        {r.stage !== 'meeting' && r.stage !== 'partner' && <button className="px-3 py-1.5 rounded-xl text-[13px] glass-subtle" onClick={() => onMove(r, 'meeting')}>Meeting</button>}
        {r.stage !== 'partner' && <button className="px-3 py-1.5 rounded-xl text-[13px] glass-subtle" onClick={() => onMove(r, 'partner')}>Partner</button>}
        {r.stage !== 'closed' ? <button className="px-3 py-1.5 rounded-xl text-[13px]" style={{ color: '#C4261D', background: 'rgba(255,59,48,0.08)' }} onClick={() => onMove(r, 'closed')}>Close</button>
          : <button className="px-3 py-1.5 rounded-xl text-[13px] glass-subtle" onClick={() => onMove(r, 'reopen')}>Reopen</button>}
      </div>
    </li>
  );
}

export function Pipeline() {
  // Stage and search live in the address (#/partnerships/pipeline?stage=sent&q=...), so other screens link here.
  const route = useRoute();
  const stage = route.params.stage || 'all';
  const setStage = (k) => setParams({ stage: k === 'all' ? undefined : k });
  const [q, setQ] = useState(route.params.q || '');
  useEffect(() => { if ((route.params.q || '') !== q.trim()) setQ(route.params.q || ''); }, [route.params.q]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    const t = setTimeout(() => { if (q.trim() !== (route.params.q || '')) setParams({ q: q.trim() || undefined }); }, 500);
    return () => clearTimeout(t);
  }, [q]); // eslint-disable-line react-hooks/exhaustive-deps
  const [data, setData] = useState(null);
  const load = useCallback(async () => {
    try {
      const p = new URLSearchParams({ stage }); if (q.trim()) p.set('q', q.trim());
      setData(await call(`/pipeline?${p}`));
    } catch (e) { showToast(e.message, 'error'); }
  }, [stage, q]);
  useEffect(() => { const t = setTimeout(load, q ? 300 : 0); return () => clearTimeout(t); }, [load, q]);
  const counts = data?.counts || {};
  const total = Object.values(counts).reduce((a, b) => a + b, 0);
  // the email preview has its own address (&email=<school id>): Back closes it, a copied link opens it
  const openedHere = useRef(false);
  const openEmails = (r) => { openedHere.current = true; navigate('partnerships', 'pipeline', { ...route.params, email: r.org_id }, { scroll: false }); };
  const closeEmails = () => {
    if (openedHere.current) { openedHere.current = false; window.history.back(); } else setParams({ email: undefined });
  };
  const move = async (r, to) => {
    if (to === 'closed' && !(await confirmDialog(`Close ${r.name}?`, { message: 'No more emails go to this school, including follow-ups.', confirmText: 'Close', danger: true }))) return;
    try { await call('/pipeline/move', { method: 'POST', body: JSON.stringify({ org_id: r.org_id, stage: to }) }); showToast(`${r.name}: ${to === 'reopen' ? 'reopened' : `moved to ${STAGE_OF[to]?.label || to}`}`, 'success'); load(); }
    catch (e) { showToast(e.message, 'error'); }
  };
  return (
    <div className="space-y-3">
      <div className="flex gap-1.5 overflow-x-auto pb-1 -mx-1 px-1 snap-x" style={{ scrollbarWidth: 'none' }} role="tablist" aria-label="Pipeline stages">
        {[['all', 'All', 'grey'], ...STAGES].map(([k, l]) => {
          const n = k === 'all' ? total : counts[k] || 0;
          const on = stage === k;
          return (
            <button key={k} role="tab" aria-selected={on} onClick={() => setStage(k)}
              className="shrink-0 snap-start px-3.5 py-2 rounded-full text-sm font-medium inline-flex items-center gap-1.5 transition"
              style={on ? { background: '#007AFF', color: '#fff' } : { background: 'rgba(118,118,128,0.12)', color: '#3C3C43' }}>
              {l}<span className="tabular-nums text-[12px] px-1.5 rounded-full" style={{ background: on ? 'rgba(255,255,255,0.25)' : 'rgba(118,118,128,0.16)' }}>{n}</span>
            </button>
          );
        })}
      </div>
      <input className="glass-input w-full px-3 py-2" placeholder="Search school, email or country code" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search the pipeline" />
      {!data && <div className="glass-card p-6 text-sm text-glass-muted">Loading…</div>}
      {data && data.rows.length === 0 && (
        <div className="glass-card p-6 text-center">
          <div className="mx-auto w-12 h-12 rounded-2xl grid place-items-center mb-2" style={{ background: TONE.blue.bg, color: '#007AFF' }}><Icon name="funnel" size={22} /></div>
          <div className="font-semibold text-glass-primary">{total ? 'Nothing in this stage' : 'No emails yet'}</div>
          <div className="text-sm text-glass-muted mt-1">{total ? 'Pick another stage above.' : 'Approve a first-email template; each Eligible school then appears here, from Queued to Partner.'}</div>
        </div>
      )}
      {data && data.rows.length > 0 && <ul className="space-y-2">{data.rows.map((r) => <PipelineRow key={r.org_id} r={r} onMove={move} onOpen={openEmails} />)}</ul>}
      {route.params.email && <EmailThread orgId={route.params.email} onClose={closeEmails} />}
    </div>
  );
}
