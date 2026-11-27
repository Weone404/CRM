// The call flow inside every lead window (website, JustDial, walk-in, Meta, Google).
//   Banner: where the lead stands now (or will stand after Save).
//   Step 1 What happened? · Step 2 Their answer · Step 3 Next step.  "Add details" (student, demo, notes) stays folded.
// Saves through api_lead_outcome (migration 151). That one call logs the call, plans the retry or call-back on Today and
// Tasks, closes or reopens the lead, tells Meta (Disqualified / Interested) through the existing queue, keeps invalid
// leads out of Google uploads and WhatsApp, and adds the result to the lead-quality summary the AI agents read.
// The parent renders the Save bar: it gets { canSave, busy, label, summary } through onStatus and calls ref.save(goNext).
import { forwardRef, useCallback, useEffect, useImperativeHandle, useMemo, useState } from 'react';
import Icon from '../icons';
import { rpc } from '../adsKit';
import { showToast } from '../../utils/toast';
import DateTimePicker, { Chip } from './DateTimePicker';
import { DemoBooking, NotesBox, StudentCard, payloadOf, profileOf, saveWorkspace, setDemoStatus, EMPTY_PROFILE } from './LeadPlanner';
import { toIso, whenIso, whenPicked } from '../../utils/leadPlan';
import './leads.css';

const RESULTS = [
  ['talked', 'Talked', 'We spoke', 'chat', '#34C759'],
  ['no_answer', 'No answer', 'Rang, no pick-up', 'phone', '#FF9500'],
  ['busy', 'Busy / off', 'Busy or switched off', 'ban', '#FF9500'],
  ['later', 'Call later', 'They asked for a time', 'clock', '#AF52DE'],
  ['wrong_number', 'Wrong number', 'Not this person', 'xCircle', '#FF3B30'],
  ['not_enquired', 'Says not enquired', 'Never filled a form', 'alert', '#FF3B30'],
];
const ANSWERS = [['interested', 'Interested', '#34C759'], ['not_interested', 'Not interested', '#FF3B30'], ['thinking', 'Thinking', '#007AFF']];
const COURSES = [['CPL', 'CPL'], ['PPL', 'PPL'], ['Flying', 'Flying only']];
const REASONS = {
  aviation: ['Fees too high', 'Too far', 'Timing', 'Just exploring', 'Joined elsewhere', 'Other course'],
  charter: ['Price too high', 'Dates changed', 'Booked elsewhere', 'Just checking', 'Trip cancelled', 'Other'],
};
const RED = ['#A42219', '#FDEDEC'], ORANGE = ['#8A4B00', '#FFF4E5'], BLUE = ['#0A57B5', '#EAF2FD'], GREEN = ['#17662F', '#E9F7EE'], GREY = ['#48484A', '#F2F2F4'];

const ago = (m) => (m == null ? '' : m < 60 ? `${m} min` : m < 1440 ? `${Math.round(m / 60)} h` : `${Math.round(m / 1440)} d`);
const resultOf = (k) => RESULTS.find(([x]) => x === k);
const isInvalid = (d) => d.result === 'wrong_number' || (d.result === 'not_enquired' && d.family === false);
const needsAnswer = (d) => d.result === 'talked' || (d.result === 'not_enquired' && d.family === true);
const retryAt = (st) => {
  const gaps = st?.retry?.gaps_hours || [2, 24];
  const h = Number(gaps[Math.min(st?.attempts || 0, gaps.length - 1)] ?? 24);
  return new Date(Date.now() + h * 3600000).toISOString();
};

