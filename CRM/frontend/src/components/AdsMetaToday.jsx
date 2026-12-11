import { useMemo, useState } from 'react';
import Icon from './icons';
import { rpc, run, useLoad, Btn } from './adsKit';
import { navigate } from '../utils/route';

// CRM > Meta Ads > Today (migrations 153, 154): the one screen for every day.
//  - what was spent, leads, money left in Meta (and the spending-limit warning);
//  - one budget for all ads, typed as a day, week, month or custom number of days; Meta gets the daily amount (154);
//  - the Daily Lead Analyst's review, its automatic change (with Undo) and what waits for approval (153);
//  - every reel: spend, leads, called, Qualified, on / off;
//  - leads still waiting for a first call;
//  - the automatic money split, pre-graded leads and how much Meta learns from Qualified leads (164).
// Details live one step deeper: Plan (strategy, insights, reports) and Settings (rules, health, setup).

const C = { green: '#1E7B34', red: '#C4261D', amber: '#B25E00', blue: '#0088FF', soft: 'rgba(118,118,128,0.08)', line: 'rgba(118,118,128,0.16)' };
const inr = (v) => (v === null || v === undefined || Number.isNaN(Number(v)) ? '–' : `₹${Math.round(Number(v)).toLocaleString('en-IN')}`);
const compact = (v) => { const n = Number(v) || 0; return n >= 1e5 ? `${(n / 1e5).toFixed(1)}L` : n >= 1e3 ? `${(n / 1e3).toFixed(1)}k` : String(Math.round(n)); };
const num = (v) => Math.round(Number(v) || 0).toLocaleString('en-IN');
const short = (n) => String(n || '').replace(/\s·\s*CRM S\d+$/, '').replace(/^Reel(?: \(IG post\))? \| (?:Persona: [^|]+\| )?/, '').trim();
const hrs = (m) => (m >= 120 ? `${Math.round(m / 60)} h` : `${Math.round(m)} min`);
const PERIODS = [
  { id: 'day', label: 'Daily', per: 'a day', days: 1, presets: [100, 200, 300, 500], step: 10 },
  { id: 'week', label: 'Weekly', per: 'a week', days: 7, presets: [700, 1400, 2100, 3500], step: 50 },
  { id: 'month', label: 'Monthly', per: 'a month', days: 30, presets: [3000, 6000, 9000, 15000], step: 100 },
  { id: 'custom', label: 'Custom', per: 'in all', days: null, presets: [1000, 2000, 3000, 5000], step: 100 },
];
const MONTH = 30;    // a month on this screen (the database uses the same), so ₹3,000 a month is ₹100 a day
const GST = 1.18;   // GST on Meta ad spend in India (the money card uses the same)

async function askAndRun(edge, req, label) {
  return run((async () => {
    const r = await req();
    if (r?.self_approve) {
      for (const id of r.ids || (r.id ? [r.id] : [])) await rpc('api_ads_meta_action_decide', { p_id: id, p_approve: true, p_note: 'Meta Ads > Today' });
      await edge({ jobs: ['meta_actions'] }).catch(() => null);
    }
    return r;
  })(), label);
}

function Stats({ live, b }) {
  const w = live?.wallet || {};
  const today = (live?.campaigns || []).reduce((n, c) => n + Number(c.today || 0), 0);
  const cell = (label, value, sub, tone) => (
    <div className="min-w-0"><div className="text-[11px] text-glass-muted">{label}</div>
      <div className="text-xl font-bold" style={tone ? { color: tone } : undefined}>{value}</div>
      <div className="text-[11px] truncate" style={{ color: tone || undefined }}>{sub}</div></div>);
  return (
    <section className="glass-card p-4 grid grid-cols-3 gap-2" data-testid="today-stats">
      {cell('Spent today', inr(today), (b?.daily || w.daily_budget) ? `of ${inr(b?.daily || w.daily_budget)}` : 'no ads running')}
      {b ? cell('Leads · 14 days', num(b.leads_14d), b.cpl_14d ? `${inr(b.cpl_14d)} each` : '–')
        : cell('Leads · campaign', num((live?.campaigns || []).reduce((n, c) => n + Number(c.meta_leads || 0), 0)), (live?.campaigns || [])[0]?.cpl ? `${inr(live.campaigns[0].cpl)} each` : '–')}
      {cell('Money left', inr(w.available), w.days_left !== null && w.days_left !== undefined ? `≈ ${w.days_left} day${w.days_left === 1 ? '' : 's'}` : '', w.low ? C.amber : undefined)}
    </section>);
}

