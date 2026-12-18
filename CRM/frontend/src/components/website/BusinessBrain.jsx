import { useCallback, useEffect, useRef, useState } from 'react';
import { supabase, SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from '../../backend/supabaseClient';
import { showToast } from '../../utils/toast';
import { navigate } from '../../utils/route';
import Icon from '../icons';
import { Switch } from '../ui/AppleControls';

// Google > Websites > <site> > Business Profile: the agent team (migrations 183, 188). The Orchestrator and each agent are switched
// on here by an Admin. Only the Profile editor changes Google, and only safe fields (description, extra categories, hours); every
// edit it makes is listed under Agents > Edits on Google with a one-tap Undo. Name, address, phone and main category are never touched.

async function rpc(fn, args) {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data;
}
// Calls an Edge Function as the signed-in user.
async function call(fnName, body) {
  const { data } = await supabase.auth.getSession();
  const res = await fetch(`${SUPABASE_URL}/functions/v1/${fnName}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', apikey: SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${data.session?.access_token || ''}` },
    body: JSON.stringify(body),
  });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(out.detail || `Request failed (${res.status})`);
  return out;
}
const reduceMotion = () => typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
// A number that counts up from 0 when it first shows (or shows at once when the user prefers less motion).
export function CountUp({ value, ms = 900 }) {
  const n = value == null || Number.isNaN(Number(value)) ? null : Number(value);
  const [v, setV] = useState(n == null || reduceMotion() ? n : 0);
  const raf = useRef(0);
  useEffect(() => {
    if (n == null || reduceMotion()) { setV(n); return undefined; }
    const t0 = performance.now();
    const step = (t) => { const k = Math.min(1, (t - t0) / ms); setV(Math.round(n * (1 - (1 - k) ** 3))); if (k < 1) raf.current = requestAnimationFrame(step); };
    raf.current = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf.current);
  }, [n, ms]);
  return <>{v == null ? '—' : v.toLocaleString('en-IN')}</>;
}
const fmt = (n) => (n == null || Number.isNaN(Number(n)) ? '—' : Number(n).toLocaleString('en-IN'));
const when = (t) => (t ? new Date(t).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', hour12: true }) : 'never');
const TONE = { good: ['rgba(30,123,52,0.10)', '#1E7B34'], warn: ['rgba(178,106,0,0.12)', '#8A5300'], bad: ['rgba(192,39,29,0.10)', '#A42219'], muted: ['var(--surface-sunken)', 'var(--label-2)'], blue: ['rgba(0,122,255,0.10)', '#0A63CE'] };
const Chip = ({ tone = 'muted', children }) => <span className="text-[12px] px-2.5 py-0.5 rounded-full whitespace-nowrap" style={{ background: TONE[tone][0], color: TONE[tone][1] }}>{children}</span>;
const Btn = ({ primary, children, ...p }) => <button type="button" className={`${primary ? 'glass-btn' : 'glass-btn-ghost'} min-h-[36px] px-3 text-[13px] inline-flex items-center gap-1.5 shrink-0`} {...p}>{children}</button>;
const Card = ({ title, hint, action, children }) => (
  <section className="glass-card p-5">
    {(title || action) && <div className="flex items-start justify-between gap-3 mb-3">
      <div className="min-w-0">{title && <h2 className="m-0 text-base font-semibold text-glass-primary">{title}</h2>}{hint && <p className="m-0 text-[13px] text-glass-secondary">{hint}</p>}</div>{action}</div>}
    {children}
  </section>
);
const copy = (t) => navigator.clipboard?.writeText(t).then(() => showToast('Copied', 'success'), () => {});

// ---------------------------------------------------------------- Agents
const SETTINGS = {
  analyst: [['drop_pct', 'Flag a drop of at least (%)', 'number'], ['min_weekly', 'Ignore numbers smaller than (a week)', 'number']],
  demand: [['min_impressions', 'Only searches seen at least (a month)', 'number'], ['max_gaps', 'At most this many a week', 'number']],
  content: [['drafts_per_week', 'Drafts a week', 'number']],
  reputation: [['days_after_admission', 'Ask this many days after admission', 'number'], ['template', 'WhatsApp template name', 'text']],
  competitor: [['queries', 'Searches to watch (one per line)', 'lines'], ['max_results', 'Rivals per search', 'number']],
};
function AgentSettings({ a, onSaved }) {
  const fields = SETTINGS[a.key] || [];
  const [f, setF] = useState(() => Object.fromEntries(fields.map(([k, , t]) => [k, t === 'lines' ? (a.config?.[k] || []).join('\n') : (a.config?.[k] ?? '')])));
  const [busy, setBusy] = useState(false);
  if (!fields.length) return null;
  const save = async () => {
    setBusy(true);
    try {
      const cfg = Object.fromEntries(fields.map(([k, , t]) => [k, t === 'number' ? Number(f[k]) : t === 'lines' ? String(f[k]).split('\n').map((x) => x.trim()).filter(Boolean).slice(0, 4) : String(f[k]).trim()]));
      await rpc('api_gbp_agent_set', { p_key: a.key, p_enabled: null, p_config: cfg }); showToast('Saved', 'success'); onSaved();
    } catch (e) { showToast(e.message, 'error'); }
    setBusy(false);
  };
  return (
    <div className="grid gap-2 mt-3 pt-3 border-t border-[var(--hairline)]" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))' }}>
      {fields.map(([k, label, t]) => (
        <label key={k} className="text-[12px] text-glass-secondary flex flex-col gap-1">{label}
          {t === 'lines' ? <textarea rows={3} className="glass-input px-3 py-2 text-sm" value={f[k]} onChange={(e) => setF({ ...f, [k]: e.target.value })} />
            : <input type={t} className="glass-input min-h-[38px] px-3 text-sm" value={f[k]} onChange={(e) => setF({ ...f, [k]: e.target.value })} />}
        </label>))}
      <div className="self-end"><Btn primary disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Save settings'}</Btn></div>
    </div>
  );
}
// ---------------------------------------------------------------- Edits on Google (Profile editor)
function EditsFeed({ d, reload }) {
  const admin = d.access?.is_admin;
  const [busy, setBusy] = useState(0);
  const edits = (d.actions || []).filter((a) => a.kind?.startsWith('edit_') && a.kind !== 'edit_undo' && a.status === 'done');
  const undo = async (a) => {
    if (!window.confirm(`Put this back on Google as it was before?\n\n${a.title}`)) return;
    setBusy(a.id);
    try { await call('crm-gbp-agents', { jobs: ['undo'], action: a.id }); showToast('Put back on Google', 'success'); reload(); } catch (e) { showToast(e.message, 'error'); }
    setBusy(0);
  };
  return (
    <Card title="Edits on Google" hint="Made by the Profile editor without waiting for approval: description, extra categories and opening hours only, at most once per 14 days each. Every edit can be put back once.">
      {!edits.length ? <p className="m-0 text-sm text-glass-secondary">No edit yet. The editor runs with the Orchestrator every morning at 6:35 AM.</p> : (
        <ol className="m-0 p-0 list-none relative">
          {edits.map((a, i) => (
            <li key={a.id} className="gbp-rise relative pl-6 py-2.5 border-t border-[var(--hairline)] first:border-t-0" style={{ animationDelay: `${i * 60}ms` }}>
              <span className="absolute left-0 top-[18px] h-2.5 w-2.5 rounded-full" style={{ background: a.payload?.undone_at ? 'var(--gray)' : 'var(--green)' }} />
              <div className="flex flex-wrap items-center gap-2">
                <span className="text-[14px] font-semibold text-glass-primary">{a.title}</span>
                {a.payload?.undone_at ? <Chip>Put back</Chip> : <Chip tone="good">Live on Google</Chip>}
                <span className="ml-auto text-[12px] text-glass-secondary">{when(a.decided_at || a.created_at)}</span>
              </div>
              {a.detail && <p className="m-0 mt-1 text-[13px] text-glass-secondary line-clamp-3">{a.detail}</p>}
              {a.kind === 'edit_description' && a.payload?.text && <div className="mt-2 rounded-[12px] p-3 bg-[var(--surface-sunken)] text-[13px] text-glass-primary whitespace-pre-wrap">{a.payload.text}</div>}
              {admin && !a.payload?.undone_at && <div className="mt-2"><Btn disabled={busy === a.id} onClick={() => undo(a)}><Icon name="refresh" size={13} />{busy === a.id ? 'Putting back…' : 'Undo'}</Btn></div>}
            </li>))}
        </ol>)}
    </Card>
  );
}

