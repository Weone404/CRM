// Google > Website > [site]: the AI blog agent for one website (migration 175).
//   Blogs     a board: Ideas -> Draft -> Checks failed -> Waiting for approval -> Scheduled -> Live -> Needs refresh.
//             Opening a post shows the preview, sources, check results and versions, with Approve / Send back / Edit / Archive.
//   Agents    what the agent did, newest first, in plain words.
//   Settings  the manual ON/OFF switch and every agent setting. The Bar Council profile (Legal Group) always keeps a review step.
//   AwaitingCard  Home: posts waiting for a decision across all websites.
// The board loads titles and statuses only; a post's text loads when it is opened (keeps data use low).
import { useCallback, useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { showToast } from '../../utils/toast';
import { navigate } from '../../utils/route';
import { modalProps } from '../ui/overlay';
import { livePoll } from '../../utils/liveGate';
import Icon from '../icons';
import { rpc } from './Sites';
import '../leads/leads.css';
import './blogs.css';

const COLS = [
  ['ideas', 'Ideas'], ['draft', 'Draft'], ['checks_failed', 'Checks failed'], ['awaiting_approval', 'Waiting for approval'],
  ['scheduled', 'Scheduled'], ['live', 'Live'], ['needs_refresh', 'Needs refresh'],
];
const LABEL = Object.fromEntries(COLS);
const TIME = new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });
const when = (t) => (t ? TIME.format(new Date(t)).replace(/\b(am|pm)\b/, (m) => m.toUpperCase()) : '');
function left(t) {
  if (!t) return '';
  const m = Math.round((new Date(t).getTime() - Date.now()) / 60000);
  if (m <= 0) return 'publishing now';
  return m < 60 ? `${m} min left` : `${Math.floor(m / 60)} h ${m % 60} min left`;
}