function MoneyWarning({ w }) {
  const limitFirst = w?.cap_left !== null && w?.cap_left !== undefined && w?.prepaid !== null && w?.prepaid !== undefined && Number(w.cap_left) < Number(w.prepaid);
  if (!w || (!w.low && !limitFirst)) return null;
  const billing = `https://business.facebook.com/billing_hub/payment_settings/?asset_id=${w.account || ''}`;
  return (
    <div role="status" className="rounded-2xl p-3 flex gap-2 items-start text-sm" style={{ background: '#FFF7E8', border: '1px solid #F3D9A4', color: '#7A3E08' }}>
      <Icon name="alert" size={18} />
      <div className="flex-1"><b>{limitFirst ? 'Spending limit almost used.' : 'Money is running low.'}</b>{' '}
        Ads stop in about {w.days_left ?? 0} day{w.days_left === 1 ? '' : 's'}.{' '}
        <a className="underline font-semibold" href={billing} target="_blank" rel="noreferrer">{limitFirst ? 'Raise it in Meta Billing' : 'Add funds in Meta'}</a></div>
    </div>);
}

// ---------------------------------------------------------------- budget
function Budget({ b, edge, reload, live }) {
  const set = b?.set || {};
  const start = set.period && set.amount ? set.period : 'month';
  const [period, setPeriod] = useState(start);
  const [days, setDays] = useState(set.days || 10);
  const P = PERIODS.find((x) => x.id === period);
  const per = period === 'custom' ? Math.max(1, Number(days) || 1) : P.days;
  const fallback = Math.round(((b?.daily || 100) * per) / P.step) * P.step;
  const [amount, setAmount] = useState(set.period === start && set.amount ? Number(set.amount) : fallback);
  const [step, setStep] = useState(0);            // 0 closed, 1 amount, 2 split, 3 review
  const [end, setEnd] = useState(set.end || '');
  const min = Math.ceil(((b?.min_daily || 100) * Math.max(1, (b?.holders || []).length) * per) / P.step) * P.step;
  const max = Math.round(((b?.max_daily || 50000) * per) / P.step) * P.step;
  const sliderMax = Math.min(max, Math.max(min * 10, amount * 2));
  const daily = Math.round(amount / per);
  const cpl = Number(b?.cpl_14d) || 0;
  const w = live?.wallet || {};
  const daysLeft = daily > 0 && w.available !== null && w.available !== undefined ? Math.floor(Number(w.available) / (daily * GST)) : null;
  const pick = (id) => {
    const Q = PERIODS.find((x) => x.id === id); const d = id === 'custom' ? Math.max(1, Number(days) || 10) : Q.days;
    setPeriod(id); setAmount(Math.max(Math.round((daily * d) / Q.step) * Q.step, Q.step));
  };
  const clamp = (v) => Math.max(0, Math.min(max, Math.round(Number(v) || 0)));
  const tooLow = amount < min;
  const changed = Math.round(daily) !== Math.round(Number(b?.daily || 0)) || (end || '') !== (set.end || '');
  const save = () => askAndRun(edge, () => rpc('api_ads_meta_budget_save', { p_period: period, p_amount: amount, p_days: period === 'custom' ? Number(days) : null, p_end: end || null }),
    'Budget saved').then((r) => { if (r) { setStep(0); reload(); } });
  const chip = (on) => ({ borderColor: on ? C.blue : C.line, background: on ? 'rgba(0,136,255,0.10)' : 'transparent', color: on ? '#0A4FB4' : undefined });
  const holders = b?.holders || [];

  return (
    <section className="glass-card p-4 space-y-3" aria-labelledby="bud-h" data-testid="today-budget">
      <div className="flex items-center justify-between"><h3 id="bud-h" className="font-bold text-base">Budget</h3>
        <span className="text-xs text-glass-muted">all ads together</span></div>
      {holders.length === 0 && <div className="text-sm text-glass-muted">No campaign is running, so there is no budget to change. Start one from Plan.</div>}
      {holders.length > 0 && <>
        <div role="radiogroup" aria-label="Budget period" className="grid grid-cols-4 gap-1.5">
          {PERIODS.map((x) => (
            <button key={x.id} type="button" role="radio" aria-checked={period === x.id} onClick={() => pick(x.id)}
              className="min-h-[44px] rounded-xl border text-sm font-semibold" style={chip(period === x.id)}>{x.label}</button>))}
        </div>
        <div className="flex items-baseline gap-2 flex-wrap">
          <label htmlFor="bud-amt" className="text-3xl font-extrabold">₹</label>
          <input id="bud-amt" type="number" inputMode="numeric" min={0} step={P.step} value={amount} disabled={!b?.can_approve}
            onChange={(e) => setAmount(clamp(e.target.value))} className="text-3xl font-extrabold bg-transparent border-b-2 w-36 outline-none"
            style={{ borderColor: tooLow ? C.red : C.line }} aria-describedby="bud-note" data-testid="budget-amount" />
          <span className="text-base font-semibold text-glass-muted">{period === 'custom' ? 'for' : P.per}</span>
          {period === 'custom' && <>
            <input aria-label="Number of days" type="number" min={1} max={365} value={days} onChange={(e) => setDays(Math.max(1, Math.min(365, Number(e.target.value) || 1)))}
              className="glass-input w-20 px-2 py-1.5 text-base" /><span className="text-base font-semibold text-glass-muted">days</span></>}
        </div>
        <input type="range" className="w-full" min={min} max={sliderMax} step={P.step} value={Math.min(Math.max(amount, min), sliderMax)} disabled={!b?.can_approve}
          onChange={(e) => setAmount(Number(e.target.value))} aria-label="Budget amount slider" style={{ accentColor: C.blue, minHeight: 28 }} />
        <div className="flex gap-1.5 flex-wrap">
          {P.presets.filter((v) => v <= max).map((v) => (
            <button key={v} type="button" disabled={!b?.can_approve} onClick={() => setAmount(v)} className="rounded-full border px-3 min-h-[36px] text-sm font-semibold"
              style={{ borderColor: C.line }}>{inr(v)}</button>))}
        </div>
        <div className="rounded-xl p-3 text-sm space-y-1.5" style={{ background: C.soft }} id="bud-note">
          <Row k="Meta gets" v={`${inr(daily)} a day`} />
          <Row k="A busy day can reach" v={inr(daily * 1.75)} />
          <Row k="You pay a month, with 18% GST" v={inr(daily * MONTH * GST)} />
          <Row k="Likely leads a month" v={cpl ? `≈ ${num((daily * MONTH) / cpl)}` : 'after the first leads'} />
          <div className="text-[11px] text-glass-muted">{cpl ? `Leads use your last 14 days: ${inr(cpl)} a lead. ` : ''}Meta may spend up to 75% more on a good day, but a week never goes over 7 days' budget.</div>
          {tooLow && <div className="text-xs font-semibold" style={{ color: C.red }}>Meta needs at least {inr(b.min_daily)} a day for each running budget ({inr(min)} {period === 'custom' ? 'in all' : P.per}).</div>}
        </div>
        {b?.waiting && <div className="text-xs" style={{ color: C.amber }}>A budget change is waiting for approval or for Meta.</div>}
        {b?.can_approve
          ? <Btn className="w-full min-h-[48px]" disabled={tooLow || b?.waiting} onClick={() => setStep(1)} data-testid="budget-review">Review and save</Btn>
          : <div className="text-xs text-glass-muted">Only approvers can change the budget.</div>}
      </>}

      {step > 0 && (
        <div role="dialog" aria-modal="true" aria-label="Change budget" className="fixed inset-0 z-50 flex items-end sm:items-center justify-center p-0 sm:p-4" style={{ background: 'rgba(0,0,0,0.35)' }}
          onClick={(e) => { if (e.target === e.currentTarget) setStep(0); }}>
          <div className="w-full sm:max-w-md max-h-[92vh] overflow-y-auto rounded-t-3xl sm:rounded-3xl p-5 space-y-4" style={{ background: 'var(--glass-bg-solid, #fff)' }}>
            <div className="flex items-center gap-2"><h3 className="font-bold text-lg flex-1">Change budget</h3>
              <button type="button" aria-label="Close" onClick={() => setStep(0)} className="h-11 w-11 rounded-xl flex items-center justify-center" style={{ background: C.soft }}><Icon name="close" size={18} /></button></div>
            <ol className="grid grid-cols-3 gap-1.5" aria-label="Steps">
              {['Amount', 'Split', 'Review'].map((l, i) => (
                <li key={l}><button type="button" onClick={() => setStep(i + 1)} aria-current={step === i + 1 ? 'step' : undefined}
                  className="w-full text-left rounded-xl border px-2.5 py-1.5 min-h-[48px] text-sm font-bold" style={chip(step === i + 1)}>
                  <span className="block text-[11px] font-semibold opacity-80">Step {i + 1}</span>{l}</button></li>))}
            </ol>
            {step === 1 && <div className="space-y-3">
              <div className="text-3xl font-extrabold">{inr(amount)} <span className="text-base font-semibold text-glass-muted">{period === 'custom' ? `for ${days} days` : P.per}</span></div>
              <div className="text-sm text-glass-secondary">Meta gets {inr(daily)} a day. With 18% GST that is about {inr(daily * MONTH * GST)} a month.</div>
              <fieldset className="space-y-2"><legend className="text-sm font-semibold mb-1">Run until</legend>
                <label className="flex items-center gap-2 min-h-[44px] px-3 rounded-xl border text-sm" style={chip(!end)}>
                  <input type="radio" name="bud-end" checked={!end} onChange={() => setEnd('')} /> I stop it</label>
                <label className="flex items-center gap-2 min-h-[44px] px-3 rounded-xl border text-sm flex-wrap" style={chip(!!end)}>
                  <input type="radio" name="bud-end" checked={!!end} onChange={() => setEnd(new Date(Date.now() + 30 * 864e5).toISOString().slice(0, 10))} /> A date
                  {end && <input type="date" aria-label="Last day" className="glass-input px-2 py-1 text-sm ml-auto" value={end} min={new Date().toISOString().slice(0, 10)} onChange={(e) => setEnd(e.target.value)} />}</label>
                {end && <div className="text-[11px] text-glass-muted">The CRM pauses the running campaigns after this day.</div>}
              </fieldset>
              <Btn className="w-full min-h-[48px]" onClick={() => setStep(2)}>Next: split between reels</Btn>
            </div>}
            {step === 2 && <div className="space-y-3">
              <div className="rounded-xl border p-3 text-sm" style={chip(true)}><b>Automatic</b> (recommended at this budget)
                <div className="text-xs mt-1 text-glass-secondary">Meta moves the money to the reel that gets leads. Each morning the Lead Analyst pauses a reel whose called leads keep coming out invalid or not interested, and you can undo it.</div></div>
              {holders.length > 1
                ? <div className="text-sm space-y-1.5">{holders.map((h) => <Row key={h.id} k={h.name} v={`${inr(h.daily)} → ${inr((daily * h.daily) / (b.daily || 1))} a day`} />)}
                    <div className="text-[11px] text-glass-muted">Each ad set keeps its share of the total.</div></div>
                : <div className="text-xs text-glass-muted">A fixed amount per reel needs each reel in its own ad set (Meta has no budget per ad). Ask for that in Plan → Strategy; Meta then learns again for a few days.</div>}
              <Btn className="w-full min-h-[48px]" onClick={() => setStep(3)}>Next: review</Btn>
            </div>}
            {step === 3 && <div className="space-y-3">
              <div className="text-sm space-y-1.5">
                <Row k="Daily budget" v={<><s className="text-glass-muted">{inr(b.daily)}</s> <b>{inr(daily)}</b></>} />
                <Row k="Split" v="Automatic" />
                <Row k="Runs until" v={end ? new Date(end).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' }) : 'You stop it'} />
                <Row k="Money left in Meta" v={<span style={{ color: daysLeft !== null && daysLeft < 7 ? C.amber : undefined }}>{inr(w.available)}{daysLeft !== null ? ` · ${daysLeft} days` : ''}</span>} />
              </div>
              <div className="rounded-xl p-3 text-xs" style={{ background: C.soft }}>
                {b.daily && Math.abs(daily - b.daily) / b.daily >= 0.2 ? 'A change of 20% or more can restart Meta\'s learning for a few days. ' : 'A change under 20% keeps Meta\'s learning. '}
                It goes to Meta within minutes and is read back to confirm.</div>
              <Btn className="w-full min-h-[48px]" disabled={!changed || tooLow} onClick={save} data-testid="budget-save">{changed ? 'Save budget' : 'Nothing changed'}</Btn>
              <button type="button" onClick={() => setStep(0)} className="w-full min-h-[44px] text-sm font-semibold" style={{ color: C.blue }}>Cancel</button>
            </div>}
          </div>
        </div>)}
    </section>);
}
const Row = ({ k, v }) => <div className="flex justify-between gap-3"><span className="text-glass-muted">{k}</span><span className="font-semibold text-right">{v}</span></div>;

// ---------------------------------------------------------------- the Daily Lead Analyst
function Review({ access }) {
  const [t, reload] = useLoad(() => rpc('api_ads_meta_review_today').catch(() => null), [], { refreshMs: 300000 });
  const [open, setOpen] = useState(false);
  const [h, reloadH] = useLoad(() => (open ? rpc('api_ads_meta_reviews', { p_limit: 14 }).catch(() => null) : Promise.resolve(null)), [open]);
  if (!t) return null;
  const r = t.review;
  const undo = (id) => run(rpc('api_ads_meta_review_undo', { p_action: id }), 'Undone: it goes back in Meta within minutes').then(() => { reload(); reloadH(); });
  const start = () => run(rpc('api_ads_meta_review_run'), 'Review started: ready in a few minutes').then(reload);
  return (
    <section className="glass-card p-4 space-y-3" aria-labelledby="rev-h" data-testid="today-review">
      <div className="flex items-center justify-between gap-2"><h3 id="rev-h" className="font-bold text-base">Today's review</h3>
        <span className="text-xs text-glass-muted">Lead Analyst{r ? ` · ${new Date(r.day).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}` : ''}</span></div>
      {!r && <div className="text-sm text-glass-muted">The first review comes at 11:00. {access.can_approve && <button type="button" className="underline font-semibold" onClick={start}>Run it now</button>}</div>}
      {r && <>
        <p className="text-sm leading-relaxed">{r.verdict}</p>
        {(r.cons || []).length > 0 && <div className="space-y-1.5">{r.cons.map((c, i) => (
          <div key={i} className="rounded-xl p-2.5 text-sm" style={{ background: '#FDF0EE' }}><b style={{ color: C.red }}>Not working</b> · {c.point} <span className="text-glass-muted">({c.evidence})</span></div>))}</div>}
        <div className="flex items-center justify-between gap-3 border-t pt-3 text-sm" style={{ borderColor: C.line }}>
          <div className="min-w-0">{r.auto?.action_id
            ? <><b>Paused automatically:</b> {r.auto.ad_name}<div className="text-xs text-glass-muted">{r.auto.reason}</div></>
            : r.auto?.refused ? <><b>Asked you:</b> {r.auto.kind === 'pause' ? 'pause' : 'switch on'} {r.auto.ad_name}<div className="text-xs text-glass-muted">Not automatic: {r.auto.refused}</div></>
            : <b>No automatic change today.</b>}
            {t.waiting > 0 && <div className="text-xs" style={{ color: C.amber }}>{t.waiting} change{t.waiting === 1 ? '' : 's'} wait{t.waiting === 1 ? 's' : ''} for your approval in Settings → Rules</div>}</div>
          <div className="flex gap-2 shrink-0">
            {r.auto?.action_id && access.can_approve && <Btn ghost onClick={() => undo(r.auto.action_id)}>Undo</Btn>}
            <button type="button" className="text-sm font-semibold min-h-[44px] px-1" style={{ color: C.blue }} onClick={() => setOpen((o) => !o)} aria-expanded={open}>{open ? 'Hide' : 'History'}</button>
          </div>
        </div>
      </>}
      {open && h && <div className="space-y-2" data-testid="review-history">
        {(h.reviews || []).filter((x) => x.status === 'ready').map((x) => (
          <details key={x.id} className="rounded-xl p-3 text-sm" style={{ background: C.soft }}>
            <summary className="cursor-pointer font-semibold min-h-[28px]">{new Date(x.day).toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' })}{x.weekly ? ' · weekly' : ''}</summary>
            <p className="mt-2">{x.verdict}</p>
            {(x.pros || []).map((p, i) => <div key={`p${i}`} className="mt-1"><b style={{ color: C.green }}>+</b> {p.point} <span className="text-glass-muted">({p.evidence})</span></div>)}
            {(x.cons || []).map((p, i) => <div key={`c${i}`} className="mt-1"><b style={{ color: C.red }}>−</b> {p.point} <span className="text-glass-muted">({p.evidence})</span></div>)}
            {(x.proposals || []).map((p, i) => <div key={`q${i}`} className="mt-1"><b>Idea:</b> {p.title || p.why}{p.step ? ` · first step: ${p.step}` : ''}</div>)}
            {(x.system || []).map((p, i) => <div key={`s${i}`} className="mt-1"><b>System:</b> {p.problem} · {p.fix}</div>)}
            {x.auto?.action_id && <div className="mt-1 text-xs">Automatic: paused {x.auto.ad_name}{x.undone ? ' · undone' : ''}</div>}
          </details>))}
        {(h.lessons || []).length > 0 && <div className="text-sm"><b>What it has learned</b>
          <ul className="list-disc pl-5 mt-1 space-y-0.5">{h.lessons.slice(0, 8).map((l) => <li key={l.id}>{l.lesson}</li>)}</ul></div>}
      </div>}
    </section>);
}

// ---------------------------------------------------------------- reels
function Reels({ b, access, edge, reload, account, sm }) {
  const reels = b?.reels || [];
  if (!reels.length) return null;
  const flip = (r) => {
    const on = r.status === 'ACTIVE';
    if (on && !window.confirm(`Pause "${short(r.name)}" in Meta?`)) return;
    askAndRun(edge, () => rpc('api_ads_meta_action_request', { p_level: 'ad', p_object_id: r.ad_id, p_kind: on ? 'pause' : 'activate', p_params: {}, p_reason: on ? 'Paused on Meta Ads > Today' : 'Switched on on Meta Ads > Today' }),
      on ? 'Pausing in Meta' : 'Switching on in Meta').then(reload);
  };
  return (
    <section className="glass-card p-4" aria-labelledby="reels-h" data-testid="today-reels">
      <div className="flex items-center justify-between mb-1"><h3 id="reels-h" className="font-bold text-base">Reels in ads</h3><span className="text-xs text-glass-muted">totals for 28 days</span></div>
      {reels.map((r) => {
        const on = r.status === 'ACTIVE';
        const judged = Number(r.called) >= 5;
        const q = Number(r.good) > 0 ? `${num(r.good)} Qualified · ${inr(r.cost_per_good_lead)} each` : judged ? `0 Qualified of ${num(r.called)} called` : `${num(r.called)} called · too early to judge`;
        const leads = Number(r.crm_leads || r.meta_leads || 0);
        const share = r.share_7d === null || r.share_7d === undefined ? null : Math.max(0, Math.min(100, Number(r.share_7d)));
        const stat = (label, value, tone) => (
          <div className="min-w-0 rounded-lg px-2 py-1.5" style={{ background: C.soft }}>
            <div className="text-[10px] uppercase tracking-wide text-glass-muted">{label}</div>
            <div className="text-sm font-bold truncate" style={tone ? { color: tone } : undefined}>{value}</div></div>);
        return (
          <div key={r.ad_id} className="py-3 border-t" style={{ borderColor: C.line, opacity: on ? 1 : 0.6 }} data-testid="reel-row">
            <div className="flex items-center gap-3">
              <div className="flex-1 min-w-0">
                <div className="text-sm font-semibold truncate">
                  <a className="underline decoration-dotted underline-offset-2 hover:decoration-solid" target="_blank" rel="noreferrer"
                    href={r.post || `https://adsmanager.facebook.com/adsmanager/manage/ads?act=${account || ''}&selected_ad_ids=${r.ad_id}`}
                    title={r.post ? 'Open the reel on Instagram' : 'Open the ad in Meta Ads Manager (an ad-only video, not on the profile)'}>{short(r.name)}</a>
                  <span className="text-[11px] font-normal text-glass-muted"> · {r.post ? 'Instagram' : 'Ads Manager'}</span></div>
                <div className="text-xs mt-0.5 font-semibold" style={{ color: !on ? undefined : Number(r.good) > 0 ? C.green : judged ? C.red : C.amber }}>
                  {!on ? (r.paused_by === 'agent' ? 'Paused by the Lead Analyst' : r.paused_by === 'you' ? 'Paused by you' : 'Paused') : q}</div>
              </div>
              {access.can_approve && (
                <button type="button" role="switch" aria-checked={on} aria-label={`${on ? 'Pause' : 'Switch on'} ${short(r.name)}`} disabled={r.waiting} onClick={() => flip(r)}
                  className="shrink-0 w-[52px] h-[32px] rounded-full p-[3px] flex transition-colors disabled:opacity-50"
                  style={{ background: on ? '#34C759' : 'rgba(118,118,128,0.32)', justifyContent: on ? 'flex-end' : 'flex-start' }}>
                  <span className="block w-[26px] h-[26px] rounded-full bg-white shadow" /></button>)}
            </div>
            <div className="grid grid-cols-3 lg:grid-cols-6 gap-1.5 mt-2" data-testid="reel-stats">
              {stat('Spent', inr(r.spend))}
              {stat('Today', inr(r.spend_today))}
              {stat('Leads', num(leads))}
              {stat('Views', compact(r.impressions))}
              {stat('Per lead', leads ? inr(Number(r.spend) / leads) : '–')}
              {stat('Qualified', `${num(r.good)} of ${num(r.called)}`, Number(r.good) > 0 ? C.green : undefined)}
            </div>
            {on && sm?.reels?.[r.ad_id] && (
              <div className="text-[11px] mt-1.5 text-glass-muted" data-testid="reel-money">
                {sm.reels[r.ad_id].judged ? `Judged: ${inr(sm.reels[r.ad_id].measure)} per ${sm.by_good ? 'good lead' : 'lead'}` : 'Not judged yet: needs ₹300 spent and 5 called leads'}
                {(sm.log || []).find((g) => g.object_id === r.ad_id || g.object_id === r.adset_id) ? ` · ${(sm.log || []).find((g) => g.object_id === r.ad_id || g.object_id === r.adset_id).why}` : ''}</div>)}
            {on && share !== null && (
              <div className="mt-2 flex items-center gap-2" title="Share of all ad money spent in the last 7 days">
                <div className="flex-1 h-1.5 rounded-full overflow-hidden" style={{ background: C.line }}>
                  <div className="h-full rounded-full" style={{ width: `${share}%`, background: share < 10 ? C.amber : C.blue }} /></div>
                <span className="text-[11px] text-glass-muted whitespace-nowrap">{share}% of this week's money</span>
              </div>)}
          </div>);
      })}
    </section>);
}

function Smart({ sm, access, reload }) {
  if (!sm) return null;
  const log = (sm.log || []).filter((g) => g.kind !== 'undo').slice(0, 3);
  const undo = (g) => { if (window.confirm('Undo this money change?')) run(rpc('api_ads_meta_alloc_undo', { p_id: g.id }), 'Undone: Meta changes back within minutes').then(reload); };
  const waiting = Number(sm.pregrade?.likely || 0) + Number(sm.pregrade?.nios || 0);
  const t = sm.teach || {};
  return (
    <section className="glass-card p-4 space-y-2" aria-labelledby="smart-h" data-testid="today-smart">
      <div className="flex items-center justify-between gap-2">
        <h3 id="smart-h" className="font-bold text-base">Money split</h3>
        <span className="text-xs text-glass-muted">{sm.on ? 'automatic · daily 11:20' : 'switched off'}</span></div>
      <div className="text-xs text-glass-secondary">
        {sm.by_good ? 'Reels are compared on cost per good lead (Qualified, or NIOS route that is interested).'
          : `Reels are compared on cost per lead until ${num(sm.good_min)} leads are graded good (now ${num(sm.good_all)}).`}
        {' '}A reel is judged after ₹300 spent and 5 called leads. The total never changes.</div>
      {log.length ? log.map((g) => (
        <div key={g.id} className="flex items-start gap-2 text-sm border-t pt-2" style={{ borderColor: C.line }}>
          <div className="min-w-0 flex-1"><div>{g.why}</div>
            <div className="text-[11px] text-glass-muted">{g.day}{g.status ? ` · ${g.status === 'done' ? 'done in Meta' : g.status}` : ''}{g.error ? ` · ${g.error}` : ''}{g.undone ? ' · undone' : ''}</div></div>
          {access.can_approve && g.action_id && !g.undone && ['done', 'approved', 'pending'].includes(g.status) && <Btn ghost onClick={() => undo(g)}>Undo</Btn>}
        </div>)) : <div className="text-sm text-glass-muted">No change yet: no reel is clearly better or worse.</div>}
      {waiting > 0 && (
        <div className="flex items-center justify-between gap-2 border-t pt-2" style={{ borderColor: C.line }}>
          <div className="text-sm">{num(sm.pregrade.likely)} leads look qualified from the form{Number(sm.pregrade.nios) ? ` and ${num(sm.pregrade.nios)} are NIOS route` : ''}: confirm them after the call.</div>
          <Btn onClick={() => navigate('metaads', 'leads')}>Leads</Btn></div>)}
      <div className="text-xs text-glass-muted border-t pt-2" style={{ borderColor: C.line }}>
        Meta learns from Qualified leads: {num(t.sent_28d)} of {num(t.needed)} sent in 28 days{Number(t.sent_28d) >= Number(t.needed) ? ' · enough to switch ads to Meta\'s quality-lead goal' : ''}.</div>
    </section>);
}

function Waiting({ live }) {
  const rows = useMemo(() => (live?.campaigns || []).flatMap((c) => c.latest || []).filter((l) => !l.called_at).sort((a, b) => b.wait_min - a.wait_min), [live]);
  if (!rows.length) return null;
  return (
    <section className="glass-card p-4 space-y-2" aria-labelledby="wait-h" data-testid="today-waiting">
      <h3 id="wait-h" className="font-bold text-base">Waiting for a call</h3>
      {rows.slice(0, 5).map((l, i) => (
        <div key={i} className="flex items-center justify-between gap-3">
          <div className="min-w-0"><div className="text-sm font-semibold truncate">{l.name}</div>
            <div className="text-xs" style={{ color: l.wait_min >= 60 ? C.red : C.amber }}>Waiting {hrs(l.wait_min)}{(l.answers || []).length ? ` · ${(l.answers || []).slice(0, 2).map((x) => x.a).join(' · ')}` : ''}</div></div>
          <Btn onClick={() => navigate('metaads', 'leads', l.lead_id ? { lead: l.lead_id } : {})}>Open</Btn>
        </div>))}
    </section>);
}

export default function AdsMetaToday({ access, edge }) {
  const [live, reloadLive] = useLoad(() => rpc('api_ads_meta_live').catch(() => null), [], { refreshMs: 60000 });
  const [b, reloadB] = useLoad(() => rpc('api_ads_meta_budget').catch(() => null), [], { refreshMs: 60000 });
  const [sm, reloadSm] = useLoad(() => rpc('api_ads_meta_smart').catch(() => null), [], { refreshMs: 300000 });
  const reload = () => { reloadLive(); reloadB(); reloadSm(); };
  return (
    <div className="space-y-3" data-testid="meta-today">
      <Stats live={live} b={b} />
      <MoneyWarning w={live?.wallet} />
      {b && <Budget key={`${b.set?.period}-${b.set?.amount}-${b.daily}`} b={b} live={live} edge={edge} reload={reload} />}
      <Review access={access} />
      <Smart sm={sm} access={access} reload={reload} />
      <Reels b={b} access={access} edge={edge} reload={reload} account={live?.wallet?.account} sm={sm} />
      <Waiting live={live} />
      {!b && live && <div className="text-xs text-glass-muted">The budget and reel numbers appear once the database update for this screen is in.</div>}
    </div>);
}