export function AgentsView({ d, reload }) {
  const admin = d.access?.is_admin;
  const master = d.agents.find((a) => a.key === 'master');
  const team = d.agents.filter((a) => a.key !== 'master');
  const [open, setOpen] = useState('');
  const [running, setRunning] = useState(false);
  const flip = async (a, on) => { try { await rpc('api_gbp_agent_set', { p_key: a.key, p_enabled: on, p_config: null }); reload(); } catch (e) { showToast(e.message, 'error'); } };
  const run = async () => {
    setRunning(true);
    try { const r = await rpc('api_gbp_brain_run'); showToast(`Ran: ${Object.keys(r || {}).length} agent(s)`, 'success'); setTimeout(reload, 4000); } catch (e) { showToast(e.message, 'error'); }
    setRunning(false); reload();
  };
  return (
    <div className="flex flex-col gap-4">
      <section className="glass-card p-5 flex flex-wrap items-center gap-4" style={{ background: master.enabled ? 'rgba(52,199,89,0.06)' : 'rgba(120,120,128,0.06)' }}>
        <span className="h-11 w-11 rounded-[12px] inline-flex items-center justify-center text-white shrink-0" style={{ background: 'linear-gradient(160deg, #3D9BFF, #0A63CE)' }}><Icon name="sparkles" size={20} /></span>
        <div className="min-w-0 flex-1">
          <div className="text-[16px] font-semibold text-glass-primary inline-flex items-center gap-2">{master.enabled && <span className="gbp-live" aria-hidden="true" />}Orchestrator {master.enabled ? <Chip tone="good">On</Chip> : <Chip>Paused</Chip>}</div>
          <div className="text-[13px] text-glass-secondary">{master.role}</div>
          <div className="text-[12px] text-glass-secondary mt-0.5">Runs every morning at 6:35 AM · last {when(master.last_run_at)}{master.last_summary ? ` · ${master.last_summary}` : ''}</div>
        </div>
        {admin && master.enabled && <Btn disabled={running} onClick={run}><Icon name="refresh" size={13} />{running ? 'Running…' : 'Run now'}</Btn>}
        <Switch on={master.enabled} disabled={!admin} label="Orchestrator" onChange={(on) => flip(master, on)} />
      </section>
      {!master.enabled && <p className="m-0 text-[13px] text-glass-secondary">While the Orchestrator is paused nothing runs, even for agents switched on below.</p>}
      <EditsFeed d={d} reload={reload} />
      <div className="grid gap-3" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 320px), 1fr))' }}>
        {team.map((a, i) => (
          <section key={a.key} className="glass-card p-4 gbp-rise" style={{ animationDelay: `${i * 45}ms` }}>
            <div className="flex items-start gap-3">
              <div className="min-w-0 flex-1">
                <div className="text-[15px] font-semibold text-glass-primary inline-flex items-center gap-2">{a.enabled && master.enabled && <span className="gbp-live" title="Working" aria-label="Working" />}{a.name} <span className="text-[12px] font-normal text-glass-secondary">· {a.every}</span></div>
                <div className="text-[13px] text-glass-secondary">{a.role}</div>
              </div>
              <Switch size="sm" on={a.enabled} disabled={!admin} label={a.name} onChange={(on) => flip(a, on)} />
            </div>
            <div className="mt-2 flex flex-wrap items-center gap-2 text-[12px] text-glass-secondary">
              {a.last_status && <Chip tone={a.last_status === 'ok' ? 'good' : a.last_status === 'error' ? 'bad' : 'muted'}>{a.last_status}</Chip>}
              <span>last {when(a.last_run_at)}</span>{a.last_summary && <span className="text-glass-primary">· {a.last_summary}</span>}
              {admin && SETTINGS[a.key] && <button type="button" className="ml-auto text-[var(--accent)] font-medium" onClick={() => setOpen(open === a.key ? '' : a.key)}>{open === a.key ? 'Close' : 'Settings'}</button>}
            </div>
            {open === a.key && <AgentSettings a={a} onSaved={reload} />}
          </section>))}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- Actions
