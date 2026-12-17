import { useCallback, useEffect, useMemo, useState } from 'react';
import { supabase, SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from '../../backend/supabaseClient';
import { showToast } from '../../utils/toast';
import { rpc } from './Sites';

// Website > Pages & content (migration 174). Every page the website lists in /content-index.json, with its Google numbers,
// index status and advocate sign-off (English and Hindi). Above the list: what needs attention — pages losing traffic,
// pages Google has not indexed, searches with no page that answers them, and the daily enquiry-form check.
// Sign-offs are read by the website within 10 minutes: "Reviewed by" appears, and a reviewed Hindi page opens to Google.

const fmt = (n) => (n == null || Number.isNaN(Number(n)) ? '—' : Number(n).toLocaleString('en-IN', { maximumFractionDigits: 0 }));
const day = (t) => (t ? new Date(t).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : '');
const ago = (t) => { if (!t) return 'never'; const h = Math.round((Date.now() - new Date(t).getTime()) / 3600000); return h < 1 ? 'just now' : h < 48 ? `${h} h ago` : `${Math.round(h / 24)} days ago`; };
const pctDown = (c, p) => (p ? Math.round((100 * ((c || 0) - p)) / p) : null);
const TONE = { good: ['rgba(30,123,52,0.10)', '#1E7B34'], warn: ['rgba(178,106,0,0.12)', '#8A5300'], bad: ['rgba(192,39,29,0.10)', '#A42219'], muted: ['var(--surface-sunken)', 'var(--label-2)'] };
const Pill = ({ tone = 'muted', children, title }) => <span title={title} className="text-[12px] px-2 py-0.5 rounded-full whitespace-nowrap" style={{ background: TONE[tone][0], color: TONE[tone][1] }}>{children}</span>;

async function runChecks(site, jobs) {
  const { data } = await supabase.auth.getSession();
  const res = await fetch(`${SUPABASE_URL}/functions/v1/crm-website-pages`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', apikey: SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${data.session?.access_token || ''}` },
    body: JSON.stringify({ site, jobs }),
  });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(out.detail || `Request failed (${res.status})`);
  return Object.values(out.results || {}).filter((x) => x.status === 'error').map((x) => x.detail);
}

function Review({ p, lang, reviewers, canRun, onMark }) {
  const r = lang === 'hi' ? p.hi_review : p.en_review;
  const [pick, setPick] = useState(r?.by || p.advocate || '');
  const [busy, setBusy] = useState(false);
  useEffect(() => { setPick(r?.by || p.advocate || ''); }, [r?.by, p.advocate]);
  const name = (s) => reviewers.find((x) => x.slug === s)?.name || s;
  const act = async (on) => { setBusy(true); try { await onMark(p.path, lang, pick, on); } finally { setBusy(false); } };
  if (r) return (
    <span className="flex flex-wrap items-center gap-1.5">
      <Pill tone="good" title={`Signed off ${day(r.at)}`}>{lang === 'hi' ? 'Hindi' : 'English'} reviewed · {name(r.by)}</Pill>
      {canRun && <button type="button" disabled={busy} onClick={() => act(false)} className="text-[12px] text-glass-secondary underline">Undo</button>}
    </span>);
  if (!canRun) return <Pill tone="warn">{lang === 'hi' ? 'Hindi' : 'English'} not reviewed</Pill>;
  return (
    <span className="flex flex-wrap items-center gap-1.5">
      <select value={pick} onChange={(e) => setPick(e.target.value)} aria-label={`Who reviewed the ${lang === 'hi' ? 'Hindi' : 'English'} text`}
        className="glass-input min-h-[32px] text-[12px] px-2 max-w-[190px]">
        <option value="">Reviewed by…</option>
        {reviewers.map((x) => <option key={x.slug} value={x.slug}>{x.name}</option>)}
      </select>
      <button type="button" disabled={busy || !pick} onClick={() => act(true)} className="glass-btn min-h-[32px] px-2.5 text-[12px]">Mark {lang === 'hi' ? 'Hindi' : 'English'} reviewed</button>
    </span>);
}

