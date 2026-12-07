// MEBAA > a company: contact, stage, email (preview, edit, send), history, notes, meetings, do-not-contact.
import { useEffect, useState } from 'react';
import { confirmDialog } from '../ui/dialogs';
import { showToast } from '../../utils/toast';
import Icon from '../icons';
import AppleSelect from '../ui/AppleSelect';
import { Sheet, Pill, StagePill, Fold, Field, Toggle } from './ui';
import { rpc, mebaaFn, saveOrQueue, friendly, STAGES, KIND, GROUPS, industryMap, dayLabel, timeLabel, when, dueFollowup, canFirst } from './kit';

export default function CompanySheet({ id, rev, board, access, onClose, onChanged, onAddMeeting, onEditMeeting }) {
  const base = board?.companies?.find((c) => c.id === id);
  const [c, setC] = useState(null);
  const [err, setErr] = useState('');
  const [contact, setContact] = useState(null);       // contact form being edited
  const [email, setEmail] = useState(null);           // {subject, body} being edited
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState('');
  const manage = !!access?.can_manage;

  const load = () => rpc('api_mebaa_company', { p_id: id }).then((r) => { setC(r); setErr(''); }).catch((e) => setErr(friendly(e)));
  useEffect(() => { load(); }, [id, rev]); // eslint-disable-line react-hooks/exhaustive-deps
  const cur = c || base;
  if (!cur) return null;

  const patch = async (p, label, okMsg) => {
    setBusy(label);
    try {
      const r = await saveOrQueue({ fn: 'api_mebaa_company_save', args: { p_id: id, p_patch: p, p_expected: cur.updated_at }, label: `${cur.company}: ${label}` });
      if (r.queued) {
        setC({ ...cur, ...p });
        showToast('Saved on phone, will sync', 'info');
        onChanged?.({ ...cur, ...p }, true);
      } else {
        const fresh = { ...(c || {}), ...r.data };
        setC(fresh); onChanged?.(r.data); if (okMsg) showToast(okMsg, 'success');
      }
      return true;
    } catch (e) {
      showToast(friendly(e), 'error');
      if (e.code === 'PT409') load();
      return false;
    } finally { setBusy(''); }
  };

  const send = async (kind) => {
    const label = { first: 'Send the first email', followup1: 'Send follow-up 1', followup2: 'Send follow-up 2', manual: 'Send the email again' }[kind];
    if (!(await confirmDialog(`${label}?`, { message: `To ${cur.contact_email}\n${kind === 'first' || kind === 'manual' ? cur.subject : `Re: ${cur.subject}`}`, confirmText: 'Send' }))) return;
    setBusy('send');
    try {
      const r = await mebaaFn('send', { company_id: id, kind });
      if (r.ok) { showToast(r.warning || 'Sent', r.warning ? 'info' : 'success'); onChanged?.(r.company); }
      else showToast(r.detail || 'Not sent', 'error');
      await load();
    } catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };

  const addNote = async () => {
    const body = note.trim();
    if (!body) return;
    setBusy('note');
    try {
      const r = await saveOrQueue({ fn: 'api_mebaa_note_add', args: { p_company: id, p_body: body }, label: `${cur.company}: note` });
      setNote('');
      if (r.queued) { setC({ ...cur, notes: [{ id: `q${Date.now()}`, body, at: new Date().toISOString(), by: 'You (waiting to sync)' }, ...(cur.notes || [])] }); showToast('Saved on phone, will sync', 'info'); }
      else { await load(); showToast('Note saved', 'success'); }
    } catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };

  // Fresh email from the industry template: opens the editor with it, nothing is saved until Save.
  const loadTemplate = async () => {
    setBusy('draft');
    try {
      const d = await rpc('api_mebaa_draft', { p_id: id });
      setEmail({ subject: d.subject, body: d.body });
      showToast(`Template for ${inds.get(d.industry)?.label || 'this industry'} loaded. Check it, then Save.`, 'info');
    } catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };

  const inds = industryMap(board);
  const ind = inds.get(cur.industry);
  const due = dueFollowup(cur);
  const sentFirst = !!cur.first_sent_at;
  const meetings = c?.meetings || (board?.meetings || []).filter((m) => m.company_id === id);

  return (
    <Sheet onClose={onClose} title={cur.company} sub={`${ind?.label || cur.category || ''}${cur.country ? ` · ${cur.country}` : ''}`} wide
      right={<StagePill stage={cur.stage} />}>
      {err && <div className="mb-banner" style={{ background: 'rgba(255,59,48,0.08)', borderColor: 'rgba(255,59,48,0.2)' }}><span>{err}</span></div>}

      {cur.dnc_suggested && !cur.do_not_contact && (
        <div className="mb-banner">
          <Icon name="alert" size={18} />
          <div className="flex-1">
            <div className="font-semibold">Their reply looks like a no. Stop emailing?</div>
            <div className="mb-note">Nothing more is sent until you decide.</div>
            <div className="flex gap-2 mt-3 flex-wrap">
              <button type="button" className="mb-btn mb-btn-sm mb-btn-danger" disabled={!!busy} onClick={() => patch({ do_not_contact: true, stage: 'not_interested' }, 'stop emailing', 'Marked: do not contact')}>Yes, stop</button>
              <button type="button" className="mb-btn mb-btn-sm mb-btn-plain" disabled={!!busy} onClick={() => patch({ dnc_suggested: false }, 'keep emailing', 'Kept')}>No, keep</button>
            </div>
          </div>
        </div>
      )}

      {/* Stage: one tap */}
      <div className="mb-card mb-card-pad">
        <div className="mb-label">Stage</div>
        <div className="mb-chips flex-wrap">
          {STAGES.map((s) => (
            <button key={s.id} type="button" className="mb-chip" aria-pressed={cur.stage === s.id} disabled={!!busy}
              onClick={() => cur.stage !== s.id && patch({ stage: s.id }, `stage ${s.label}`, `Moved to ${s.label}`)}>{s.label}</button>
          ))}
        </div>
        <NextStep value={cur.next_step} onSave={(v) => patch({ next_step: v }, 'next step', 'Saved')} />
      </div>

      {/* Industry and the India offer that goes with it */}
      <div className="mb-card mb-card-pad">
        <div className="flex items-center justify-between gap-2 flex-wrap">
          <div className="font-semibold">Industry & offer</div>
          <AppleSelect variant="capsule" menuWidth={320} aria-label="Industry" value={cur.industry || ''} disabled={!!busy}
            onChange={(e) => e.target.value && e.target.value !== cur.industry && patch({ industry: e.target.value }, 'industry', 'Industry saved')}>
            {!cur.industry && <option value="">Choose</option>}
            {GROUPS.map((g) => [...inds.values()].filter((i) => i.tier === g.tier).map((i) => <option key={i.key} value={i.key}>{i.label}</option>))}
          </AppleSelect>
        </div>
        {cur.industry_checked === false && (
          <div className="flex items-center justify-between gap-2 flex-wrap mt-2">
            <div className="mb-note" style={{ color: '#B25000' }}>Guessed from the company name.{cur.website ? ' Check their website below.' : ''} Pick the right industry, or confirm this one.</div>
            <button type="button" className="mb-btn mb-btn-sm mb-btn-soft" disabled={!!busy} onClick={() => patch({ industry: cur.industry }, 'industry', 'Industry confirmed')}>Looks right</button>
          </div>
        )}
        {ind && <div className="text-[15px] mt-2">{ind.offer}</div>}
        {ind && <div className="mb-note mt-1">{GROUPS.find((g) => g.tier === ind.tier)?.hint}{manage && !sentFirst ? ' · To rewrite the email for this industry, open Email and press “Use industry template”.' : ''}</div>}
        {cur.website && <a href={cur.website} target="_blank" rel="noreferrer" className="text-[#0A63CE] text-[14px] break-all mt-1 inline-block">{cur.website.replace(/^https?:\/\//, '').replace(/\/$/, '')}</a>}
      </div>

      {/* Contact */}
      <div className="mb-card mb-card-pad">
        <div className="flex items-center justify-between gap-2 mb-2">
          <div className="font-semibold">Contact</div>
          {!contact && <button type="button" className="mb-btn mb-btn-sm mb-btn-soft" onClick={() => setContact({ contact_name: cur.contact_name || '', contact_email: cur.contact_email || '', contact_phone: cur.contact_phone || '', stand: cur.stand || '', country: cur.country || '', website: cur.website || '' })}>Edit</button>}
        </div>
        {contact ? (
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Name"><input className="mb-input" value={contact.contact_name} onChange={(e) => setContact({ ...contact, contact_name: e.target.value })} autoComplete="off" /></Field>
            <Field label="Email"><input className="mb-input" type="email" inputMode="email" value={contact.contact_email} onChange={(e) => setContact({ ...contact, contact_email: e.target.value })} autoComplete="off" /></Field>
            <Field label="Phone / WhatsApp"><input className="mb-input" type="tel" value={contact.contact_phone} onChange={(e) => setContact({ ...contact, contact_phone: e.target.value })} autoComplete="off" /></Field>
            <Field label="Stand at MEBAA"><input className="mb-input" value={contact.stand} onChange={(e) => setContact({ ...contact, stand: e.target.value })} placeholder="e.g. Hall 2, B14" autoComplete="off" /></Field>
            <Field label="Country"><input className="mb-input" value={contact.country} onChange={(e) => setContact({ ...contact, country: e.target.value })} autoComplete="off" /></Field>
            <Field label="Website"><input className="mb-input" type="url" inputMode="url" value={contact.website} onChange={(e) => setContact({ ...contact, website: e.target.value })} placeholder="https://" autoComplete="off" /></Field>
            <div className="sm:col-span-2 flex gap-2 justify-end">
              <button type="button" className="mb-btn mb-btn-plain" onClick={() => setContact(null)}>Cancel</button>
              <button type="button" className="mb-btn" disabled={!!busy} onClick={async () => { if (await patch(contact, 'contact', 'Contact saved')) setContact(null); }}>Save</button>
            </div>
          </div>
        ) : (
          <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-[15px]">
            <dt className="mb-note">Name</dt><dd>{cur.contact_name || '—'}</dd>
            <dt className="mb-note">Email</dt><dd className="break-all">{cur.contact_email ? <a href={`mailto:${cur.contact_email}`} className="text-[#0A63CE]">{cur.contact_email}</a> : <span className="text-[#B3261E]">Missing: add one to send</span>}</dd>
            <dt className="mb-note">Phone</dt><dd>{cur.contact_phone ? <a href={`tel:${cur.contact_phone.replace(/\s/g, '')}`} className="text-[#0A63CE]">{cur.contact_phone}</a> : '—'}</dd>
            <dt className="mb-note">Stand</dt><dd>{cur.stand || '—'}{cur.exhibitor ? <span className="mb-note"> · official exhibitor</span> : null}</dd>
            <dt className="mb-note">Country</dt><dd>{cur.country || '—'}</dd>
          </dl>
        )}
      </div>

      {/* Email */}
      <Fold title="Email" open={manage && !sentFirst} right={sentFirst ? `First sent ${when(cur.first_sent_at)}` : 'Not sent yet'}>
        {email ? (
          <>
            <Field label="Subject"><input className="mb-input" value={email.subject} onChange={(e) => setEmail({ ...email, subject: e.target.value })} /></Field>
            <Field label="Text"><textarea className="mb-textarea" rows={14} value={email.body} onChange={(e) => setEmail({ ...email, body: e.target.value })} /></Field>
            <div className="flex gap-2 justify-end">
              <button type="button" className="mb-btn mb-btn-plain" onClick={() => setEmail(null)}>Cancel</button>
              <button type="button" className="mb-btn" disabled={!!busy} onClick={async () => { if (await patch(email, 'email text', 'Email saved')) { setEmail(null); load(); } }}>Save</button>
            </div>
          </>
        ) : (
          <>
            <div className="text-[15px] font-semibold">{cur.subject}</div>
            <div className="text-[14px] whitespace-pre-wrap leading-relaxed text-[#3A3A3C] max-h-[320px] overflow-auto rounded-xl p-3" style={{ background: 'rgba(118,118,128,0.06)' }}>{c?.body || 'Loading…'}</div>
            {manage && (
              <div className="flex flex-wrap gap-2">
                {!sentFirst && <button type="button" className="mb-btn mb-btn-plain" disabled={!c} onClick={() => setEmail({ subject: cur.subject || '', body: c?.body || '' })}>Edit</button>}
                {!sentFirst && <button type="button" className="mb-btn mb-btn-plain" disabled={!!busy} onClick={loadTemplate}>{busy === 'draft' ? 'Loading…' : 'Use industry template'}</button>}
                {canFirst(cur) && <button type="button" className="mb-btn" disabled={!!busy} onClick={() => send('first')}>{busy === 'send' ? 'Sending…' : 'Send now'}</button>}
                {due && <button type="button" className="mb-btn" disabled={!!busy} onClick={() => send(due)}>{busy === 'send' ? 'Sending…' : `Send ${KIND[due].toLowerCase()}`}</button>}
                {sentFirst && !due && cur.contact_email && !cur.do_not_contact && <button type="button" className="mb-btn mb-btn-plain" disabled={!!busy} onClick={() => send('manual')}>Send again</button>}
              </div>
            )}
            {!cur.contact_email && <div className="mb-note">Add an email address under Contact to send.</div>}
            {cur.do_not_contact && <div className="mb-note">Marked “do not contact”: nothing will be sent.</div>}
            {sentFirst && (
              <div className="mb-note">Follow-up 1 {cur.followup1_sent_at ? `sent ${when(cur.followup1_sent_at)}` : `due ${dayLabel(cur.followup1_due)}`} · Follow-up 2 {cur.followup2_sent_at ? `sent ${when(cur.followup2_sent_at)}` : `due ${dayLabel(cur.followup2_due)}`}{cur.last_reply_at ? ` · Replied ${when(cur.last_reply_at)}` : ''}</div>
            )}
            {(c?.emails || []).length > 0 && (
              <div className="mb-list">
                {c.emails.map((m) => (
                  <div key={m.id} className="mb-row" style={{ minHeight: 52 }}>
                    <div className="mb-row-main">
                      <div className="text-[14px] font-semibold">{KIND[m.kind] || m.kind} <span className="font-normal text-[#6C6C72]">· {when(m.sent_at)}{m.by ? ` · ${m.by}` : ''}</span></div>
                      <div className="mb-row-sub">{m.error || m.warning || m.to}</div>
                    </div>
                    <Pill tone={m.status === 'sent' ? 'green' : m.status === 'failed' ? 'red' : 'orange'}>{m.status === 'sent' ? 'Sent' : m.status === 'failed' ? 'Failed' : 'Sending'}</Pill>
                  </div>
                ))}
              </div>
            )}
          </>
        )}
      </Fold>

      {/* Notes */}
      <Fold title="Notes" open right={`${(c?.notes || []).length}`}>
        <div className="flex gap-2">
          <textarea className="mb-textarea" style={{ minHeight: 64 }} rows={2} placeholder="What did they say? Who did you meet?" value={note} onChange={(e) => setNote(e.target.value)} />
        </div>
        <div className="flex justify-end"><button type="button" className="mb-btn" disabled={!note.trim() || busy === 'note'} onClick={addNote}>Add note</button></div>
        {(c?.notes || []).map((n) => (
          <div key={n.id} className="rounded-xl p-3" style={{ background: 'rgba(118,118,128,0.06)' }}>
            <div className="text-[15px] whitespace-pre-wrap">{n.body}</div>
            <div className="mb-note mt-1">{n.by || '—'} · {when(n.at)}</div>
          </div>
        ))}
      </Fold>

      {/* Meetings */}
      <Fold title="Meetings" open={meetings.length > 0} right={`${meetings.length}`}>
        {meetings.length ? (
          <div className="mb-list">
            {meetings.map((m) => (
              <button key={m.id} type="button" className="mb-row" onClick={() => onEditMeeting?.(m)}>
                <div className="mb-row-main">
                  <div className="mb-row-title">{dayLabel(m.meet_date)} · {timeLabel(m.start_time)} <span className="font-normal text-[#6C6C72] text-[13px]">Dubai time</span></div>
                  <div className="mb-row-sub">{m.duration_min} min{m.location ? ` · ${m.location}` : ''}{m.notes ? ` · ${m.notes}` : ''}</div>
                </div>
                <Pill tone={{ planned: 'blue', done: 'green', missed: 'orange', cancelled: 'gray' }[m.status]}>{m.status[0].toUpperCase() + m.status.slice(1)}</Pill>
              </button>
            ))}
          </div>
        ) : <div className="mb-note">No meetings yet.</div>}
        <div><button type="button" className="mb-btn mb-btn-soft" onClick={() => onAddMeeting?.(cur)}><Icon name="plus" size={16} />Add meeting</button></div>
      </Fold>

      {/* Do not contact */}
      <div className="mb-card mb-card-pad flex items-center justify-between gap-3">
        <div><div className="font-semibold">Do not contact</div><div className="mb-note">Stops every email to this company.</div></div>
        <Toggle label="Do not contact" on={!!cur.do_not_contact} disabled={!!busy}
          onChange={(v) => patch({ do_not_contact: v }, v ? 'do not contact' : 'contact again', v ? 'No more emails to this company' : 'Emails allowed again')} />
      </div>
      {cur.note ? <div className="mb-note px-1">List note: {cur.note}</div> : null}
    </Sheet>
  );
}

function NextStep({ value, onSave }) {
  const [v, setV] = useState(value || '');
  useEffect(() => setV(value || ''), [value]);
  const dirty = (v || '') !== (value || '');
  return (
    <div className="mt-3">
      <span className="mb-label">Next step</span>
      <div className="flex gap-2">
        <input className="mb-input" value={v} placeholder="e.g. Send proposal by Friday" onChange={(e) => setV(e.target.value)}
          onKeyDown={(e) => { if (e.key === 'Enter' && dirty) onSave(v.trim()); }} />
        {dirty && <button type="button" className="mb-btn" onClick={() => onSave(v.trim())}>Save</button>}
      </div>
    </div>
  );
}