const TIER = { owner: ['You do this', 'warn'], approve: ['Needs approval', 'blue'], info: ['For your information', 'muted'] };
const AGENT = { editor: 'Profile editor', analyst: 'Analyst', demand: 'Search demand', content: 'Content', reputation: 'Reputation', guardian: 'Profile guardian', competitor: 'Competitor', website: 'Website link', policy: 'Policy check', research: 'Researcher' };
function ActionCard({ a, canRun, reload }) {
  const [busy, setBusy] = useState(false);
  const [links, setLinks] = useState(a.payload?.manual || null);
  const decide = async (dec) => {
    if (a.kind === 'review_ask' && dec === 'done' && !window.confirm(`Send the review request to ${(a.payload.students || []).length} student(s) now? Each student is asked once.`)) return;
    setBusy(true);
    try {
      const r = await rpc('api_gbp_action_decide', { p_id: a.id, p_decision: dec, p_note: null });
      if (r?.manual?.length) setLinks(r.manual);
      showToast(dec === 'dismiss' ? 'Dismissed' : a.kind === 'review_ask' ? `${r.queued} sent on WhatsApp · ${r.manual?.length || 0} to send by tap` : 'Marked done', 'success');
      reload();
    } catch (e) { showToast(e.message, 'error'); }
    setBusy(false);
  };
  const p = a.payload || {};
  const open = ['proposed', 'blocked'].includes(a.status);
  const [label, tone] = TIER[a.tier] || TIER.info;
  return (
    <li className="py-3 border-t border-[var(--hairline)] first:border-t-0">
      <div className="flex flex-wrap items-center gap-2">
        <span className="text-[14px] font-semibold text-glass-primary">{a.title}</span>
        {open ? (a.status === 'blocked' ? <Chip tone="bad">Blocked by policy check</Chip> : <Chip tone={tone}>{label}</Chip>) : <Chip>{a.status}</Chip>}
        <span className="ml-auto text-[12px] text-glass-secondary">{AGENT[a.agent] || a.agent} · priority {a.score}</span>
      </div>
      {a.detail && <p className="m-0 mt-1 text-[13px] text-glass-secondary">{a.detail}</p>}
      {a.status === 'blocked' && <ul className="m-0 mt-1 pl-4 text-[13px] text-[#A42219]">{(a.policy?.notes || []).map((n) => <li key={n}>{n}</li>)}</ul>}
      {p.text && <div className="mt-2 rounded-[12px] p-3 bg-[var(--surface-sunken)] text-[13px] text-glass-primary whitespace-pre-wrap">{p.text}
        <div className="mt-2 flex gap-2"><Btn onClick={() => copy(p.text)}><Icon name="copy" size={13} />Copy text</Btn>{p.cta && <span className="text-[12px] text-glass-secondary self-center">Button: {p.cta === 'CALL' ? 'Call now' : 'Learn more'}</span>}</div></div>}
      {a.kind === 'review_ask' && p.message && <div className="mt-2 rounded-[12px] p-3 bg-[var(--surface-sunken)] text-[13px] text-glass-primary">{p.message.replace('{name}', '<name>')}
        <div className="text-[12px] text-glass-secondary mt-1">{(p.students || []).length} student(s) · template {p.template}</div></div>}
      {p.suggested && <div className="mt-2 flex items-center gap-2 min-w-0"><code className="text-[12px] px-2 py-1 rounded-[8px] bg-[var(--surface-sunken)] truncate">{p.suggested}</code><Btn onClick={() => copy(p.suggested)}><Icon name="copy" size={13} />Copy</Btn></div>}
      {p.url && <a className="mt-1 inline-block text-[13px] text-[var(--accent)]" href={p.url} target="_blank" rel="noopener noreferrer">Open the page</a>}
      {p.maps_uri && <a className="mt-1 inline-block text-[13px] text-[var(--accent)]" href={p.maps_uri} target="_blank" rel="noopener noreferrer">Open the profile on Google</a>}
      {links?.length > 0 && <div className="mt-2"><div className="text-[12px] text-glass-secondary mb-1">Not on WhatsApp chat with the CRM yet: tap to send from your phone</div>
        <div className="flex flex-wrap gap-2">{links.map((l) => <a key={l.student_id} href={l.link} target="_blank" rel="noopener noreferrer" className="glass-btn-ghost min-h-[34px] px-3 text-[13px] inline-flex items-center">{l.name}</a>)}</div></div>}
      {a.result && !open && <div className="mt-1 text-[12px] text-glass-secondary">{a.result}</div>}
      {open && canRun && <div className="mt-2 flex flex-wrap gap-2">
        {a.status === 'proposed' && <Btn primary disabled={busy} onClick={() => decide('done')}>{a.kind === 'review_ask' ? 'Approve and send' : a.kind === 'post_draft' ? 'Used it' : 'Mark done'}</Btn>}
        <Btn disabled={busy} onClick={() => decide('dismiss')}>Dismiss</Btn></div>}
    </li>
  );
}
export function ActionsView({ d, reload }) {
  const [f, setF] = useState('open');
  const all = d.actions || [];
  const list = all.filter((a) => (f === 'open' ? ['proposed', 'blocked'].includes(a.status) : f === 'you' ? a.status === 'proposed' && a.tier === 'owner' : !['proposed', 'blocked'].includes(a.status)));
  const n = (k) => all.filter((a) => (k === 'open' ? ['proposed', 'blocked'].includes(a.status) : k === 'you' ? a.status === 'proposed' && a.tier === 'owner' : !['proposed', 'blocked'].includes(a.status))).length;
  return (
    <div className="flex flex-col gap-4">
      <Card title="What the team proposes" hint="Ranked by expected growth. Items marked “You do this” are yours to do in Google; nothing here changes the profile itself."
        action={<div role="tablist" className="inline-flex p-0.5 rounded-[10px] bg-[var(--surface-sunken)]">{[['open', 'Open'], ['you', 'For you'], ['done', 'Done']].map(([k, l]) => (
          <button key={k} role="tab" aria-selected={f === k} type="button" onClick={() => setF(k)} className={`min-h-[32px] px-3 rounded-[8px] text-[13px] ${f === k ? 'bg-white shadow-sm font-semibold text-glass-primary' : 'text-glass-secondary'}`}>{l} {n(k)}</button>))}</div>}>
        {!list.length ? <p className="m-0 text-sm text-glass-secondary">{d.agents.find((a) => a.key === 'master')?.enabled ? 'Nothing here right now.' : 'The team is paused. Switch it on under Agents to get proposals.'}</p>
          : <ul className="m-0 p-0 list-none">{list.map((a) => <ActionCard key={a.id} a={a} canRun={d.access?.can_run} reload={reload} />)}</ul>}
      </Card>
      {(d.findings || []).length > 0 && <Card title="Latest findings">
        <ul className="m-0 p-0 list-none">{d.findings.slice(0, 15).map((x) => (
          <li key={x.id} className="py-2 border-t border-[var(--hairline)] first:border-t-0 text-sm">
            <span className="mr-2"><Chip tone={x.severity === 'act' ? 'bad' : x.severity === 'watch' ? 'warn' : x.severity === 'good' ? 'good' : 'muted'}>{AGENT[x.agent] || x.agent}</Chip></span>
            <span className="text-glass-primary">{x.title}</span><span className="block text-[12px] text-glass-secondary">{x.detail}</span></li>))}</ul></Card>}
    </div>
  );
}