// The banner: the lead now, or what Save will make it.
function bannerOf(st, d, isCharter) {
  const max = st?.retry?.max_attempts || 3;
  if (d.result) {
    if (isInvalid(d)) return [RED, d.result === 'wrong_number' ? 'Invalid · wrong number' : 'Invalid · never enquired', 'Out of counts, Today and WhatsApp'];
    if (d.result === 'not_enquired' && d.family == null) return [RED, 'Says not enquired', 'Check who filled the form'];
    if (d.result === 'no_answer' || d.result === 'busy') {
      const n = (st?.attempts || 0) + 1;
      return n >= max ? [GREY, `Unreachable after ${max} tries`, 'Closes now · reopens if they enquire again'] : [ORANGE, `Not reachable · try ${n} of ${max}`, `Next try ${whenIso(d.next?.date ? toIso(d.next.date, d.next.time) : retryAt(st))}`];
    }
    if (d.result === 'later') return [BLUE, 'Call back', d.next?.date ? whenPicked(d.next.date, d.next.time) : 'Pick a time'];
    if (d.answer === 'interested') return [GREEN, `Interested${d.course && !isCharter ? ` · ${d.course}` : ''}`, d.family ? 'Form filled by family · noted' : 'Next: demo or follow-up'];
    if (d.answer === 'not_interested') return [RED, `Not interested${d.reason ? ` · ${d.reason}` : ''}`, 'Closes the lead'];
    if (d.answer === 'thinking') return [BLUE, 'Thinking it over', d.next?.date ? whenPicked(d.next.date, d.next.time) : 'Pick when to check back'];
    return [BLUE, 'Talked', d.family ? 'Form filled by family · noted' : 'Pick their answer'];
  }
  if (!st) return [GREY, 'Loading…', ''];
  const next = st.next_at ? `Next: ${whenIso(st.next_at, st.next_has_time)}` : '';
  switch (st.state) {
    case 'invalid': return [RED, `Invalid · ${st.invalid_reason === 'wrong_number' ? 'wrong number' : st.invalid_reason === 'not_enquired' ? 'never enquired' : st.invalid_reason || ''}`, 'Reopens if they enquire again'];
    case 'customer': return [GREEN, st.label || (isCharter ? 'Booking confirmed' : 'Admission done'), ''];
    case 'not_interested': return [RED, `Not interested${st.lost_reason ? ` · ${st.lost_reason}` : ''}`, 'Closed'];
    case 'unreachable': return [GREY, `Unreachable after ${max} tries`, 'Reopens if they enquire again'];
    case 'not_reachable': return [ORANGE, `Not reachable · ${st.attempts} of ${max} tries`, next];
    case 'callback': return [BLUE, 'Call back', next];
    case 'interested': return [GREEN, st.label || 'Interested', next || 'No next step yet'];
    case 'contacted': return [BLUE, 'Contacted', next];
    default: return [ORANGE, 'New lead · not called yet', `Waiting ${ago(st.age_min)}`];
  }
}

function Step({ n, title, done, summary, onChange, children }) {
  if (done) {
    return (
      <button type="button" className="lw-done" onClick={onChange}>
        <span className="lw-n lw-n-on"><Icon name="check" size={12} /></span>
        <span className="min-w-0 flex-1 text-left"><span className="block text-[12px] text-glass-muted">{title}</span><span className="block text-[15px] font-semibold text-glass-primary truncate">{summary}</span></span>
        <span className="lp-link">Change</span>
      </button>
    );
  }
  return (
    <section className="lp-section lp-reveal" aria-label={title}>
      <header className="flex items-center gap-2.5 mb-3"><span className="lw-n">{n}</span><h3 className="text-[16px] font-bold text-glass-primary">{title}</h3></header>
      {children}
    </section>
  );
}

const EMPTY = { result: null, family: null, answer: null, course: null, reason: null, next: null, plan: null };