export default function Pages({ siteId, site, canRun }) {
  const [d, setD] = useState(null);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState('');
  const [filter, setFilter] = useState('all');
  const [q, setQ] = useState('');
  const load = useCallback(async () => {
    try { setD(await rpc('api_web_content', { p_site: siteId })); setErr(''); } catch (e) { setErr(e.message); }
  }, [siteId]);
  useEffect(() => { load(); }, [load]);

  const mark = async (path, lang, reviewer, on) => {
    try {
      await rpc('api_web_review_mark', { p_site: siteId, p_path: path, p_lang: lang, p_reviewer: reviewer, p_on: on });
      showToast(on ? `Marked reviewed. The website shows it within 10 minutes${lang === 'hi' ? ', and the Hindi page opens to Google' : ''}.` : 'Sign-off removed', 'success');
      load();
    } catch (e) { showToast(e.message, 'error'); }
  };
  const run = async (jobs, label) => {
    setBusy(label);
    try { const p = await runChecks(siteId, jobs); await load(); showToast(p.length ? p[0] : `${label}: done`, p.length ? 'error' : 'success'); }
    catch (e) { showToast(e.message, 'error'); } finally { setBusy(''); }
  };

  const reviewers = d?.reviewers || [];
  const pages = useMemo(() => (d?.pages || []).filter((p) => {
    if (q && !`${p.path} ${p.title} ${p.area}`.toLowerCase().includes(q.toLowerCase())) return false;
    if (filter === 'en') return !p.en_review;
    if (filter === 'hi') return p.hi_path && !p.hi_review;
    if (filter === 'notindexed') return p.index && p.index.verdict !== 'PASS';
    return true;
  }), [d, q, filter]);

  if (err && !d) return <div role="alert" className="glass-card p-5 text-sm">{err} <button type="button" className="text-[var(--accent)] font-medium ml-2" onClick={load}>Try again</button></div>;
  if (!d) return <div className="glass-card p-5 text-sm text-glass-secondary">Loading…</div>;

  const all = d.pages || [];
  const enDone = all.filter((p) => p.en_review).length, hiAll = all.filter((p) => p.hi_path).length, hiDone = all.filter((p) => p.hi_path && p.hi_review).length;
  const ix = d.index_summary || {}, form = d.form || {}, fr = form.result;
  const formTone = !form.url ? 'muted' : !fr ? 'warn' : fr.ok ? 'good' : 'bad';

  return (
    <div className="flex flex-col gap-5" data-testid="web-pages">
      <div className="grid gap-4" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 210px), 1fr))' }}>
        <div className="glass-card p-4 flex flex-col gap-1"><span className="text-[13px] text-glass-secondary">English pages reviewed</span><span className="text-[26px] font-semibold">{enDone} / {all.length}</span></div>
        {hiAll > 0 && <div className="glass-card p-4 flex flex-col gap-1"><span className="text-[13px] text-glass-secondary">Hindi pages reviewed (open to Google)</span><span className="text-[26px] font-semibold">{hiDone} / {hiAll}</span></div>}
        <div className="glass-card p-4 flex flex-col gap-1"><span className="text-[13px] text-glass-secondary">Indexed by Google</span><span className="text-[26px] font-semibold">{ix.checked ? `${fmt(ix.indexed)} / ${fmt(ix.checked)}` : '—'}</span><span className="text-[12px] text-glass-secondary">URL Inspection, every sitemap page{ix.oldest ? ` · oldest check ${ago(ix.oldest)}` : ''}</span></div>
        <div className="glass-card p-4 flex flex-col gap-1"><span className="text-[13px] text-glass-secondary">Enquiry form</span>
          <span className="text-[20px] font-semibold" style={{ color: TONE[formTone][1] }}>{!form.url ? 'No check set' : !fr ? 'Not checked yet' : fr.ok ? 'Working' : 'Not working'}</span>
          <span className="text-[12px] text-glass-secondary">{fr ? `${fr.ok ? `CRM ${fr.crm}, email alerts ${fr.email}` : fr.detail || `answered ${fr.status}`} · ${ago(fr.at)}` : 'Checked daily at 5:00 AM, no lead is created'}</span></div>
      </div>

      {canRun && <div className="flex flex-wrap gap-2">
        <button type="button" disabled={!!busy} onClick={() => run(['content'], 'Page list')} className="glass-btn-ghost min-h-[36px] px-3 text-[13px]">{busy === 'Page list' ? 'Reading…' : 'Re-read page list'}</button>
        <button type="button" disabled={!!busy} onClick={() => run(['form'], 'Form check')} className="glass-btn-ghost min-h-[36px] px-3 text-[13px]">{busy === 'Form check' ? 'Checking…' : 'Check the form now'}</button>
        <button type="button" disabled={!!busy} onClick={() => run(['index'], 'Index check')} className="glass-btn-ghost min-h-[36px] px-3 text-[13px]">{busy === 'Index check' ? 'Inspecting (up to 2 min)…' : 'Check indexing now'}</button>
      </div>}

      {(d.declines?.length > 0 || ix.problems?.length > 0) && (
        <section className="glass-card p-5" style={{ boxShadow: 'inset 3px 0 0 #A42219' }}>
          <h2 className="m-0 mb-1 text-base font-semibold">Needs attention</h2>
          <p className="m-0 mb-3 text-[13px] text-glass-secondary">Pages losing Google traffic (last 28 days vs the 28 before), and pages Google has not indexed.</p>
          <ul className="m-0 p-0 list-none flex flex-col gap-2">
            {(d.declines || []).map((x) => (
              <li key={`d${x.path}`} className="flex flex-wrap items-center gap-2 text-sm"><Pill tone="bad">Traffic down</Pill><a href={`${site}${x.path.slice(1)}`} target="_blank" rel="noreferrer noopener" className="font-medium hover:underline">{x.path}</a>
                <span className="text-glass-secondary">{x.prev_clicks ? `clicks ${fmt(x.prev_clicks)} → ${fmt(x.clicks)} (${pctDown(x.clicks, x.prev_clicks)}%)` : ''}{x.prev_impressions ? ` · seen ${fmt(x.prev_impressions)} → ${fmt(x.impressions)} (${pctDown(x.impressions, x.prev_impressions)}%)` : ''}</span></li>))}
            {(ix.problems || []).map((x) => (
              <li key={`i${x.path}`} className="flex flex-wrap items-center gap-2 text-sm"><Pill tone="warn">Not indexed</Pill><span className="font-medium">{x.path}</span><span className="text-glass-secondary">{x.coverage || x.verdict}</span>
                {x.link && <a href={x.link} target="_blank" rel="noreferrer noopener" className="text-[var(--accent)] text-[13px]">Open in Search Console</a>}</li>))}
          </ul>
        </section>)}

      <section className="glass-card p-5">
        <h2 className="m-0 mb-1 text-base font-semibold">Content gaps</h2>
        <p className="m-0 mb-3 text-[13px] text-glass-secondary">Google searches the site is shown for, but no page really answers: average position past 20 with 20+ impressions, or a question past position 10. Each is a candidate for a new page or a new section. Brand searches are left out.</p>
        {(d.gaps || []).length ? (
          <div className="overflow-x-auto"><table className="w-full text-sm"><thead><tr className="text-left text-glass-secondary text-[12px]"><th className="py-1.5 pr-3 font-medium">Search</th><th className="py-1.5 pr-3 font-medium text-right">Impressions</th><th className="py-1.5 font-medium text-right">Position</th></tr></thead>
            <tbody>{d.gaps.map((g) => <tr key={g.query} className="border-t border-[var(--hairline)]"><td className="py-1.5 pr-3">{g.query}{g.question && <span className="ml-2"><Pill>question</Pill></span>}</td><td className="py-1.5 pr-3 text-right">{fmt(g.impressions)}</td><td className="py-1.5 text-right">{g.position}</td></tr>)}</tbody></table></div>
        ) : <p className="m-0 text-sm text-glass-secondary">None right now. Search Console data grows as Google shows the site more; this list fills in over the coming weeks.</p>}
      </section>

      <section className="glass-card p-5">
        <div className="flex flex-wrap items-end justify-between gap-3 mb-3">
          <div><h2 className="m-0 mb-1 text-base font-semibold">Pages and advocate review</h2>
            <p className="m-0 text-[13px] text-glass-secondary">{d.index_at ? `${all.length} pages from the website's page list · read ${ago(d.index_at)}` : 'The page list has not been read yet. Use "Re-read page list".'} Pages show "By Legal Justice Group" until an advocate signs off; after sign-off they show "Reviewed by". Hindi pages stay hidden from Google until their Hindi text is signed off.</p></div>
          <div className="flex flex-wrap gap-2">
            <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Find a page" className="glass-input min-h-[36px] px-3 text-[13px] w-[180px]" />
            <select value={filter} onChange={(e) => setFilter(e.target.value)} className="glass-input min-h-[36px] px-2 text-[13px]" aria-label="Show">
              <option value="all">All pages</option><option value="en">English not reviewed</option>{hiAll > 0 && <option value="hi">Hindi not reviewed</option>}<option value="notindexed">Not indexed</option>
            </select>
          </div>
        </div>
        <ul className="m-0 p-0 list-none flex flex-col">
          {pages.map((p) => (
            <li key={p.path} className="py-3 border-t border-[var(--hairline)] flex flex-col gap-1.5">
              <div className="flex flex-wrap items-baseline justify-between gap-2">
                <span className="min-w-0"><a href={`${site}${p.path.slice(1)}`} target="_blank" rel="noreferrer noopener" className="font-medium text-glass-primary hover:underline">{p.title || p.path}</a>
                  <span className="block text-[12px] text-glass-secondary">{p.path} · {p.type}{p.area ? ` · ${p.area}` : ''}{p.updated ? ` · updated ${day(p.updated)}` : ''}{p.advocate ? ` · matter advocate: ${reviewers.find((x) => x.slug === p.advocate)?.name || p.advocate}` : ''}</span></span>
                <span className="flex flex-wrap items-center gap-2 text-[12px] text-glass-secondary">
                  <span>{fmt(p.clicks)} clicks · {fmt(p.impressions)} seen{p.position ? ` · pos ${Number(p.position).toFixed(1)}` : ''}</span>
                  {p.index ? <Pill tone={p.index.verdict === 'PASS' ? 'good' : 'warn'} title={p.index.coverage}>{p.index.verdict === 'PASS' ? 'Indexed' : 'Not indexed'}</Pill> : <Pill>Not checked yet</Pill>}
                </span>
              </div>
              {reviewers.length > 0 && <div className="flex flex-wrap gap-3">
                <Review p={p} lang="en" reviewers={reviewers} canRun={canRun} onMark={mark} />
                {p.hi_path && <Review p={p} lang="hi" reviewers={reviewers} canRun={canRun} onMark={mark} />}
                {p.hi_path && <a href={`${site}${p.hi_path.slice(1)}`} target="_blank" rel="noreferrer noopener" className="text-[12px] text-[var(--accent)] self-center">Read the Hindi page</a>}
              </div>}
            </li>))}
          {!pages.length && <li className="py-3 text-sm text-glass-secondary">No pages match.</li>}
        </ul>
      </section>
    </div>
  );
}