// ---------------------------------------------------------------- Competitors
export function CompetitorsView({ d, reload }) {
  const rows = (d.competitors || []).filter((c) => !c.hidden);
  const set = async (c, patch) => { try { await rpc('api_gbp_competitor_set', { p_place: c.place_id, p_pinned: patch.pinned ?? null, p_hidden: patch.hidden ?? null }); reload(); } catch (e) { showToast(e.message, 'error'); } };
  const [grown, setGrown] = useState(false);
  useEffect(() => { const t = requestAnimationFrame(() => setGrown(true)); return () => cancelAnimationFrame(t); }, []);
  const race = [...(d.me ? [{ place_id: 'me', name: d.me.title, reviews: d.me.reviews, rating: d.me.rating, me: true }] : []), ...rows]
    .filter((c) => c.reviews != null).sort((a, b) => Number(b.reviews) - Number(a.reviews)).slice(0, 8);
  const meRank = [...(d.me ? [{ reviews: d.me.reviews, me: true }] : []), ...rows].filter((c) => c.reviews != null).sort((a, b) => Number(b.reviews) - Number(a.reviews)).findIndex((c) => c.me) + 1;
  if (d.me && !race.some((c) => c.me)) race.push({ place_id: 'me', name: d.me.title, reviews: d.me.reviews, rating: d.me.rating, me: true });
  const top = Math.max(1, ...race.map((c) => Number(c.reviews)));
  return (
    <div className="flex flex-col gap-4">
    {race.length > 1 && <Card title="Review race" hint={meRank ? `You are number ${meRank} of ${rows.length + 1} by Google review count. Reviews are the clearest public signal of trust for nearby searches.` : 'By Google review count.'}>
      <ul className="m-0 p-0 list-none flex flex-col gap-2">
        {race.map((c, i) => (
          <li key={c.place_id} className="gbp-rise grid items-center gap-3" style={{ gridTemplateColumns: 'minmax(0, 210px) 1fr 70px', animationDelay: `${i * 50}ms` }}>
            <span className={`text-[13px] truncate ${c.me ? 'font-semibold text-glass-primary' : 'text-glass-secondary'}`}>{c.name}</span>
            <span className="h-2.5 rounded-full bg-[var(--surface-sunken)] overflow-hidden"><span className="gbp-bar block h-full rounded-full" style={{ width: grown ? `${(100 * Number(c.reviews)) / top}%` : 0, background: c.me ? 'var(--accent)' : 'rgba(120,120,128,0.45)', transitionDelay: `${i * 50}ms` }} /></span>
            <span className="text-[13px] text-right tabular-nums text-glass-primary"><CountUp value={c.reviews} /></span>
          </li>))}
      </ul>
    </Card>}
    <Card title="You and nearby rivals" hint={d.setup?.places_key ? 'Updated weekly by the Competitor agent from Google Places. Review numbers are Google’s public counts.' : 'No Places API key yet: see Setup. Until then the agent has nothing to compare.'}>
      <div className="overflow-x-auto"><table className="w-full text-sm">
        <thead><tr className="text-left text-[12px] text-glass-secondary"><th className="py-2 pr-3 font-medium">Business</th><th className="py-2 pr-3 font-medium">Rating</th><th className="py-2 pr-3 font-medium">Reviews</th><th className="py-2 pr-3 font-medium">New in ~4 weeks</th><th /></tr></thead>
        <tbody>
          {d.me && <tr className="border-t border-[var(--hairline)] font-semibold"><td className="py-2 pr-3">{d.me.title} <Chip tone="blue">You</Chip></td><td className="py-2 pr-3">{d.me.rating ?? '—'} ★</td><td className="py-2 pr-3">{fmt(d.me.reviews)}</td><td className="py-2 pr-3">{fmt(d.me.gained_28)}</td><td /></tr>}
          {rows.map((c) => (
            <tr key={c.place_id} className="border-t border-[var(--hairline)]">
              <td className="py-2 pr-3">{c.maps_uri ? <a href={c.maps_uri} target="_blank" rel="noopener noreferrer" className="text-glass-primary hover:underline">{c.name}</a> : c.name}{c.pinned && <span className="ml-1"><Chip tone="warn">Watching</Chip></span>}
                <span className="block text-[12px] text-glass-secondary truncate max-w-[340px]">{c.address}</span></td>
              <td className="py-2 pr-3">{c.rating ?? '—'} ★</td><td className="py-2 pr-3">{fmt(c.reviews)}</td>
              <td className="py-2 pr-3" style={{ color: c.gained_28 > (d.me?.gained_28 || 0) ? '#A42219' : undefined }}>{c.gained_28 == null ? 'from next month' : fmt(c.gained_28)}</td>
              <td className="py-2 text-right whitespace-nowrap">{d.access?.can_run && <><button type="button" className="text-[12px] text-[var(--accent)] mr-3" onClick={() => set(c, { pinned: !c.pinned })}>{c.pinned ? 'Unwatch' : 'Watch'}</button>
                <button type="button" className="text-[12px] text-glass-secondary" onClick={() => set(c, { hidden: true })}>Not a rival</button></>}</td>
            </tr>))}
          {!rows.length && <tr><td colSpan={5} className="py-3 text-glass-secondary">No rivals stored yet.</td></tr>}
        </tbody></table></div>
    </Card>
    </div>
  );
}

