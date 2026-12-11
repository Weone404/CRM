// Tenders > Aviation auctions > one auction: key facts, how to register, seller contact, official links, other listings of the
// same asset, the inquiry draft (stored in the CRM, copied or opened in Gmail by a person; nothing is sent from here),
// then stage, assignee and notes pinned at the bottom.
import { useEffect, useState } from 'react';
import { showToast } from '../../utils/toast';
import { promptDialog } from '../ui/dialogs';
import AppleSelect from '../ui/AppleSelect';
import Icon from '../icons';
import { Sheet, Pill, Fold } from './ui';
import { rpc, friendly, STAGES, STAGE, dateLabel, when } from './kit';
import { ASSET, SOURCES, SELLER_TYPES, flag, priceLabel, avDays, draftFor, gmailLink, isLead, loadSignature, saveSignature } from './av';

export default function AvSheet({ id, staff, me, onClose, onChanged }) {
  const [a, setA] = useState(null);
  const [err, setErr] = useState('');
  const [notes, setNotes] = useState('');
  const [busy, setBusy] = useState('');
  const [draft, setDraft] = useState(null);

  const load = () => rpc('api_av_get', { p_id: id }).then((r) => { setA(r); setNotes(r.notes || ''); setErr(''); onChanged?.({ id, is_new: false }); })
    .catch((e) => setErr(friendly(e)));
  useEffect(() => { load(); setDraft(null); }, [id]); // eslint-disable-line react-hooks/exhaustive-deps

  const save = async (patch, label, ok) => {
    setBusy(label);
    try {
      const r = await rpc('api_av_save', { p_id: id, p_patch: patch, p_expected: a.updated_at });
      setA((x) => ({ ...x, ...r }));
      onChanged?.(r);
      if (r.task_created) showToast('Saved. Reminder added to Tasks 3 days before the deadline.', 'success');
      else if (ok) showToast(ok, 'success');
    } catch (e) {
      showToast(friendly(e), 'error');
      if (e.code === 'PT409') load();
    } finally { setBusy(''); }
  };
  const setStage = async (stage) => {
    if (stage === a.stage) return;
    if (stage === 'skipped') {
      const reason = await promptDialog('Why skip this auction?', { placeholder: 'e.g. Wrong type, too far, condition', required: true, confirmText: 'Skip' });
      if (!reason) return;
      return save({ stage, skip_reason: reason }, 'stage', 'Skipped');
    }
    return save({ stage }, 'stage', `Stage: ${STAGE[stage].label}`);
  };
  const myName = staff.find((s) => s.id === me)?.name;
  const [sig, setSig] = useState(() => loadSignature(myName));
  const saveDraft = async () => {
    setBusy('draft');
    try {
      await rpc('api_av_draft_save', { p_id: id, p_to: draft.to, p_subject: draft.subject, p_body: draft.body });
      showToast('Draft saved. Copy it or open it in Gmail to send it yourself.', 'success');
      setDraft(null); load();
    } catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };
  const copy = (text, what) => { navigator.clipboard?.writeText(text); showToast(`${what} copied`, 'success'); };

  if (!a) {
    return (
      <Sheet onClose={onClose} title={err ? 'Could not open' : 'Loading…'} label="Auction">
        {err ? <div className="td-banner"><span className="flex-1">{err}</span><button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={load}>Try again</button></div>
          : <div className="td-note">Loading…</div>}
      </Sheet>
    );
  }
  const d = avDays(a);
  const facts = [
    ['Closes', a.closes_on ? dateLabel(a.closes_on) : 'In notice', a.closes_on ? d.text : null],
    ['Price', priceLabel(a)],
    ['Deposit / EMD', a.emd_text || (a.deposit_deadline ? `Due ${dateLabel(a.deposit_deadline)}` : 'In notice')],
    ['Asset', ASSET[a.asset_type] || a.asset_type],
    ['Seller', a.seller || '—'], ['Seller type', SELLER_TYPES[a.seller_type] || a.seller_type || '—'],
    ['Location', `${flag(a.country)} ${[a.location, a.country].filter(Boolean).join(', ') || '—'}`], ['Platform', a.platform || '—'],
  ];
  const links = [{ label: 'Official notice', url: a.official_url }, ...(a.other_links || []), ...(a.duplicates || []).map((x) => ({ label: `Also on ${SOURCES[x.source] || x.source}`, url: x.url }))];

  return (
    <Sheet onClose={onClose} wide label="Aviation auction" title={a.title.split('\n')[0]}
      sub={<span className="flex flex-wrap items-center gap-1.5 mt-1">
        <span className={`td-count-chip ${d.cls}`}>{a.live ? d.text : 'Closed'}</span>
        {a.verified ? <Pill tone="green">Verified</Pill> : isLead(a) ? <Pill tone="red">Unverified lead</Pill> : <Pill tone="orange">Needs check</Pill>}
        <span className="td-note">{a.verify_note}</span>
        {a.stage !== 'new' && <Pill tone={STAGE[a.stage]?.tone}>{STAGE[a.stage]?.label}</Pill>}
      </span>}>

      <div className="td-facts-grid">
        {facts.map(([k, v, sub]) => (
          <div key={k} className="td-fact-tile"><div className="k">{k}</div><div className="v">{v}</div>{sub ? <div className={`td-days text-[12.5px] ${d.cls}`}>{sub}</div> : null}</div>
        ))}
      </div>
      {a.image_url && <img src={a.image_url} alt="" className="rounded-xl max-h-64 object-contain" referrerPolicy="no-referrer" onError={(e) => { e.currentTarget.style.display = 'none'; }} />}
      {a.description && <div className="td-note whitespace-pre-line">{a.description}</div>}

      <div className="td-card td-card-pad">
        <b className="text-[15px]">How to take part</b>
        <div className="text-[14px] mt-1 whitespace-pre-line">{a.registration || 'See the official notice for registration and bidder rules.'}</div>
        {(a.contact_name || a.contact_email || a.contact_phone) && (
          <div className="flex flex-wrap items-center gap-2 mt-2 text-[14px]">
            <Icon name="profile" size={15} />{a.contact_name || 'Contact'}
            {a.contact_email && <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => copy(a.contact_email, 'Email')}><Icon name="mail" size={14} />{a.contact_email}</button>}
            {a.contact_phone && <a className="td-btn td-btn-sm td-btn-plain" href={`tel:${a.contact_phone.replace(/[^\d+]/g, '')}`}><Icon name="phone" size={14} />{a.contact_phone}</a>}
          </div>
        )}
      </div>

      <div className="flex flex-col gap-2">
        {links.map((l, i) => (
          <a key={i} className="td-file" href={l.url} target="_blank" rel="noopener noreferrer">
            <span className="td-file-kind">{i === 0 ? 'Official' : 'Link'}</span>
            <span className="min-w-0 flex-1"><span className="block truncate text-[14px]">{l.label}</span><span className="td-note block truncate">{l.url}</span></span>
            <Icon name="external" size={15} />
          </a>
        ))}
      </div>

      {draft ? (
        <div className="td-card td-card-pad flex flex-col gap-2">
          <b className="text-[15px]">Inquiry draft</b>
          <div className="td-note">Nothing is sent from the CRM. Save it, then copy it or open it in Gmail and send it yourself.</div>
          <input className="td-input" value={draft.to} onChange={(e) => setDraft({ ...draft, to: e.target.value })} placeholder="To (seller's email)" aria-label="To" />
          <input className="td-input" value={draft.subject} onChange={(e) => setDraft({ ...draft, subject: e.target.value })} aria-label="Subject" />
          <textarea className="td-textarea" style={{ minHeight: 260 }} value={draft.body} onChange={(e) => setDraft({ ...draft, body: e.target.value })} aria-label="Message" />
          <details className="td-note">
            <summary>Your signature (remembered on this device)</summary>
            <textarea className="td-textarea mt-1" style={{ minHeight: 72 }} value={sig} placeholder="Name, company, phone, email" aria-label="Signature"
              onChange={(e) => setSig(e.target.value)} onBlur={() => saveSignature(sig)} />
            <button type="button" className="td-btn td-btn-sm td-btn-plain mt-1" onClick={() => { saveSignature(sig); setDraft(draftFor(a, sig)); }}>Use this signature</button>
          </details>
          <div className="flex flex-wrap gap-2">
            <button type="button" className="td-btn td-btn-sm" onClick={saveDraft} disabled={busy === 'draft'}>{busy === 'draft' ? 'Saving…' : 'Save draft'}</button>
            <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => copy(`Subject: ${draft.subject}\n\n${draft.body}`, 'Draft')}><Icon name="copy" size={14} />Copy</button>
            <a className="td-btn td-btn-sm td-btn-plain" href={gmailLink(draft)} target="_blank" rel="noopener noreferrer"><Icon name="mail" size={14} />Open in Gmail</a>
            <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => setDraft(null)}>Cancel</button>
          </div>
        </div>
      ) : (
        <div className="flex flex-wrap gap-2">
          <button type="button" className="td-btn td-btn-sm td-btn-soft" onClick={() => setDraft(draftFor(a, sig || myName))}><Icon name="mail" size={15} />Draft inquiry</button>
          <button type="button" className="td-btn td-btn-plain td-btn-sm" onClick={() => copy(`${window.location.origin}/#/tenders?src=av&id=${a.id}`, 'Link')}><Icon name="copy" size={15} />Copy link</button>
        </div>
      )}

      {(a.drafts || []).length > 0 && (
        <Fold title={`Saved drafts (${a.drafts.length})`}>
          {a.drafts.map((x) => (
            <div key={x.id} className="td-file" style={{ alignItems: 'flex-start' }}>
              <span className="min-w-0 flex-1">
                <span className="block text-[14px] font-medium">{x.subject}</span>
                <span className="td-note">{when(x.created_at)} · {x.by || 'Someone'}{x.to_email ? ` · to ${x.to_email}` : ''}</span>
              </span>
              <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => copy(`Subject: ${x.subject}\n\n${x.body}`, 'Draft')}><Icon name="copy" size={14} />Copy</button>
              <a className="td-btn td-btn-sm td-btn-plain" href={gmailLink({ to: x.to_email, subject: x.subject, body: x.body })} target="_blank" rel="noopener noreferrer"><Icon name="mail" size={14} />Gmail</a>
            </div>
          ))}
        </Fold>
      )}
      <Fold title="More details">
        <dl className="td-kv">{[
          ['Found by', SOURCES[a.source] || a.source], ['First seen', when(a.first_seen)], ['Last seen', when(a.last_seen)],
          ['Opens', a.opens_on && dateLabel(a.opens_on)], ['Serial / registration', a.dedup_key], ['Checked', a.verified_at && when(a.verified_at)],
        ].filter(([, v]) => v).flatMap(([k, v]) => [<dt key={`k${k}`}>{k}</dt>, <dd key={`v${k}`}>{v}</dd>])}</dl>
      </Fold>
      {(a.history || []).length > 0 && (
        <Fold title={`History (${a.history.length})`}>
          {a.history.map((h, i) => (
            <div key={i} className="td-note">
              {when(h.at)} · {h.by || 'Auto check'}: {{ stage: 'stage', assignee: 'assigned', closes_on: 'closing date', reserve_price: 'reserve price', draft: 'inquiry drafted' }[h.field] || h.field} {h.old ? `${h.field === 'stage' ? STAGE[h.old]?.label || h.old : h.old} → ` : ''}{h.field === 'stage' ? STAGE[h.new]?.label || h.new : h.new || '—'}
            </div>
          ))}
        </Fold>
      )}

      <div className="td-actionbar">
        <div className="td-chips" style={{ paddingBottom: 0 }}>
          {STAGES.filter((s) => s.id !== 'new').map((s) => (
            <button key={s.id} type="button" className="td-chip" aria-pressed={a.stage === s.id} disabled={!!busy} onClick={() => setStage(s.id)}>{s.label}</button>
          ))}
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <div className="min-w-[180px] flex-1">
            <AppleSelect value={a.assignee_id || ''} onChange={(e) => save({ assignee_id: e.target.value || null }, 'assign', 'Assigned')} aria-label="Assigned to" disabled={!!busy}>
              <option value="">Not assigned</option>
              {staff.map((s) => <option key={s.id} value={s.id}>{s.id === me ? `${s.name} (me)` : s.name}</option>)}
            </AppleSelect>
          </div>
          {a.stage === 'skipped' && a.skip_reason ? <span className="td-note">Skipped: “{a.skip_reason}”</span> : null}
        </div>
        <textarea className="td-textarea" style={{ minHeight: 64 }} value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="Notes: inspection, documents, budget, who called whom…" maxLength={4000} />
        {notes !== (a.notes || '') && (
          <div className="flex gap-2">
            <button type="button" className="td-btn td-btn-sm" onClick={() => save({ notes }, 'notes', 'Notes saved')} disabled={busy === 'notes'}>{busy === 'notes' ? 'Saving…' : 'Save notes'}</button>
            <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => setNotes(a.notes || '')}>Cancel</button>
          </div>
        )}
      </div>
    </Sheet>
  );
}
