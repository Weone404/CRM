import { useCallback, useEffect, useState } from 'react';
import { supabase, SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from '../../backend/supabaseClient';
import { showToast } from '../../utils/toast';
import { navigate, setParams } from '../../utils/route';
import Icon from '../icons';
import { useBrain, CountUp, AgentsView, ActionsView, CompetitorsView, FactsView, SetupView } from './BusinessBrain';

// Google > Websites > <site> > Business Profile (migration 179). LOCKED until connected: only the connect checklist shows
// until the OAuth client is saved, a Google login is signed in, Google has approved the project, this website's profile is
// linked and the first numbers are in. Then: the 4 numbers that matter, drop alerts with the likely cause, search words the
// profile does not cover yet (each one drafts a post), post rhythm, and the core details read-only.
// Posts go live only after a person reads the exact text and the target profile and presses Publish.
// Name, category, address and phone cannot be changed from the CRM (risk of re-verification or suspension).

const REDIRECT = `${SUPABASE_URL}/functions/v1/crm-gbp-oauth`;
const fmt = (n) => (n == null || Number.isNaN(Number(n)) ? '—' : Number(n).toLocaleString('en-IN'));
const pct = (a, b) => (a == null || !Number(b) ? null : Math.round((100 * (Number(a) - Number(b))) / Number(b)));
const daysAgo = (t) => (t ? Math.floor((Date.now() - new Date(t).getTime()) / 86400000) : null);
const day = (d) => (d ? new Date(String(d).length === 10 ? `${d}T00:00:00Z` : d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', timeZone: 'UTC' }) : '');

async function rpc(fn, args) {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data;
}
async function call(fnName, body) {
  const { data } = await supabase.auth.getSession();
  const res = await fetch(`${SUPABASE_URL}/functions/v1/${fnName}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', apikey: SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${data.session?.access_token || ''}` },
    body: JSON.stringify(body),
  });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(out.detail || (res.status === 404 ? 'This Google service is not deployed yet' : `Request failed (${res.status})`));
  return out;
}
const gbpJobs = (jobs) => call('crm-google-business', { jobs });

const RETURN_MSG = {
  connected: ['Google login connected. Checking it with Google now…', 'success'], cancelled: ['Google sign-in was cancelled', 'error'],
  expired: ['That sign-in took too long. Press Sign in with Google again.', 'error'], no_client: ['Save the Google OAuth client under Connections & keys first', 'error'],
  no_refresh_token: ['Google did not give a lasting sign-in. Remove the CRM at myaccount.google.com > Security > Third-party connections, then sign in again.', 'error'],
  redirect_uri_mismatch: ['Google refused the return address. Add it to the OAuth client (step 2), then sign in again.', 'error'],
};

const TONE = { good: ['rgba(30,123,52,0.10)', '#1E7B34'], warn: ['rgba(178,106,0,0.12)', '#8A5300'], bad: ['rgba(192,39,29,0.10)', '#A42219'], muted: ['var(--surface-sunken)', 'var(--label-2)'] };
const Chip = ({ tone = 'muted', children }) => <span className="text-[12px] px-2.5 py-0.5 rounded-full whitespace-nowrap" style={{ background: TONE[tone][0], color: TONE[tone][1] }}>{children}</span>;
const Section = ({ title, hint, action, children }) => (
  <section className="glass-card p-5">
    <div className="flex items-start justify-between gap-3 mb-3">
      <div className="min-w-0"><h2 className="m-0 text-base font-semibold text-glass-primary">{title}</h2>{hint && <p className="m-0 text-[13px] text-glass-secondary">{hint}</p>}</div>
      {action}
    </div>
    {children}
  </section>
);
const Btn = ({ primary, children, ...p }) => <button type="button" className={`${primary ? 'glass-btn' : 'glass-btn-ghost'} min-h-[38px] px-3.5 text-[13px] inline-flex items-center gap-1.5 shrink-0`} {...p}>{children}</button>;

// ---------------------------------------------------------------- locked: the connect checklist
function Locked({ d, busy, run, reload }) {
  const st = Object.fromEntries((d.steps || []).map((s) => [s.key, s]));
  const admin = d.access?.is_admin, canRun = d.access?.can_run;
  const signIn = async () => {
    run('signin', async () => {
      const r = await call('crm-gbp-oauth', { site: d.site.id, label: d.site.name });
      window.location.assign(r.url);
    });
  };
  const link = (id) => run(id, async () => { await rpc('api_gbp_site_link', { p_site: d.site.id, p_location: id, p_on: true }); await reload(); showToast('Linked. Collecting its numbers now…', 'success'); await gbpJobs(['sync']); });
  const copy = () => navigator.clipboard?.writeText(REDIRECT).then(() => showToast('Copied', 'success'), () => {});
  const steps = [
    { k: 'client', title: 'Google sign-in client saved in the CRM', done: st.client?.done,
      body: 'Already used by Google Ads. Saved under Connections & keys.', act: !st.client?.done && admin && <Btn onClick={() => navigate('connections')}>Open Connections & keys</Btn> },
    { k: 'redirect', title: 'Google Cloud allows the CRM to sign in', done: st.signin?.done,
      body: <>
        <span className="block">In Google Cloud › Google Auth Platform › Clients, open the CRM's OAuth client (type "Web application") and add this under Authorized redirect URIs:</span>
        <span className="mt-1.5 flex items-center gap-2 min-w-0"><code className="text-[12px] px-2 py-1 rounded-[8px] bg-[var(--surface-sunken)] truncate">{REDIRECT}</code><Btn onClick={copy}><Icon name="copy" size={13} />Copy</Btn></span>
        <span className="block mt-1.5">Then in Audience, make sure Publishing status is "In production". While it is "Testing", Google ends the sign-in after 7 days.</span>
      </>,
      act: !st.signin?.done && <a className="glass-btn-ghost min-h-[38px] px-3.5 text-[13px] inline-flex items-center gap-1.5 shrink-0" href="https://console.cloud.google.com/auth/clients" target="_blank" rel="noopener noreferrer">Open Google Cloud<Icon name="external" size={13} /></a> },
    { k: 'signin', title: 'Sign in with the Google account that owns or manages this profile', done: st.signin?.done,
      body: 'One tap. Google asks for permission to manage Business Profiles; the CRM keeps the sign-in encrypted.',
      act: !st.signin?.done && (admin ? <Btn primary disabled={!!busy || !st.client?.done} onClick={signIn}>{busy === 'signin' ? 'Opening Google…' : 'Sign in with Google'}</Btn> : <Chip>Admin only</Chip>) },
    { k: 'approval', title: 'Google approves the project for Business Profile data', done: st.approval?.done, wait: st.approval?.wait,
      body: st.approval?.wait ? 'Google still answers with a quota of 0. This clears by itself when Google approves the request. Check again any time.'
        : <>One-time and free: Google's "Application for Basic API Access" form, using the Google Cloud project of the client above. Google says it reviews requests within 14 days.
            {(st.approval?.errors || []).map((e) => <span key={e.label} className="block mt-1 text-[#A42219]">{e.label}: {e.error || e.status}</span>)}</>,
      act: !st.approval?.done && <span className="flex flex-wrap gap-2 justify-end">
        <a className="glass-btn-ghost min-h-[38px] px-3.5 text-[13px] inline-flex items-center gap-1.5" href="https://developers.google.com/my-business/content/prereqs" target="_blank" rel="noopener noreferrer">Google's steps<Icon name="external" size={13} /></a>
        {canRun && st.signin?.done && <Btn disabled={!!busy} onClick={() => run('approval', async () => { const r = await gbpJobs(['discover']); showToast(r.results?.discover?.detail || 'Checked', r.results?.discover?.status === 'ok' ? 'success' : 'error'); })}>{busy === 'approval' ? 'Checking…' : 'Check now'}</Btn>}
      </span> },
    { k: 'link', title: `Link ${d.site.name}'s Business Profile`, done: st.link?.done,
      body: !st.approval?.done ? 'The profiles appear here once Google approves the project.'
        : !(d.choices || []).length ? 'No profile found for this Google login. Sign in with the account that manages this business, or ask its owner to add that account as a manager.'
          : <span className="flex flex-col gap-1.5 mt-1">{d.choices.map((c) => (
            <span key={c.id} className="flex items-center gap-2 min-w-0">
              <span className="min-w-0 flex-1"><span className="block text-glass-primary truncate">{c.title} {c.match && <Chip tone="good">Same website</Chip>}</span><span className="block truncate">{c.address || c.website || ''}</span></span>
              {canRun && <Btn primary={c.match} disabled={!!busy} onClick={() => link(c.id)}>{busy === c.id ? 'Linking…' : 'Link'}</Btn>}
            </span>))}</span> },
    { k: 'data', title: 'First numbers collected', done: st.data?.done,
      body: 'After this the profile updates every night by itself.',
      act: !st.data?.done && st.link?.done && canRun && <Btn primary disabled={!!busy} onClick={() => run('data', async () => { const r = await gbpJobs(['sync']); showToast(r.results?.sync?.detail || 'Collected', r.results?.sync?.status === 'ok' ? 'success' : 'error'); })}>{busy === 'data' ? 'Collecting…' : 'Collect now'}</Btn> },
  ];
  const done = steps.filter((x) => x.done).length;
  const next = steps.find((x) => !x.done);
  return (
    <div className="flex flex-col gap-4" data-testid="gbp-locked">
      <div className="glass-card p-5 flex items-start gap-3" style={{ background: 'rgba(0,122,255,0.05)' }}>
        <span className="h-10 w-10 rounded-[12px] inline-flex items-center justify-center shrink-0 bg-[var(--surface-sunken)] text-glass-secondary"><Icon name="lock" size={19} /></span>
        <div className="min-w-0">
          <div className="text-[15px] font-semibold text-glass-primary">Business Profile is locked until it is connected</div>
          <div className="text-[13px] text-glass-secondary">{done} of {steps.length} done{next ? ` · Next: ${next.title}` : ''}. Nothing here can post or change anything on Google until every step is green.</div>
        </div>
      </div>
      <Section title="Connect Google Business Profile" action={canRun && st.signin?.done ? <Btn disabled={!!busy} onClick={() => run('all', async () => { await gbpJobs(['discover']); })}><Icon name="refresh" size={13} />{busy === 'all' ? 'Checking…' : 'Check all'}</Btn> : null}>
        <ol className="m-0 p-0 list-none">
          {steps.map((x, i) => (
            <li key={x.k} className="flex flex-wrap sm:flex-nowrap items-start gap-3 py-3 border-t border-[var(--hairline)] first:border-t-0" data-step={x.k} data-done={x.done ? '1' : '0'}>
              <span className="mt-0.5 h-6 w-6 rounded-full inline-flex items-center justify-center text-[12px] font-semibold shrink-0"
                style={x.done ? { background: TONE.good[0], color: TONE.good[1] } : x.wait ? { background: TONE.warn[0], color: TONE.warn[1] } : { background: 'var(--surface-sunken)', color: 'var(--label-2)' }}>
                {x.done ? <Icon name="check" size={14} /> : x.wait ? <Icon name="clock" size={13} /> : i + 1}</span>
              <div className="min-w-0 flex-1">
                <div className="text-sm font-medium text-glass-primary">{x.title} {x.wait && <Chip tone="warn">Waiting for Google</Chip>}</div>
                {!x.done && <div className="text-[13px] text-glass-secondary">{x.body}</div>}
              </div>
              {!x.done && x.act}
            </li>))}
        </ol>
      </Section>
    </div>
  );
}

// ---------------------------------------------------------------- unlocked
const METRICS = [['views', 'Profile views'], ['calls', 'Calls'], ['website', 'Website clicks'], ['directions', 'Direction requests']];
const CAUSE = {
  views: 'Fewer people saw the profile on Search and Maps. Usual causes: a recent edit Google is re-checking, a category change, Google editing the profile, seasonality, or stronger nearby competitors. Look at the health check and search words first.',
  calls: 'People still see you but call less. Check the phone number, opening hours and open status, and whether the number answered.',
  website: 'Fewer taps on Website. Check that the link opens fast and works on a phone.',
  directions: 'Fewer people asked for the way. Check the map pin, address and opening hours.',
};

function Alerts({ d }) {
  const w = d.week || {};
  const flags = [];
  for (const [k, label] of METRICS) {
    const cur = Number(w.cur?.[k] || 0), avg = Number(w.base?.[k] || 0) / 4;
    if (avg >= 5 && cur <= avg * 0.7) flags.push({ k, label, cur, avg, c: Math.round((100 * (cur - avg)) / avg) });
  }
  const prof = d.profiles || [];
  const issues = [
    ...prof.filter((p) => p.google_updated).map((p) => `${p.title}: Google changed something on the profile. Accept or reject it in Business Profile.`),
    ...prof.filter((p) => p.open_status && p.open_status !== 'OPEN').map((p) => `${p.title}: marked as ${p.open_status === 'CLOSED_TEMPORARILY' ? 'temporarily closed' : 'closed'}.`),
    ...prof.filter((p) => !p.phone).map((p) => `${p.title}: no phone number, so nobody can tap Call.`),
    ...prof.filter((p) => p.verified === false).map((p) => `${p.title}: not verified.`),
  ];
  if (!flags.length && !issues.length) return <div className="glass-card p-4 text-sm flex items-center gap-2"><Icon name="checkCircle" size={16} /><span>No sudden drop this week ({day(w.from)} – {day(w.to)}) compared with the 4 weeks before.</span></div>;
  return (
    <Section title="Needs attention" hint={`Last 7 days (${day(w.from)} – ${day(w.to)}) against the weekly average of the 4 weeks before. A drop of 30% or more is flagged.`}>
      <ul className="m-0 p-0 list-none flex flex-col gap-3">
        {flags.map((f) => (
          <li key={f.k} className="text-sm"><span className="font-medium text-glass-primary">{f.label} down {Math.abs(f.c)}%</span> <span className="text-glass-secondary">({fmt(f.cur)} vs about {fmt(Math.round(f.avg))} a week)</span>
            <span className="block text-[13px] text-glass-secondary">{CAUSE[f.k]}</span></li>))}
        {issues.map((t) => <li key={t} className="text-sm text-[#A42219]">{t}</li>)}
      </ul>
    </Section>
  );
}

const BUTTONS = [['LEARN_MORE', 'Learn more'], ['CALL', 'Call now'], ['BOOK', 'Book'], ['SIGN_UP', 'Sign up'], ['', 'No button']];
function Composer({ d, draft, onClose, onSent }) {
  const postable = (d.profiles || []).filter((p) => p.can_post !== false);
  const [loc, setLoc] = useState(postable[0]?.id || '');
  const [text, setText] = useState(draft || '');
  const [cta, setCta] = useState('CALL');
  const [url, setUrl] = useState(d.site.url || '');
  const [review, setReview] = useState(false);
  const [busy, setBusy] = useState(false);
  const p = postable.find((x) => x.id === loc);
  const publish = async () => {
    setBusy(true);
    try {
      await rpc('api_gbp_post_create', { p_location: loc, p_summary: text.trim(), p_cta_type: cta || null, p_cta_url: cta && cta !== 'CALL' ? url.trim() : null, p_photo_url: null });
      const r = await gbpJobs(['post']);
      const ok = r.results?.post?.status === 'ok';
      showToast(ok ? 'Sent to Google. Google checks every post before it shows.' : (r.results?.post?.detail || 'Saved; it did not go out yet'), ok ? 'success' : 'error');
      onSent();
    } catch (e) { showToast(e.message, 'error'); }
    setBusy(false);
  };
  if (!postable.length) return <Section title="New post"><p className="m-0 text-sm text-glass-secondary">Google does not allow posts on the linked profile.</p></Section>;
  const field = 'glass-input min-h-[40px] px-3 text-sm w-full';
  return (
    <Section title={review ? 'Check before it goes live' : 'New post'} hint={review ? 'This exact text goes on Google, on the profile below.' : 'Say something true and useful. Check every word before publishing.'}
      action={<Btn onClick={onClose}>Cancel</Btn>}>
      {!review ? (
        <div className="grid gap-2.5">
          {postable.length > 1 && <label className="text-[13px] text-glass-secondary flex flex-col gap-1">Profile
            <select className={field} value={loc} onChange={(e) => setLoc(e.target.value)}>{postable.map((x) => <option key={x.id} value={x.id}>{x.title}</option>)}</select></label>}
          <label className="text-[13px] text-glass-secondary flex flex-col gap-1">Text ({text.trim().length} / 1,500)
            <textarea className="glass-input px-3 py-2 text-sm" rows={5} maxLength={1500} value={text} onChange={(e) => setText(e.target.value)} /></label>
          <div className="grid gap-2.5 sm:grid-cols-2">
            <label className="text-[13px] text-glass-secondary flex flex-col gap-1">Button
              <select className={field} value={cta} onChange={(e) => setCta(e.target.value)}>{BUTTONS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
            {cta && cta !== 'CALL' && <label className="text-[13px] text-glass-secondary flex flex-col gap-1">Button link
              <input className={field} value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://" /></label>}
          </div>
          <div><Btn primary disabled={!text.trim() || !loc || (cta && cta !== 'CALL' && !/^https:\/\//.test(url.trim()))} onClick={() => setReview(true)}>Review</Btn></div>
        </div>
      ) : (
        <div className="grid gap-3">
          <div className="text-[13px] text-glass-secondary">Profile: <span className="text-glass-primary font-medium">{p?.title}</span>{p?.address ? ` · ${p.address}` : ''}</div>
          <p className="m-0 text-sm whitespace-pre-wrap rounded-[12px] p-3 bg-[var(--surface-sunken)] text-glass-primary">{text.trim()}</p>
          <div className="text-[13px] text-glass-secondary">Button: {BUTTONS.find(([k]) => k === cta)?.[1]}{cta && cta !== 'CALL' ? ` → ${url.trim()}` : cta === 'CALL' ? ' (the profile’s own phone number)' : ''}</div>
          <div className="flex gap-2"><Btn primary disabled={busy} onClick={publish}>{busy ? 'Publishing…' : 'Publish to Google'}</Btn><Btn disabled={busy} onClick={() => setReview(false)}>Edit</Btn></div>
        </div>
      )}
    </Section>
  );
}

function Unlocked({ d, reload }) {
  const [draft, setDraft] = useState(null);
  const t = d.totals || {}, pv = d.prev || {};
  const canRun = d.access?.can_run;
  const prof = d.profiles || [];
  const main = prof[0];
  const write = (k) => {
    const name = main?.title || d.site.name;
    setDraft(`Looking for ${k}? At ${name}, our team can answer your questions about ${k} and explain the next steps. Call us or visit to talk to us directly.`);
    window.scrollTo({ top: 0, behavior: 'smooth' });
  };
  const lastPost = prof.map((p) => p.last_post).filter(Boolean).sort().pop();
  const since = daysAgo(lastPost);
  const posts28 = prof.reduce((a, p) => a + Number(p.posts_28 || 0), 0);
  const rhythm = since == null ? ['No post yet', 'bad'] : since > 14 ? [`Last post ${since} days ago`, 'bad'] : since > 7 ? [`Last post ${since} days ago`, 'warn'] : [`Last post ${since === 0 ? 'today' : `${since} days ago`}`, 'good'];
  const rv = d.reviews || {};
  return (
    <div className="flex flex-col gap-4" data-testid="gbp-unlocked">
      {draft != null && <Composer d={d} draft={draft} onClose={() => setDraft(null)} onSent={() => { setDraft(null); reload(); }} />}
      <div className="grid gap-3" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))' }}>
        {METRICS.map(([k, label], i) => {
          const c = pct(t[k], pv[k]);
          return (
            <div key={k} className="glass-card p-4 gbp-rise" style={{ animationDelay: `${i * 70}ms` }}>
              <div className="text-[12px] text-glass-secondary">{label}</div>
              <div className="text-[30px] font-semibold leading-tight tracking-tight tabular-nums text-glass-primary"><CountUp value={t[k]} /></div>
              <div className="text-[12px]" style={{ color: c == null || c === 0 ? 'var(--label-2)' : c > 0 ? '#1E7B34' : '#A42219' }}>{c == null ? 'no earlier data' : c === 0 ? 'same as before' : `${c > 0 ? '↑' : '↓'} ${Math.abs(c)}% vs the 28 days before`}</div>
            </div>);
        })}
      </div>
      <Alerts d={d} />
      <Section title="Search words the profile does not cover yet" hint={d.keywords_month ? `Searches that showed the profile in ${new Date(`${d.keywords_month}T00:00:00Z`).toLocaleDateString('en-IN', { month: 'long', year: 'numeric', timeZone: 'UTC' })} with a word that is not in its name, categories, description or recent posts.` : 'Google gives search words month by month.'}>
        {!(d.gaps || []).length ? <p className="m-0 text-sm text-glass-secondary">{d.keywords_month ? 'Every searched word is already covered.' : 'No search words from Google yet.'}</p> : (
          <ul className="m-0 p-0 list-none">
            {d.gaps.map((g) => (
              <li key={g.k} className="flex items-center gap-3 py-2 border-t border-[var(--hairline)] first:border-t-0">
                <span className="min-w-0 flex-1"><span className="block text-sm text-glass-primary truncate">{g.k}</span><span className="block text-[12px] text-glass-secondary">{g.v != null ? `${fmt(g.v)} searches` : `fewer than ${fmt(g.below)} searches`}</span></span>
                {canRun && <Btn onClick={() => write(g.k)}>Draft post</Btn>}
              </li>))}
          </ul>)}
        <p className="m-0 mt-2 text-[12px] text-glass-secondary">Only use a word if the business really offers it. To cover it for good, add it truthfully to the description or services in Business Profile.</p>
      </Section>
      <Section title="Post rhythm" hint={`${fmt(posts28)} live post${posts28 === 1 ? '' : 's'} in the last 28 days. Aim for at least one a week.`} action={<span className="flex items-center gap-2"><Chip tone={rhythm[1]}>{rhythm[0]}</Chip>{canRun && <Btn primary onClick={() => setDraft('')}>New post</Btn>}</span>}>
        {(d.recent_posts || []).length ? <ul className="m-0 p-0 list-none">{d.recent_posts.map((p) => (
          <li key={`${p.location_id}${p.created_at}`} className="py-2 border-t border-[var(--hairline)] first:border-t-0 text-sm">
            <span className="text-[12px] text-glass-secondary">{day(p.created_at)} · {p.state === 'LIVE' ? 'Live' : p.state === 'REJECTED' ? 'Rejected by Google' : 'Being checked'}</span>
            <span className="block text-glass-primary line-clamp-2">{p.summary}</span></li>))}</ul>
          : <p className="m-0 text-sm text-glass-secondary">No post on the profile yet.</p>}
      </Section>
      <Section title="Reviews" hint={`${fmt(rv.new_28)} new in the last 28 days (${fmt(rv.new_prev)} the 28 before) · ${fmt(rv.low_28)} of them 1 to 3 stars · ${fmt(rv.unreplied)} without a reply. Replies are written outside the CRM.`}
        action={<Btn onClick={() => navigate('gbp', 'reviews', { p: main?.id })}>All reviews</Btn>} />
      <Section title="Core details" hint="Read-only. The CRM never changes these: an edit to name, category, address or phone can send the profile back to verification. Change them only in Business Profile, after a risk check."
        action={<Btn onClick={() => navigate('gbp', 'health', { p: main?.id })}>Health check</Btn>}>
        {prof.map((p) => (
          <dl key={p.id} className="m-0 grid gap-x-4 gap-y-1.5 text-sm py-2 border-t border-[var(--hairline)] first:border-t-0" style={{ gridTemplateColumns: 'minmax(90px, max-content) 1fr' }}>
            {[['Name', p.title], ['Main category', p.category], ['Address', p.address], ['Phone', p.phone], ['Website', p.website]].map(([k, v]) => (
              <div key={k} className="contents"><dt className="text-glass-secondary inline-flex items-center gap-1"><Icon name="lock" size={12} />{k}</dt><dd className="m-0 text-glass-primary break-words">{v || '—'}</dd></div>))}
            {p.maps_uri && <div className="contents"><dt /><dd className="m-0"><a href={p.maps_uri} target="_blank" rel="noopener noreferrer" className="text-[13px] text-[var(--accent)]">Open on Google Maps</a></dd></div>}
          </dl>))}
      </Section>
    </div>
  );
}

// ---------------------------------------------------------------- the tab
const tabCache = new Map();
const VIEWS = [['overview', 'Overview'], ['actions', 'Actions'], ['agents', 'Agents'], ['competitors', 'Competitors'], ['facts', 'Business facts'], ['setup', 'Setup']];
function Team({ siteId, view, overview }) {
  const { d, err, load } = useBrain(siteId);
  const v = VIEWS.some(([k]) => k === view) ? view : 'overview';
  const open = (d?.actions || []).filter((a) => a.status === 'proposed').length;
  return (
    <div className="flex flex-col gap-4">
      <div role="tablist" aria-label="Business Profile sections" className="inline-flex flex-wrap self-start p-0.5 rounded-[10px] bg-[var(--surface-sunken)]">
        {VIEWS.map(([k, l]) => (
          <button key={k} role="tab" aria-selected={v === k} type="button" onClick={() => navigate('website', 'gbp', { site: siteId, v: k === 'overview' ? undefined : k })}
            className={`min-h-[34px] px-3 rounded-[8px] text-[13px] ${v === k ? 'bg-white shadow-sm font-semibold text-glass-primary' : 'text-glass-secondary'}`}>{l}{k === 'actions' && open ? ` ${open}` : ''}</button>))}
      </div>
      {v === 'overview' && overview}
      {v !== 'overview' && err && !d && <div role="alert" className="glass-card p-5 text-sm">{/api_gbp_brain/.test(err) ? 'The agent team needs database update 183 first.' : err}</div>}
      {v !== 'overview' && !d && !err && <div className="glass-card p-5 text-sm text-glass-secondary">Loading…</div>}
      {d && !d.denied && v === 'actions' && <ActionsView d={d} reload={load} />}
      {d && !d.denied && v === 'agents' && <AgentsView d={d} reload={load} />}
      {d && !d.denied && v === 'competitors' && <CompetitorsView d={d} reload={load} />}
      {d && !d.denied && v === 'facts' && <FactsView d={d} reload={load} />}
      {d && !d.denied && v === 'setup' && <SetupView d={d} reload={load} placeId={d.me?.place_id} />}
    </div>
  );
}

export default function BusinessProfileTab({ siteId, returned, view }) {
  const [d, setD] = useState(tabCache.get(siteId) || null);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState('');
  const load = useCallback(async () => {
    try { const r = await rpc('api_gbp_site', { p_site: siteId }); tabCache.set(siteId, r); setD(r); setErr(''); } catch (e) { setErr(e.message); }
  }, [siteId]);
  const run = useCallback(async (key, fn) => {
    setBusy(key);
    try { await fn(); } catch (e) { showToast(e.message, 'error'); }
    await load(); setBusy('');
  }, [load]);
  useEffect(() => { load(); }, [load]);
  // Back from Google's sign-in page: say what happened, then check the new login and collect at once.
  useEffect(() => {
    if (!returned) return;
    const [msg, tone] = RETURN_MSG[returned] || [`Google sign-in did not finish (${returned})`, 'error'];
    showToast(msg, tone);
    setParams({ gbp: undefined });
    if (returned === 'connected') run('approval', async () => { await gbpJobs(['discover']); await gbpJobs(['sync']).catch(() => {}); });
  }, [returned, run]);
  if (err && !d) return <div role="alert" className="glass-card p-5 text-sm">{/function .*api_gbp_site/i.test(err) ? 'Business Profile needs database update 179 first.' : err}</div>;
  if (!d) return <div className="glass-card p-5 text-sm text-glass-secondary">Loading…</div>;
  if (d.denied) return <div className="glass-card p-5 text-sm text-glass-secondary">You do not have access to Google Business Profile. An Admin can give it.</div>;
  return d.unlocked ? <Team siteId={d.site.id} view={view} overview={<Unlocked d={d} reload={load} />} /> : <Locked d={d} busy={busy} run={run} reload={load} />;
}