// ---------------------------------------------------------------- Business facts
export function FactsView({ d, reload }) {
  const can = d.access?.can_run;
  const [rows, setRows] = useState(d.facts);
  const [add, setAdd] = useState({ label: '', value: '' });
  useEffect(() => setRows(d.facts), [d.facts]);
  const save = async (r) => { try { await rpc('api_gbp_fact_save', { p_id: r.id || null, p_label: r.label, p_value: r.value || '' }); showToast('Saved', 'success'); reload(); } catch (e) { showToast(e.message, 'error'); } };
  const remove = async (r) => { try { await rpc('api_gbp_fact_remove', { p_id: r.id }); reload(); } catch (e) { showToast(e.message, 'error'); } };
  return (
    <Card title="Business facts" hint="Your own facts the agents read (they never guess these). Add, rename or clear any. Facts marked “used by agents” steer the checks.">
      <ul className="m-0 p-0 list-none">
        {rows.map((r, i) => (
          <li key={r.id} className="py-2 border-t border-[var(--hairline)] first:border-t-0 grid gap-2 items-center" style={{ gridTemplateColumns: 'minmax(160px, 1fr) minmax(160px, 1fr) auto' }}>
            <input className="glass-input min-h-[38px] px-3 text-sm" disabled={!can} value={r.label} onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, label: e.target.value } : x)))} />
            <input className="glass-input min-h-[38px] px-3 text-sm" disabled={!can} placeholder="Not set" value={r.value || ''} onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, value: e.target.value } : x)))} />
            <span className="flex items-center gap-2">{r.key && <Chip tone="blue">used by agents</Chip>}{can && <Btn onClick={() => save(r)}>Save</Btn>}{can && !r.key && <Btn onClick={() => remove(r)}><Icon name="trash" size={13} /></Btn>}</span>
          </li>))}
      </ul>
      {can && <div className="mt-3 pt-3 border-t border-[var(--hairline)] grid gap-2 items-center" style={{ gridTemplateColumns: 'minmax(160px, 1fr) minmax(160px, 1fr) auto' }}>
        <input className="glass-input min-h-[38px] px-3 text-sm" placeholder="New fact, e.g. Counsellor hours" value={add.label} onChange={(e) => setAdd({ ...add, label: e.target.value })} />
        <input className="glass-input min-h-[38px] px-3 text-sm" placeholder="Value" value={add.value} onChange={(e) => setAdd({ ...add, value: e.target.value })} />
        <Btn primary disabled={add.label.trim().length < 2} onClick={async () => { await save({ label: add.label, value: add.value }); setAdd({ label: '', value: '' }); }}><Icon name="plus" size={13} />Add</Btn>
      </div>}
    </Card>
  );
}