const LeadWork = forwardRef(function LeadWork({ kind, id, isCharter = false, source = 'other', canEdit = true, lastNote, ws, reloadWs, onStatus, onSaved }, ref) {
  const [st, setSt] = useState(null);
  const [d, setD] = useState(EMPTY);
  const [step, setStep] = useState('call');
  const [profile, setProfile] = useState(EMPTY_PROFILE);
  const [profileDirty, setProfileDirty] = useState(false);
  const [demo, setDemo] = useState(null);
  const [note, setNote] = useState('');
  const [details, setDetails] = useState(false);
  const [busy, setBusy] = useState(false);

  const loadState = useCallback(async () => { try { setSt(await rpc('api_lead_outcome_state', { p_kind: kind, p_id: id })); } catch (e) { showToast(e.message, 'error'); } }, [kind, id]);
  useEffect(() => { setSt(null); setD(EMPTY); setStep('call'); loadState(); }, [loadState]);
  useEffect(() => { if (ws && !profileDirty) setProfile(profileOf(ws)); }, [ws]); // eslint-disable-line react-hooks/exhaustive-deps

  const set = (patch, to) => { setD((x) => ({ ...x, ...patch })); if (to) setStep(to); };
  const pickResult = (k) => {
    const base = { ...EMPTY, result: k };
    if (k === 'talked') { setD(base); setStep('answer'); }
    else if (k === 'not_enquired') { setD(base); setStep('family'); }
    else { setD(base); setStep('next'); }
  };
  const max = st?.retry?.max_attempts || 3;
  const lastTry = (d.result === 'no_answer' || d.result === 'busy') && (st?.attempts || 0) + 1 >= max;
  const invalid = isInvalid(d);
  const reasons = REASONS[isCharter ? 'charter' : 'aviation'];
  const openFollowup = useMemo(() => (ws?.followups || []).find((f) => !f.done), [ws]);

  // what is still missing before Save (null = ready)
  const missing = (() => {
    if (!d.result) return null;
    if (d.result === 'not_enquired' && d.family == null) return 'Answer: could someone else have filled it?';
    if (needsAnswer(d) && !d.answer) return 'Pick their answer';
    if (d.answer === 'interested' && !isCharter && !d.course) return 'Pick the course';
    if (d.answer === 'not_interested' && !d.reason) return 'Pick why';
    if ((d.result === 'later' || d.answer === 'thinking') && !d.next?.date) return 'Pick when to call back';
    if (d.answer === 'interested' && !d.next?.date && !demo?.ready && !(ws?.demos || []).some((x) => x.status === 'scheduled')) return 'Book a demo or set the follow-up call';
    if (invalid && !st?.can_invalid) return 'Marking Invalid needs permission from Admin';
    if (demo && !demo.ready) return 'Finish the demo steps (or cancel the demo)';
    return null;
  })();
  const extra = payloadOf({ profile, profileDirty: profileDirty && !isCharter, connect: null, demo: isCharter ? null : demo, note });
  const detailsOnly = !d.result && Object.keys(extra).length > 0;
  const canSave = canEdit && !busy && !missing && (Boolean(d.result) || detailsOnly) && !(demo && !demo.ready);
  const label = invalid ? 'Mark Invalid' : lastTry ? 'Save · close as Unreachable' : 'Save';
  const summary = d.result ? (missing || bannerOf(st, d, isCharter)[1]) : detailsOnly ? 'Will save: details' : 'Pick what happened on the call';

  useEffect(() => { onStatus?.({ canSave, busy, label, summary, dirty: Boolean(d.result) || detailsOnly, missing }); }, [canSave, busy, label, summary, d.result, detailsOnly, missing]); // eslint-disable-line react-hooks/exhaustive-deps

  const save = async (goNext) => {
    if (!canSave) { if (missing) showToast(missing, 'error'); return false; }
    setBusy(true);
    try {
      if (d.result) {
        const p = { result: d.result, ...(d.result === 'not_enquired' ? { filled_by_family: d.family === true } : {}),
          ...(d.answer ? { answer: d.answer } : {}), ...(d.course ? { course: d.course } : {}), ...(d.reason ? { reason: d.reason } : {}),
          ...(d.next?.date ? { next: { at: toIso(d.next.date, d.next.time), has_time: Boolean(d.next.time), reason: d.next.reason || '' } } : {}),
          ...(extra.demo ? { demo: extra.demo } : {}), ...(extra.profile ? { profile: extra.profile } : {}), ...(extra.note ? { note: extra.note } : {}) };
        const s = await rpc('api_lead_outcome', { p_kind: kind, p_id: id, p_data: p });
        setSt(s);
        showToast(invalid ? 'Marked Invalid' : `Saved · ${bannerOf(s, EMPTY, isCharter)[1]}`, 'success');
      } else {
        await saveWorkspace(kind, id, extra);
        showToast('Details saved', 'success');
      }
      setD(EMPTY); setStep('call'); setDemo(null); setNote(''); setProfileDirty(false);
      await reloadWs?.();
      onSaved?.(goNext);
      return true;
    } catch (e) { showToast(e.message, 'error'); return false; } finally { setBusy(false); }
  };
  useImperativeHandle(ref, () => ({ save }));

  const [tone, title, sub] = bannerOf(st, d, isCharter);
  const r = resultOf(d.result);
  const stepIdx = { call: 0, family: 1, answer: 1, next: 2 }[step];

  // what Save does outside this window (shown before saving, so nobody is surprised)
  const effects = [];
  if (invalid) {
    if (kind === 'ads' && source === 'meta') effects.push(['Meta is told “Disqualified”', 'so the ad finds fewer leads like this']);
    if (kind === 'ads' && source === 'google') effects.push(['Not uploaded to Google', 'kept out of conversions']);
    effects.push(['WhatsApp stops', 'no automatic messages to this number']);
    effects.push(['Counted as an invalid lead', 'per ad and campaign, for the AI agents']);
  } else if (d.answer === 'not_interested') {
    if (kind === 'ads' && source === 'meta') effects.push(['Meta is told “Disqualified”', 'the reason stays in the CRM']);
    effects.push([`Reason “${d.reason || '…'}” counted`, 'per ad and campaign, for the AI agents']);
  } else if (d.answer === 'interested') {
    if (kind === 'ads' && source === 'meta') effects.push(['Meta is told “Interested”', '“Qualified” follows when eligibility is checked']);
    effects.push(['On Today and Tasks', 'at the follow-up or demo time']);
  } else if (d.result && !lastTry) effects.push(['On Today and Tasks', 'it comes back on its own at that time']);
  if (lastTry) effects.push(['Leaves Today', 'reopens on its own if they call or enquire again']);

  const nextPicker = (t, optional) => (
    <div className="space-y-2">
      <div className="lp-sublabel">{t}{optional && <span className="text-glass-muted font-normal"> (optional)</span>}</div>
      <DateTimePicker value={d.next || { date: '', time: '' }} label={t} onChange={(v) => set({ next: { ...(d.next || {}), ...v } })} />
      {d.next?.date && <button type="button" className="lp-link" onClick={() => set({ next: null })}>Clear</button>}
    </div>
  );

  return (
    <div className="space-y-3" data-testid="lead-work">
      <div className="lw-banner" style={{ color: tone[0], background: tone[1] }} role="status" data-testid="lead-banner">
        <span className="lw-dot" style={{ background: tone[0] }} />
        <span className="min-w-0 flex-1"><span className="block text-[15px] font-bold leading-tight">{title}</span>
          {sub && <span className="block text-[12px] font-medium opacity-85 truncate">{sub}</span>}</span>
        {d.result && <span className="lw-tag">Not saved yet</span>}
      </div>

      {canEdit && <>
        <ol className="lp-steps" aria-label="Steps">
          {['Call', 'Their answer', 'Next step'].map((n, i) => <li key={n} data-on={stepIdx > i || undefined} data-cur={stepIdx === i || undefined}><span>{stepIdx > i ? '✓' : i + 1}</span>{n}</li>)}
        </ol>

        <Step n={1} title="What happened?" done={step !== 'call' && Boolean(r)} summary={r?.[1]} onChange={() => setStep('call')}>
          <div className="grid grid-cols-2 sm:grid-cols-3 gap-2" role="group" aria-label="What happened">
            {RESULTS.map(([k, l, s, ic, c]) => (
              <button key={k} type="button" className="lw-opt" aria-pressed={d.result === k} style={d.result === k ? { borderColor: c, background: `${c}14` } : undefined} onClick={() => pickResult(k)}>
                <span className="lw-opt-ico" style={{ color: c, background: `${c}1F` }}><Icon name={ic} size={17} /></span>
                <span className="min-w-0"><span className="block text-[14px] font-semibold text-glass-primary leading-tight">{l}</span><span className="block text-[11px] text-glass-muted leading-tight">{s}</span></span>
              </button>
            ))}
          </div>
        </Step>

        {step === 'family' && (
          <Step n={2} title="They say they never enquired">
            <p className="text-[14px] text-glass-secondary mb-3">Could a family member or friend have filled the form for them?</p>
            <div className="grid sm:grid-cols-2 gap-2">
              <button type="button" className="lw-opt" onClick={() => set({ family: true }, 'answer')}>
                <span className="lw-opt-ico" style={{ color: '#34C759', background: '#34C7591F' }}><Icon name="team" size={17} /></span>
                <span><span className="block text-[14px] font-semibold text-glass-primary">Yes, someone else filled it</span><span className="block text-[11px] text-glass-muted">Keep the lead, note it, continue the talk</span></span>
              </button>
              <button type="button" className="lw-opt" onClick={() => set({ family: false }, 'next')}>
                <span className="lw-opt-ico" style={{ color: '#FF3B30', background: '#FF3B301F' }}><Icon name="ban" size={17} /></span>
                <span><span className="block text-[14px] font-semibold text-glass-primary">No, nobody enquired</span><span className="block text-[11px] text-glass-muted">Mark the lead Invalid</span></span>
              </button>
            </div>
          </Step>
        )}
        {d.result === 'not_enquired' && d.family != null && step !== 'family' && step !== 'call' && (
          <Step title="Did someone else fill it?" done summary={d.family ? 'Yes, family or friend' : 'No, nobody enquired'} onChange={() => setStep('family')} />
        )}

        {step === 'answer' && (
          <Step n={2} title={d.family ? 'Talking to the person who filled it: their answer?' : 'Their answer?'}>
            <div className="grid grid-cols-3 gap-2" role="group" aria-label="Their answer">
              {ANSWERS.map(([k, l, c]) => (
                <button key={k} type="button" className="lw-big" aria-pressed={d.answer === k} style={d.answer === k ? { borderColor: c, background: `${c}14`, color: c } : undefined}
                  onClick={() => set({ answer: k, reason: null, course: k === 'interested' ? d.course : null }, k === 'thinking' || (k === 'interested' && isCharter) ? 'next' : null)}>{l}</button>
              ))}
            </div>
            {d.answer === 'interested' && !isCharter && (
              <div className="mt-3 lp-reveal"><div className="lp-sublabel">Which course?</div>
                <div className="flex flex-wrap gap-2">{COURSES.map(([k, l]) => <Chip key={k} on={d.course === k} tone="#34C759" onClick={() => set({ course: k }, 'next')}>{l}</Chip>)}</div></div>
            )}
            {d.answer === 'not_interested' && (
              <div className="mt-3 lp-reveal"><div className="lp-sublabel">Why? (one tap)</div>
                <div className="flex flex-wrap gap-2">{reasons.map((x) => <Chip key={x} on={d.reason === x} tone="#FF3B30" onClick={() => set({ reason: x }, 'next')}>{x}</Chip>)}</div></div>
            )}
          </Step>
        )}
        {needsAnswer(d) && d.answer && step === 'next' && (
          <Step title="Their answer" done summary={[ANSWERS.find(([k]) => k === d.answer)?.[1], d.course, d.reason].filter(Boolean).join(' · ')} onChange={() => setStep('answer')} />
        )}

        {step === 'next' && (
          <Step n={3} title={invalid ? 'Mark this lead Invalid?' : lastTry ? `Last try (${max} of ${max})` : d.result === 'no_answer' || d.result === 'busy' ? 'Retry plan' : 'Next step'}>
            {(d.result === 'no_answer' || d.result === 'busy') && (
              <div className="space-y-3">
                {lastTry
                  ? <p className="text-[14px] text-glass-secondary">This was the last try in the plan. The lead closes as <b>Unreachable</b> and reopens on its own if they call or enquire again.</p>
                  : <div className="lp-summary" style={{ cursor: 'default' }}><Icon name="refresh" size={18} /><span className="flex-1 min-w-0">Try {(st?.attempts || 0) + 1} of {max} · next try <b>{whenIso(retryAt(st))}</b></span></div>}
                {!lastTry && (d.plan === 'own'
                  ? nextPicker('Try again at')
                  : <button type="button" className="lp-link" onClick={() => set({ plan: 'own' })}>Pick another time</button>)}
                <p className="text-[11px] text-glass-muted">The number of tries and the gaps are set by Admin in Lead settings.</p>
              </div>
            )}
            {d.result === 'later' && nextPicker('When to call back?')}
            {d.answer === 'thinking' && nextPicker('When to check back?')}
            {d.answer === 'interested' && (
              <div className="space-y-3">
                {!isCharter && <DemoBooking value={demo} onChange={setDemo} demos={ws?.demos || []} onStatus={async (x, s) => { if (await setDemoStatus(x, s)) reloadWs?.(); }} />}
                {nextPicker(isCharter ? 'Follow-up call (quote, confirmation)' : 'Follow-up call', !isCharter)}
              </div>
            )}
            {d.answer === 'not_interested' && <p className="text-[14px] text-glass-secondary">The lead closes as Not interested ({d.reason}). It reopens if they enquire again.</p>}
            {invalid && (
              st?.can_invalid
                ? <p className="text-[14px] text-glass-secondary">{d.result === 'wrong_number' ? 'Wrong number: this person did not enquire.' : 'Nobody at this number enquired.'} The lead leaves the counts and Today.</p>
                : <p className="text-[14px]" style={{ color: '#A42219' }}>Only people Admin allows can mark leads Invalid. Ask Admin, or pick another result.</p>
            )}
            {effects.length > 0 && (
              <ul className="lw-effects" aria-label="When you save">
                {effects.map(([a, b]) => <li key={a}><Icon name="checkCircle" size={14} /><span><b>{a}</b> · {b}</span></li>)}
              </ul>
            )}
            {openFollowup && !d.next?.date && !lastTry && !invalid && d.answer !== 'not_interested' && (
              <p className="text-[11px] text-glass-muted mt-2">Planned now: {whenIso(openFollowup.due_at, openFollowup.has_time)}{openFollowup.reason ? ` · ${openFollowup.reason}` : ''}</p>
            )}
          </Step>
        )}

        <div className="lp-section">
          <button type="button" className="w-full flex items-center gap-2.5 text-left" aria-expanded={details} onClick={() => setDetails(!details)}>
            <span className="lp-ico" style={{ background: '#5856D61F', color: '#5856D6' }}><Icon name="students" size={16} /></span>
            <span className="min-w-0 flex-1"><span className="block text-[15px] font-semibold text-glass-primary">Add details <span className="text-glass-muted font-normal">(optional)</span></span>
              <span className="block text-[12px] text-glass-muted truncate">{isCharter ? 'Notes' : 'Class 12 · Graduation · Fees help · Demo · Notes'}</span></span>
            <Icon name={details ? 'chevronDown' : 'chevronRight'} size={16} />
          </button>
          {details && (
            <div className="mt-3 space-y-3 lp-reveal">
              {!isCharter && <StudentCard profile={profile} onChange={(p) => { setProfile(p); setProfileDirty(true); }} />}
              {!isCharter && !(step === 'next' && d.answer === 'interested') && (
                <DemoBooking value={demo} onChange={setDemo} demos={ws?.demos || []} onStatus={async (x, s) => { if (await setDemoStatus(x, s)) reloadWs?.(); }} />
              )}
              <NotesBox value={note} onChange={setNote} last={lastNote} placeholder={isCharter ? 'e.g. Wants options after 3 PM' : 'e.g. Father will decide; call after his shift'} />
            </div>
          )}
        </div>
      </>}
    </div>
  );
});

export default LeadWork;

// The Save bar the parent shows at the bottom of the window.
export function LeadWorkBar({ status, onSave, nextLabel }) {
  const s = status || {};
  return (
    <div className="lw-bar">
      <div className="hidden sm:block flex-1 min-w-0 text-[12px] truncate" style={{ color: s.missing ? '#A35A00' : '#8E8E93' }}>{s.summary || 'Pick what happened on the call'}</div>
      {nextLabel && (
        <button type="button" className="lp-btn lp-btn-soft flex-1 sm:flex-none" disabled={!s.canSave} onClick={() => onSave(true)} title={`Then open ${nextLabel}`}>
          Save & next<Icon name="chevronRight" size={16} />
        </button>
      )}
      <button type="button" className="lp-btn lp-btn-primary flex-1 sm:flex-none sm:min-w-[150px]" disabled={!s.canSave} onClick={() => onSave(false)}
        style={s.label === 'Mark Invalid' ? { background: '#FF3B30', boxShadow: '0 6px 16px rgba(255,59,48,0.3)' } : undefined}>{s.busy ? 'Saving…' : s.label || 'Save'}</button>
    </div>
  );
}