// ---------------------------------------------------------------- safe Markdown preview (text only: no HTML from the post is ever rendered)
function inline(s, key) {
  const out = []; let rest = s; let i = 0;
  const re = /\*\*([^*]+)\*\*|\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/;
  while (rest) {
    const m = rest.match(re);
    if (!m) { out.push(rest); break; }
    if (m.index) out.push(rest.slice(0, m.index));
    if (m[1]) out.push(<strong key={`${key}-b${i}`}>{m[1]}</strong>);
    else out.push(<a key={`${key}-a${i}`} href={m[3]} target="_blank" rel="noreferrer noopener nofollow">{m[2]}</a>);
    rest = rest.slice(m.index + m[0].length); i += 1;
  }
  return out;
}
export function MdPreview({ text }) {
  const blocks = useMemo(() => {
    const lines = String(text || '').replace(/\r/g, '').split('\n');
    const out = []; let list = null; let table = null;
    const flush = () => { if (list) out.push(list); if (table) out.push(table); list = null; table = null; };
    lines.forEach((ln) => {
      const t = ln.trim();
      if (/^\|.*\|$/.test(t)) {
        if (list) { out.push(list); list = null; }
        if (/^\|[\s:|-]+\|$/.test(t)) return;
        const cells = t.slice(1, -1).split('|').map((c) => c.trim());
        if (!table) table = { type: 'table', head: cells, rows: [] }; else table.rows.push(cells);
        return;
      }
      const ul = t.match(/^[-*]\s+(.*)/); const ol = t.match(/^\d+[.)]\s+(.*)/);
      if (ul || ol) {
        if (table) { out.push(table); table = null; }
        const type = ul ? 'ul' : 'ol';
        if (!list || list.type !== type) { if (list) out.push(list); list = { type, items: [] }; }
        list.items.push((ul || ol)[1]); return;
      }
      flush();
      if (!t) return;
      const h = t.match(/^(#{2,3})\s+(.*)/);
      if (h) out.push({ type: h[1].length === 2 ? 'h2' : 'h3', text: h[2] });
      else if (/^#\s+/.test(t)) out.push({ type: 'h2', text: t.replace(/^#\s+/, '') });
      else out.push({ type: 'p', text: t });
    });
    flush();
    return out;
  }, [text]);
  return (
    <div className="bl-md">
      {blocks.map((b, i) => {
        if (b.type === 'h2') return <h2 key={i}>{inline(b.text, i)}</h2>;
        if (b.type === 'h3') return <h3 key={i}>{inline(b.text, i)}</h3>;
        if (b.type === 'ul') return <ul key={i}>{b.items.map((x, j) => <li key={j}>{inline(x, `${i}-${j}`)}</li>)}</ul>;
        if (b.type === 'ol') return <ol key={i}>{b.items.map((x, j) => <li key={j}>{inline(x, `${i}-${j}`)}</li>)}</ol>;
        if (b.type === 'table') return (
          <div key={i} className="overflow-x-auto"><table><thead><tr>{b.head.map((c, j) => <th key={j}>{inline(c, `${i}h${j}`)}</th>)}</tr></thead>
            <tbody>{b.rows.map((r, j) => <tr key={j}>{r.map((c, k) => <td key={k}>{inline(c, `${i}-${j}-${k}`)}</td>)}</tr>)}</tbody></table></div>);
        return <p key={i}>{inline(b.text, i)}</p>;
      })}
    </div>
  );
}

// ---------------------------------------------------------------- Blogs board
export function BlogsTab({ siteId }) {
  const [d, setD] = useState(null);
  const [err, setErr] = useState('');
  const [open, setOpen] = useState(null);
  const [busy, setBusy] = useState('');
  const load = useCallback(() => rpc('api_blog_board', { p_site: siteId }).then((x) => { setD(x); setErr(''); }, (e) => setErr(e.message)), [siteId]);
  useEffect(() => { load(); return livePoll(load, 120000); }, [load]);
  const idea = async (id, status) => {
    setBusy(id);
    try { await rpc('api_blog_idea', { p_id: id, p_status: status }); await load(); showToast(status === 'chosen' ? 'Chosen: the agent writes it next run' : 'Topic dropped', 'success'); }
    catch (e) { showToast(e.message, 'error'); } finally { setBusy(''); }
  };
  if (err && !d) return <div role="alert" className="glass-card p-5 text-sm">{err} <button type="button" className="text-[var(--accent)] font-medium ml-2" onClick={load}>Try again</button></div>;
  if (!d) return <div className="glass-card p-5 text-sm text-glass-secondary">Loading…</div>;
  const by = (k) => (k === 'ideas' ? d.ideas : d.posts.filter((p) => p.status === k));
  const total = d.posts.length + d.ideas.length;
  return (
    <div className="flex flex-col gap-3" data-testid="blogs-tab">
      <div className="bl-state" data-on={d.enabled ? '1' : '0'}>
        <span className="bl-dot" />
        <span className="min-w-0"><b>AI agent {d.enabled ? 'ON' : 'OFF'}</b> · {d.enabled ? 'researches, writes and checks new posts every week for this website' : 'nothing is written or published for this website'}</span>
        <button type="button" className="lp-btn lp-btn-sm" onClick={() => navigate('website', 'agent-settings', { site: siteId })}>Settings</button>
      </div>
      {!total && <div className="glass-card p-5 text-sm text-glass-secondary">No posts yet. {d.enabled ? 'The agent adds ideas and drafts on its next weekly run.' : 'Switch the agent ON in Settings to start.'}</div>}
      {total > 0 && (
        <div className="bl-board" role="list" aria-label="Blog pipeline">
          {COLS.map(([k, l]) => {
            const items = by(k);
            return (
              <section key={k} className="bl-col" role="listitem" aria-label={`${l}: ${items.length}`}>
                <h3>{l}<span>{items.length}</span></h3>
                {!items.length && <p className="bl-empty">—</p>}
                {k === 'ideas' ? items.map((x) => (
                  <div key={x.id} className="bl-card" data-testid="idea-card">
                    <div className="bl-title">{x.title}</div>
                    <div className="bl-meta">{x.keyword || 'no keyword'}{x.score != null ? ` · score ${x.score}` : ''}{x.status === 'chosen' ? ' · chosen' : ''}</div>
                    {x.status !== 'chosen' && <div className="flex gap-2 mt-2">
                      <button type="button" disabled={busy === x.id} className="lp-btn lp-btn-sm lp-btn-primary" onClick={() => idea(x.id, 'chosen')}>Choose</button>
                      <button type="button" disabled={busy === x.id} className="lp-btn lp-btn-sm" onClick={() => idea(x.id, 'rejected')}>Drop</button>
                    </div>}
                  </div>
                )) : items.map((x) => (
                  <button key={x.id} type="button" className="bl-card bl-card-btn" data-testid="post-card" onClick={() => setOpen(x.id)}>
                    <div className="bl-title">{x.title}</div>
                    <div className="bl-meta">
                      {x.lang === 'hi' ? 'Hindi · ' : ''}v{x.version}
                      {k === 'awaiting_approval' && x.review_deadline ? <> · <b className="bl-timer">{left(x.review_deadline)}</b></> : null}
                      {k === 'scheduled' && x.publish_at ? ` · ${when(x.publish_at)}` : ''}
                      {k === 'checks_failed' && x.failed ? ` · ${x.failed} check${x.failed > 1 ? 's' : ''} failed` : ''}
                      {x.is_online && k !== 'live' ? ' · live version online' : ''}
                    </div>
                  </button>
                ))}
              </section>
            );
          })}
        </div>
      )}
      {open && <PostSheet id={open} onClose={() => setOpen(null)} onChanged={load} />}
    </div>
  );
}

// ---------------------------------------------------------------- one post
function PostSheet({ id, onClose, onChanged }) {
  const [p, setP] = useState(null);
  const [err, setErr] = useState('');
  const [mode, setMode] = useState('read');      // read | reject | edit | versions
  const [note, setNote] = useState('');
  const [f, setF] = useState(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(() => rpc('api_blog_post', { p_id: id }).then((x) => { setP(x); setErr(''); }, (e) => setErr(e.message)), [id]);
  useEffect(() => { load(); }, [load]);
  const act = async (fn, args, ok) => {
    setBusy(true);
    try { const x = await rpc(fn, args); setP(x); setMode('read'); onChanged?.(); showToast(ok, 'success'); }
    catch (e) { showToast(e.message, 'error'); } finally { setBusy(false); }
  };
  const checks = Array.isArray(p?.checks) ? p.checks : [];
  const sources = Array.isArray(p?.sources) ? p.sources : [];
  const faqs = Array.isArray(p?.faqs) ? p.faqs : [];
  const waiting = p?.status === 'awaiting_approval';
  return createPortal(
    <div className="fixed inset-0 glass-overlay z-50 flex items-end sm:items-center justify-center sm:p-4" data-nosheet="" {...modalProps(onClose, { guard: mode !== 'read' })}>
      <div className="lp-sheet bl-sheet" role="dialog" aria-modal="true" aria-label={p?.title || 'Blog post'} data-testid="post-sheet">
        <div className="bl-sheet-head">
          <div className="min-w-0">
            <div className="text-[12px] text-glass-secondary">{p ? `${LABEL[p.status] || p.status} · version ${p.version}${p.lang === 'hi' ? ' · Hindi' : ''}` : ' '}</div>
            <h2 className="m-0 text-[18px] font-semibold text-glass-primary truncate">{p?.title || 'Loading…'}</h2>
          </div>
          <button type="button" className="bl-x" aria-label="Close" onClick={onClose}><Icon name="close" size={18} /></button>
        </div>
        <div className="bl-sheet-body">
          {err && <div role="alert" className="text-sm">{err}</div>}
          {p && waiting && p.review_deadline && <div className="bl-banner">Waiting for approval · <b>{left(p.review_deadline)}</b>. If nobody approves or sends it back by {when(p.review_deadline)}, it publishes automatically.</div>}
          {p && waiting && !p.review_deadline && <div className="bl-banner">Waiting for approval. Nothing publishes until the approver or Admin approves it.</div>}
          {p?.note && <div className="bl-banner bl-banner-warn"><b>Sent back:</b> {p.note}</div>}
          {p?.online && p.status !== 'live' && <div className="bl-banner">The website still shows version {p.online.version} (published {when(p.online.published_at)}) until this one is approved.</div>}

          {p && mode === 'read' && <>
            <div className="bl-facts">
              {p.meta_description && <div><span>Description</span>{p.meta_description}</div>}
              <div><span>Address</span>{p.status === 'live' && p.site_url
                ? <a className="text-[var(--accent)] break-all" href={new URL(p.path, p.site_url).toString()} target="_blank" rel="noopener noreferrer">{p.path}</a>
                : <span className="break-all">{p.path || `/blog/${p.slug}`}</span>}{p.lang === 'hi' ? ' (Hindi)' : ''}{p.replaces_page ? ' · rewrites the existing page' : ''}</div>
              {p.primary_keyword && <div><span>Keyword</span>{p.primary_keyword}</div>}
              <div><span>Byline</span>{p.author_name || '—'}{p.reviewer_name ? ` · reviewed by ${p.reviewer_name}` : ''}</div>
              {p.approval_kind && <div><span>Approved</span>{p.approval_kind === 'timeout' ? 'automatically after the review window' : p.approval_kind === 'auto' ? 'automatically after checks' : `by ${p.approved_by_name || 'approver'}`}{p.approved_at ? ` · ${when(p.approved_at)}` : ''}</div>}
            </div>
            {checks.length > 0 && <details className="bl-fold" open={p.status === 'checks_failed'}><summary>Checks · {checks.filter((c) => c.pass === true || c.pass === 'true').length} of {checks.length} passed</summary>
              <ul className="bl-checks">{checks.map((c, i) => <li key={i} data-pass={c.pass === true || c.pass === 'true' ? '1' : '0'}><b>{c.rule || c.name || `Check ${i + 1}`}</b>{c.note ? ` · ${c.note}` : ''}</li>)}</ul></details>}
            <div className="bl-preview"><h1>{p.h1 || p.title}</h1><MdPreview text={p.body_md} />
              {faqs.length > 0 && <><h2>FAQs</h2>{faqs.map((q, i) => <div key={i} className="bl-faq"><b>{q.q || q.question}</b><p>{q.a || q.answer}</p></div>)}</>}
            </div>
            {sources.length > 0 && <details className="bl-fold"><summary>Sources · {sources.length}</summary>
              <ol className="bl-sources">{sources.map((s, i) => <li key={i}>{/^https?:\/\//.test(s.url || '') ? <a href={s.url} target="_blank" rel="noreferrer noopener nofollow">{s.title || s.url}</a> : (s.title || s.url)}{s.accessed ? ` · checked ${s.accessed}` : ''}</li>)}</ol></details>}
            <details className="bl-fold" onToggle={(e) => { if (e.currentTarget.open) setMode('read'); }}><summary>Version history · {p.versions?.length || 0}</summary>
              <ul className="bl-versions">{(p.versions || []).map((v) => <li key={v.version}>Version {v.version} · {when(v.saved_at)} · {v.via === 'agent' ? 'AI agent' : v.by || 'CRM'}</li>)}</ul></details>
          </>}

          {p && mode === 'reject' && <label className="flex flex-col gap-1.5 text-sm">What should change? The agent rewrites it on its next run.
            <textarea autoFocus rows={5} className="glass-input" value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Shorter intro, add the 2026 fee range with a source, remove the comparison table" /></label>}

          {p && mode === 'edit' && f && <div className="flex flex-col gap-3 text-sm">
            <label className="flex flex-col gap-1">Title<input className="glass-input" value={f.title} maxLength={200} onChange={(e) => setF({ ...f, title: e.target.value })} /></label>
            <label className="flex flex-col gap-1">Description <span className="text-[12px] text-glass-secondary">{f.meta_description.length} characters (aim 120–155)</span><textarea rows={2} className="glass-input" value={f.meta_description} maxLength={200} onChange={(e) => setF({ ...f, meta_description: e.target.value })} /></label>
            <label className="flex flex-col gap-1">Text (Markdown)<textarea rows={14} className="glass-input font-mono text-[13px]" value={f.body_md} onChange={(e) => setF({ ...f, body_md: e.target.value })} /></label>
            <p className="m-0 text-[12px] text-glass-secondary">Saving a change to an approved or live post sends it back for approval; the website keeps the live version until then.</p>
          </div>}
        </div>
        {p && <div className="ws-sheet-foot bl-foot">
          {mode === 'read' ? <>
            <div className="flex gap-2 flex-wrap">
              {p.status !== 'archived' && <button type="button" className="lp-btn lp-btn-sm" disabled={busy} onClick={() => { setF({ title: p.title || '', meta_description: p.meta_description || '', body_md: p.body_md || '' }); setMode('edit'); }}>Edit</button>}
              {p.status !== 'archived' ? <button type="button" className="lp-btn lp-btn-sm" disabled={busy} onClick={() => { if (window.confirm(p.status === 'live' ? 'Archive this live post? Its page will stop showing on the website.' : 'Archive this post?')) act('api_blog_decide', { p_id: p.id, p_action: 'archive', p_note: null }, 'Archived'); }}>Archive</button>
                : <button type="button" className="lp-btn lp-btn-sm" disabled={busy} onClick={() => act('api_blog_decide', { p_id: p.id, p_action: 'restore', p_note: null }, 'Restored')}>Restore</button>}
            </div>
            {waiting && p.is_approver && <div className="flex gap-2">
              <button type="button" className="lp-btn lp-btn-sm" disabled={busy} onClick={() => { setNote(''); setMode('reject'); }}>Send back</button>
              <button type="button" className="lp-btn lp-btn-sm lp-btn-primary" disabled={busy} data-testid="approve" onClick={() => act('api_blog_decide', { p_id: p.id, p_action: 'approve', p_note: null }, 'Approved: it publishes within 15 minutes')}>Approve and publish</button>
            </div>}
            {waiting && !p.is_approver && <span className="text-[12px] text-glass-secondary self-center">Only the approver or Admin can approve</span>}
          </> : <>
            <button type="button" className="lp-btn lp-btn-sm" disabled={busy} onClick={() => setMode('read')}>Cancel</button>
            {mode === 'reject' && <button type="button" className="lp-btn lp-btn-sm lp-btn-primary" disabled={busy || note.trim().length < 3} onClick={() => act('api_blog_decide', { p_id: p.id, p_action: 'reject', p_note: note.trim() }, 'Sent back with your note')}>Send back</button>}
            {mode === 'edit' && <button type="button" className="lp-btn lp-btn-sm lp-btn-primary" disabled={busy || !f?.title?.trim()} onClick={() => act('api_blog_save', { p_id: p.id, p_version: p.version, p: f }, 'Saved')}>Save</button>}
          </>}
        </div>}
      </div>
    </div>, document.body);
}

// ---------------------------------------------------------------- agent log
const AGENT = { research: 'Research', writer: 'Writer', checker: 'Checker', publisher: 'Publisher', seo_health: 'SEO health', ai_visibility: 'AI visibility', reporter: 'Weekly report' };
export function AgentsTab({ siteId }) {
  const [d, setD] = useState(null);
  const [err, setErr] = useState('');
  const load = useCallback(() => rpc('api_blog_runs', { p_site: siteId, p_limit: 60 }).then((x) => { setD(x || []); setErr(''); }, (e) => setErr(e.message)), [siteId]);
  useEffect(() => { load(); }, [load]);
  if (err && !d) return <div role="alert" className="glass-card p-5 text-sm">{err}</div>;
  if (!d) return <div className="glass-card p-5 text-sm text-glass-secondary">Loading…</div>;
  if (!d.length) return <div className="glass-card p-5 text-sm text-glass-secondary">The agent has not run for this website yet. Its work shows here, newest first, after its first weekly run.</div>;
  return (
    <ul className="glass-card bl-runs" data-testid="agents-tab">
      {d.map((r) => (
        <li key={r.id}>
          <span className="bl-run-dot" data-s={r.status} />
          <div className="min-w-0 flex-1">
            <div className="text-[14px]"><b>{AGENT[r.agent] || r.agent}</b> · {r.summary || (r.status === 'running' ? 'working…' : 'no summary')}</div>
            <div className="text-[12px] text-glass-secondary">{when(r.started_at)}{r.finished_at ? ` · took ${Math.max(1, Math.round((new Date(r.finished_at) - new Date(r.started_at)) / 60000))} min` : ''}{r.status === 'error' ? ' · stopped with an error' : ''}</div>
            {r.details && <details className="bl-fold mt-1"><summary>Why and how</summary><pre className="bl-pre">{typeof r.details === 'string' ? r.details : JSON.stringify(r.details, null, 2)}</pre></details>}
          </div>
        </li>
      ))}
    </ul>
  );
}

// ---------------------------------------------------------------- settings (manual ON/OFF + every agent setting)
const DAYS = [['mon', 'Monday'], ['tue', 'Tuesday'], ['wed', 'Wednesday'], ['thu', 'Thursday'], ['fri', 'Friday'], ['sat', 'Saturday'], ['sun', 'Sunday']];
export function AgentSettingsTab({ siteId }) {
  const [d, setD] = useState(null);
  const [f, setF] = useState(null);
  const [err, setErr] = useState('');
  const [saving, setSaving] = useState(false);
  const load = useCallback(() => rpc('api_blog_settings', { p_site: siteId }).then((x) => { setD(x); setF({ ...x.settings, publish_time_ist: String(x.settings.publish_time_ist || '07:00').slice(0, 5) }); setErr(''); }, (e) => setErr(e.message)), [siteId]);
  useEffect(() => { load(); }, [load]);
  if (err && !d) return <div role="alert" className="glass-card p-5 text-sm">{err}</div>;
  if (!d || !f) return <div className="glass-card p-5 text-sm text-glass-secondary">Loading…</div>;
  const edit = d.can_edit;
  const bci = f.compliance_profile === 'bci_rule36';
  const set = (k, v) => setF((x) => ({ ...x, [k]: v }));
  const save = async (patch) => {
    setSaving(true);
    try { const x = await rpc('api_blog_settings_save', { p_site: siteId, p: patch }); setD(x); setF({ ...x.settings, publish_time_ist: String(x.settings.publish_time_ist || '07:00').slice(0, 5) }); showToast('Saved', 'success'); }
    catch (e) { showToast(e.message, 'error'); load(); } finally { setSaving(false); }
  };
  const all = () => save({
    approval_mode: f.approval_mode, review_hours: Number(f.review_hours), approver_id: f.approver_id || '',
    new_posts_per_week: Number(f.new_posts_per_week), refreshes_per_week: Number(f.refreshes_per_week), languages: f.languages,
    run_day: f.run_day, publish_time_ist: f.publish_time_ist, topic_focus: f.topic_focus || '', banned_topics: f.banned_topics || '',
    house_rules: f.house_rules || '', blog_path: f.blog_path || '/blog', ...(d.is_admin ? { compliance_profile: f.compliance_profile } : {}),
  });
  const num = (k, min, max) => <input type="number" inputMode="numeric" min={min} max={max} className="glass-input w-24" disabled={!edit} value={f[k]} onChange={(e) => set(k, e.target.value)} />;
  return (
    <div className="flex flex-col gap-3" data-testid="agent-settings">
      <div className="glass-card p-4 flex flex-wrap items-center justify-between gap-3">
        <div className="min-w-0"><div className="text-[16px] font-semibold">AI agent for this website</div>
          <div className="text-[13px] text-glass-secondary">{f.enabled ? 'ON: it researches, writes, checks and submits posts on its weekly run.' : 'OFF: nothing is written or published.'}</div></div>
        <button type="button" role="switch" aria-checked={!!f.enabled} aria-label="AI agent on or off" disabled={!edit || saving} data-testid="agent-switch"
          className="bl-switch" onClick={() => save({ enabled: !f.enabled })}><span /></button>
      </div>

      <div className="glass-card p-4 flex flex-col gap-3 text-sm">
        <div className="text-[15px] font-semibold">Publishing</div>
        {bci && <div className="bl-banner bl-banner-warn">Bar Council profile: posts always go through a review step. Automatic publishing straight after checks is switched off for this website.</div>}
        <fieldset className="flex flex-col gap-2" disabled={!edit}>
          {[['auto', 'Publish automatically after the checks pass'], ['manual', 'Wait for approval (never publishes on its own)'], ['timed', 'Review window: approve or send back, otherwise it publishes when the time runs out']].map(([k, l]) => (
            <label key={k} className={`bl-radio ${bci && k === 'auto' ? 'opacity-50' : ''}`}><input type="radio" name="mode" value={k} disabled={bci && k === 'auto'} checked={f.approval_mode === k} onChange={() => set('approval_mode', k)} />{l}</label>))}
        </fieldset>
        {f.approval_mode === 'timed' && <label className="flex items-center gap-2">Review window {num('review_hours', 1, 168)} hours</label>}
        <label className="flex flex-col gap-1">Approver
          <select className="glass-input" disabled={!edit} value={f.approver_id || ''} onChange={(e) => set('approver_id', e.target.value)}>
            <option value="">Admin only</option>
            {d.approvers.map((a) => <option key={a.id} value={a.id}>{a.name} · {a.department}</option>)}
          </select></label>
        <div className="flex flex-wrap gap-4">
          <label className="flex flex-col gap-1">Publish day<select className="glass-input" disabled={!edit} value={f.run_day} onChange={(e) => set('run_day', e.target.value)}>{DAYS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
          <label className="flex flex-col gap-1">Publish time (IST)<input type="time" className="glass-input" disabled={!edit} value={f.publish_time_ist} onChange={(e) => set('publish_time_ist', e.target.value)} /></label>
        </div>
      </div>

      <div className="glass-card p-4 flex flex-col gap-3 text-sm">
        <div className="text-[15px] font-semibold">What it writes</div>
        <div className="flex flex-wrap gap-4">
          <label className="flex items-center gap-2">New posts a week {num('new_posts_per_week', 0, 7)}</label>
          <label className="flex items-center gap-2">Refreshed posts a week {num('refreshes_per_week', 0, 7)}</label>
        </div>
        <label className="flex flex-col gap-1">Posts address on the website
          <input className="glass-input font-mono text-[13px]" disabled={!edit} value={f.blog_path || ''} maxLength={40} spellCheck={false}
            onChange={(e) => set('blog_path', e.target.value.toLowerCase().replace(/[^a-z0-9/-]/g, ''))} placeholder="/blog" data-testid="blog-path" />
          <span className="text-[12px] text-glass-secondary">English posts open at {f.blog_path || '/blog'}/post-name{(f.languages || []).includes('hi') ? `, Hindi at /hi${f.blog_path || '/blog'}/post-name` : ''}.</span></label>
        <div className="flex gap-4" role="group" aria-label="Languages">
          {[['en', 'English'], ['hi', 'Hindi']].map(([k, l]) => (
            <label key={k} className="bl-radio"><input type="checkbox" disabled={!edit} checked={(f.languages || []).includes(k)}
              onChange={(e) => set('languages', e.target.checked ? [...new Set([...(f.languages || []), k])] : (f.languages || []).filter((x) => x !== k))} />{l}</label>))}
        </div>
        <label className="flex flex-col gap-1">Topics to cover<textarea rows={3} className="glass-input" disabled={!edit} value={f.topic_focus || ''} onChange={(e) => set('topic_focus', e.target.value)} placeholder="Services, practice areas or courses the posts should be about" /></label>
        <label className="flex flex-col gap-1">Never write about<textarea rows={2} className="glass-input" disabled={!edit} value={f.banned_topics || ''} onChange={(e) => set('banned_topics', e.target.value)} /></label>
        <label className="flex flex-col gap-1">House rules the agent must follow<textarea rows={4} className="glass-input" disabled={!edit} value={f.house_rules || ''} onChange={(e) => set('house_rules', e.target.value)} placeholder="One rule per line" /></label>
        <label className="flex flex-col gap-1">Compliance profile
          <select className="glass-input" disabled={!d.is_admin} value={f.compliance_profile} onChange={(e) => set('compliance_profile', e.target.value)}>
            <option value="standard">Standard</option><option value="bci_rule36">Bar Council (Rule 36): information only, always reviewed</option>
          </select>
          {!d.is_admin && <span className="text-[12px] text-glass-secondary">Only Admin can change this.</span>}</label>
      </div>

      {edit ? <div className="flex justify-end"><button type="button" className="lp-btn lp-btn-primary" disabled={saving} onClick={all} data-testid="save-settings">{saving ? 'Saving…' : 'Save settings'}</button></div>
        : <p className="m-0 text-[12px] text-glass-secondary">Only Admin can change these settings.</p>}
    </div>
  );
}

// ---------------------------------------------------------------- Home card
export function AwaitingCard() {
  const [d, setD] = useState(null);
  const load = useCallback(() => rpc('api_blog_awaiting').then(setD, () => setD([])), []);
  useEffect(() => { load(); return livePoll(load, 300000); }, [load]);
  if (!d?.length) return null;
  return (
    <div className="glass-card p-4 flex flex-col gap-2" data-testid="blog-awaiting">
      <div className="flex items-center justify-between gap-2"><div className="text-[15px] font-semibold">Blog posts waiting for approval · {d.length}</div></div>
      <ul className="bl-await">{d.slice(0, 6).map((x) => (
        <li key={x.id}><button type="button" onClick={() => navigate('website', 'blogs', { site: x.site_id })}>
          <span className="min-w-0 truncate"><b>{x.site}</b> · {x.title}{x.lang === 'hi' ? ' (Hindi)' : ''}</span>
          <span className="text-[12px] text-glass-secondary shrink-0">{x.review_deadline ? left(x.review_deadline) : 'waiting'}</span>
        </button></li>))}</ul>
    </div>
  );
}