// ---------------------------------------------------------------- Setup
const REVIEW_TEMPLATE = 'Hi {{1}}, thank you for training with We One Aviation. If you have a minute, we would value your honest experience on Google: https://search.google.com/local/writereview?placeid=';
export function SetupView({ d, reload, placeId }) {
  const s = d.setup || {};
  const admin = d.access?.is_admin;
  const [key, setKey] = useState('');
  const [busy, setBusy] = useState(false);
  const facts = Object.fromEntries((d.facts || []).filter((f) => f.key).map((f) => [f.key, f.value]));
  const saveKey = async () => { setBusy(true); try { await rpc('api_gbp_places_key_save', { p_key: key }); setKey(''); showToast('Key saved in the vault', 'success'); reload(); } catch (e) { showToast(e.message, 'error'); } setBusy(false); };
  const P = 'we-one-ads';
  const steps = [
    { done: s.linked > 0, title: 'Business Profile connected and linked', body: 'Done once with Sign in with Google.' },
    { done: !!(facts.answered_phone && facts.google_edit_reviewed && facts.review_link_ok), title: 'Business facts filled in', body: 'The phone that is answered, whether Google’s pending edit is reviewed, and whether students may be asked for reviews.', go: () => navigate('website', 'gbp', { site: d.siteId, v: 'facts' }), goLabel: 'Open Business facts' },
    { done: !!s.groq_key, title: 'AI key for drafts (Groq)', body: 'Already in the CRM for WhatsApp; the Content agent uses the same key and its free allowance.' },
    { done: s.review_template === 'approved', title: 'WhatsApp review template approved by Meta', body: <>Create a template named <b>weone_review_request</b> in WhatsApp › Templates with this text, then wait for Meta’s approval (usually minutes to a day). Meta decides the category; review requests are often classed as Marketing, which costs more per message than Utility.
      <span className="mt-1.5 flex items-center gap-2 min-w-0"><code className="text-[12px] px-2 py-1 rounded-[8px] bg-[var(--surface-sunken)] truncate">{REVIEW_TEMPLATE}{placeId || '…'}</code><Btn onClick={() => copy(REVIEW_TEMPLATE + (placeId || ''))}><Icon name="copy" size={13} />Copy</Btn></span>
      {s.review_template && s.review_template !== 'approved' && <span className="block mt-1">Status now: {s.review_template}</span>}</>, go: () => navigate('whatsapp'), goLabel: 'Open WhatsApp' },
    { done: !!s.places_key, title: 'Competitor data (Google Places API, kept at ₹0)', body: <ol className="m-0 mt-1 pl-4 flex flex-col gap-1">
      <li>Link a billing account (card) to the project “We One Ads”. Google requires it even inside the free allowance. <a className="text-[var(--accent)]" href={`https://console.cloud.google.com/billing/linkedaccount?project=${P}`} target="_blank" rel="noopener noreferrer">Open billing</a></li>
      <li>Turn on Places API (New). <a className="text-[var(--accent)]" href={`https://console.cloud.google.com/apis/library/places.googleapis.com?project=${P}`} target="_blank" rel="noopener noreferrer">Open Places API</a></li>
      <li>Hard cap so it can never cost money: in Quotas, set the daily “Text Search” requests to 20. The agent uses about 8 a month. <a className="text-[var(--accent)]" href={`https://console.cloud.google.com/apis/api/places.googleapis.com/quotas?project=${P}`} target="_blank" rel="noopener noreferrer">Open quotas</a></li>
      <li>Create an API key restricted to Places API (New) and paste it below. <a className="text-[var(--accent)]" href={`https://console.cloud.google.com/apis/credentials?project=${P}`} target="_blank" rel="noopener noreferrer">Open credentials</a></li>
      {admin && <li className="list-none -ml-4 mt-1 flex flex-wrap gap-2"><input type="password" autoComplete="off" spellCheck={false} className="glass-input min-h-[38px] px-3 text-sm font-mono flex-1 min-w-[220px]" placeholder="AIza…" value={key} onChange={(e) => setKey(e.target.value)} />
        <Btn primary disabled={busy || key.trim().length < 39} onClick={saveKey}>{busy ? 'Saving…' : s.places_key ? 'Replace key' : 'Save key'}</Btn></li>}
    </ol> },
    { done: d.agents.find((a) => a.key === 'master')?.enabled, title: 'Switch the team on', body: 'Agents tab: turn on the Orchestrator, then the agents you want. Everything stays paused until you do.', go: () => navigate('website', 'gbp', { site: d.siteId, v: 'agents' }), goLabel: 'Open Agents' },
  ];
  return (
    <Card title="Setup" hint={`${steps.filter((x) => x.done).length} of ${steps.length} done`}>
      <ol className="m-0 p-0 list-none">{steps.map((x, i) => (
        <li key={x.title} className="flex flex-wrap sm:flex-nowrap items-start gap-3 py-3 border-t border-[var(--hairline)] first:border-t-0">
          <span className="mt-0.5 h-6 w-6 rounded-full inline-flex items-center justify-center text-[12px] font-semibold shrink-0" style={x.done ? { background: TONE.good[0], color: TONE.good[1] } : { background: 'var(--surface-sunken)', color: 'var(--label-2)' }}>
            {x.done ? <Icon name="check" size={14} /> : i + 1}</span>
          <div className="min-w-0 flex-1"><div className="text-sm font-medium text-glass-primary">{x.title}</div>{!x.done && <div className="text-[13px] text-glass-secondary">{x.body}</div>}</div>
          {!x.done && x.go && <Btn onClick={x.go}>{x.goLabel}</Btn>}
        </li>))}</ol>
    </Card>
  );
}

// ---------------------------------------------------------------- data hook
const cache = new Map();
export function useBrain(siteId) {
  const [d, setD] = useState(cache.get(siteId) || null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    try { const r = await rpc('api_gbp_brain', { p_site: siteId }); const v = r ? { ...r, siteId } : r; cache.set(siteId, v); setD(v); setErr(''); } catch (e) { setErr(e.message); }
  }, [siteId]);
  useEffect(() => { load(); }, [load]);
  return { d, err, load };
}

// ---------------------------------------------------------------- Home card
export function GbpHomeCard() {
  const [d, setD] = useState(null);
  useEffect(() => { rpc('api_gbp_home').then(setD, () => setD(null)); }, []);
  if (!d?.cur) return null;
  const pct = (k) => { const a = Number(d.cur[k] || 0), b = Number(d.prev?.[k] || 0); return b ? Math.round((100 * (a - b)) / b) : null; };
  const items = [['views', 'Views'], ['calls', 'Calls'], ['website', 'Website'], ['directions', 'Directions']];
  return (
    <button type="button" onClick={() => navigate('website', 'gbp', { site: d.site, v: 'actions' })} className="glass-card tile-link p-4 text-left w-full" data-testid="gbp-home">
      <div className="flex flex-wrap items-center gap-2">
        <span className="text-[15px] font-semibold text-glass-primary">Business Profile · last 28 days</span>
        {d.on ? <Chip tone="good">Team on</Chip> : <Chip>Team paused</Chip>}
        {d.owner > 0 && <Chip tone="warn">{d.owner} for you</Chip>}
        <span className="ml-auto text-[12px] text-glass-secondary">to {d.to ? new Date(`${d.to}T00:00:00Z`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', timeZone: 'UTC' }) : '—'}</span>
      </div>
      <div className="mt-2 grid grid-cols-4 gap-2">{items.map(([k, l]) => { const c = pct(k); return (
        <span key={k} className="flex flex-col"><span className="text-[12px] text-glass-secondary">{l}</span><span className="text-[18px] font-semibold text-glass-primary">{fmt(d.cur[k])}</span>
          <span className="text-[12px]" style={{ color: c == null || c === 0 ? 'var(--label-2)' : c > 0 ? '#1E7B34' : '#A42219' }}>{c == null ? '' : `${c > 0 ? '↑' : '↓'} ${Math.abs(c)}%`}</span></span>); })}</div>
    </button>
  );
}
