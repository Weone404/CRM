// Tenders > one tender: every field from the notice, documents, stage, assignee, notes and history.
// Opening it clears its "New" badge for this person (api_td_tender).
import { useEffect, useState } from 'react';
import { showToast } from '../../utils/toast';
import { promptDialog } from '../ui/dialogs';
import AppleSelect from '../ui/AppleSelect';
import Icon from '../icons';
import { Sheet, Pill, Fold, Field } from './ui';
import { rpc, friendly, STAGES, STAGE, valueLabel, dateLabel, daysLeft, when } from './kit';

export default function TenderSheet({ tdr, staff, onClose, onChanged }) {
  const [t, setT] = useState(null);
  const [err, setErr] = useState('');
  const [notes, setNotes] = useState('');
  const [busy, setBusy] = useState('');

  const load = () => rpc('api_td_tender', { p_tdr: tdr }).then((r) => { setT(r); setNotes(r.notes || ''); setErr(''); onChanged?.({ tdr, is_new: false }); })
    .catch((e) => setErr(friendly(e)));
  useEffect(() => { load(); }, [tdr]); // eslint-disable-line react-hooks/exhaustive-deps

  const save = async (patch, label, ok) => {
    setBusy(label);
    try {
      const r = await rpc('api_td_save', { p_tdr: tdr, p_patch: patch, p_expected: t.updated_at });
      setT((x) => ({ ...x, ...r }));
      onChanged?.(r);
      if (r.task_created) showToast('Saved. Reminder added to Tasks 3 days before closing.', 'success');
      else if (ok) showToast(ok, 'success');
    } catch (e) {
      showToast(friendly(e), 'error');
      if (e.code === 'PT409' || /changed this tender/i.test(String(e.message))) load();
    } finally { setBusy(''); }
  };
  const setStage = async (stage) => {
    if (stage === t.stage) return;
    if (stage === 'skipped') {
      const reason = await promptDialog('Why skip this tender?', { placeholder: 'e.g. Not our product, too far, value too low', required: true, confirmText: 'Skip' });
      if (!reason) return;
      return save({ stage, skip_reason: reason }, 'stage', 'Marked as skipped');
    }
    return save({ stage }, 'stage', `Stage: ${STAGE[stage].label}`);
  };

  if (!t) {
    return (
      <Sheet onClose={onClose} title={err ? 'Could not open' : 'Loading…'} label="Tender">
        {err ? <div className="td-banner"><span className="flex-1">{err}</span><button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={load}>Try again</button></div>
          : <div className="td-note">Loading tender {tdr}…</div>}
      </Sheet>
    );
  }
  const d = daysLeft(t);
  const kv = [
    ['TDR', t.tdr], ['Tender no', t.tender_no], ['Authority', t.authority], ['Location', [t.city, t.state].filter(Boolean).join(', ')],
    ['Value', valueLabel(t)], ['EMD', t.emd], ['Document fee', t.doc_fee], ['Category', t.category], ['Tender type', t.tender_type],
    ['Bidding type', t.bidding_type], ['Competition', t.competition_type], ['Exemption', t.exemption],
    ['Published', dateLabel(t.publish_date)], ['Closing', t.closing_date ? `${dateLabel(t.closing_date)} · ${d.text}` : 'In documents'],
    ['Saved queries', (t.queries || []).join(', ')],
  ].filter(([, v]) => v !== null && v !== undefined && v !== '');

  return (
    <Sheet onClose={onClose} wide label="Tender" title={t.authority || `TDR ${t.tdr}`}
      sub={<span className={`td-days ${d.cls}`}>{t.live ? d.text : 'Closed'}{t.corrigendum ? ' · Corrigendum issued' : ''}</span>}>
      <div className="text-[17px] font-semibold leading-snug">{t.title}</div>
      {t.brief && t.brief !== t.title ? <div className="td-note">{t.brief}</div> : null}

      <div className="td-card td-card-pad flex flex-col gap-3">
        <div className="flex flex-wrap items-center gap-2">
          <span className="td-label m-0">Stage</span>
          <Pill tone={STAGE[t.stage]?.tone}>{STAGE[t.stage]?.label}</Pill>
          {t.stage === 'skipped' && t.skip_reason ? <span className="td-note">“{t.skip_reason}”</span> : null}
        </div>
        <div className="td-chips">
          {STAGES.filter((s) => s.id !== 'new').map((s) => (
            <button key={s.id} type="button" className="td-chip" aria-pressed={t.stage === s.id} disabled={!!busy} onClick={() => setStage(s.id)}>{s.label}</button>
          ))}
        </div>
        <Field label="Assigned to" hint="Interested or Preparing bid adds a reminder in Tasks for this person, 3 days before closing.">
          <AppleSelect value={t.assignee_id || ''} onChange={(e) => save({ assignee_id: e.target.value || null }, 'assign', 'Assigned')} aria-label="Assigned to" disabled={!!busy}>
            <option value="">Nobody yet</option>
            {staff.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
          </AppleSelect>
        </Field>
        <Field label="Notes">
          <textarea className="td-textarea" value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="Who to call, what to quote, documents needed…" maxLength={4000} />
        </Field>
        {notes !== (t.notes || '') && (
          <div className="flex gap-2">
            <button type="button" className="td-btn td-btn-sm" onClick={() => save({ notes }, 'notes', 'Notes saved')} disabled={busy === 'notes'}>{busy === 'notes' ? 'Saving…' : 'Save notes'}</button>
            <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => setNotes(t.notes || '')}>Cancel</button>
          </div>
        )}
      </div>

      <div className="td-card td-card-pad">
        <dl className="td-kv">{kv.flatMap(([k, v]) => [<dt key={`k${k}`}>{k}</dt>, <dd key={`v${k}`}>{v}</dd>])}</dl>
      </div>

      {(t.documents || []).length > 0 && (
        <Fold title={`Documents (${t.documents.length})`} open>
          <div className="td-note">Downloads open on TenderDetail; you must be signed in there.</div>
          {t.documents.map((doc, i) => (
            <a key={i} className="td-btn td-btn-plain td-btn-sm justify-start" href={doc.url || 'https://www.tenderdetail.com/RegisterUser/Dashboard'} target="_blank" rel="noopener noreferrer">
              <Icon name="external" size={15} /><span className="truncate">{doc.name}</span>{doc.description ? <span className="td-note">· {doc.description}</span> : null}
            </a>
          ))}
        </Fold>
      )}
      {!t.has_detail && <div className="td-note">Full notice not fetched yet; it comes with the next morning sync.</div>}

      <div className="flex flex-wrap gap-2">
        <a className="td-btn td-btn-soft td-btn-sm" href="https://www.tenderdetail.com/RegisterUser/Dashboard" target="_blank" rel="noopener noreferrer"><Icon name="external" size={15} />Open on TenderDetail</a>
        {t.source_url && <a className="td-btn td-btn-plain td-btn-sm" href={t.source_url} target="_blank" rel="noopener noreferrer"><Icon name="external" size={15} />Original source</a>}
        <button type="button" className="td-btn td-btn-plain td-btn-sm" onClick={() => { navigator.clipboard?.writeText(`${window.location.origin}/#/tenders?tdr=${t.tdr}`); showToast('Link copied', 'success'); }}><Icon name="copy" size={15} />Copy link</button>
      </div>

      {(t.history || []).length > 0 && (
        <Fold title="History">
          {t.history.map((h, i) => (
            <div key={i} className="td-note">
              {when(h.at)} · {h.by || 'TenderDetail'}: {{ stage: 'stage', assignee: 'assigned', closing_date: 'closing date', value: 'value' }[h.field] || h.field} {h.old ? `${h.field === 'stage' ? STAGE[h.old]?.label || h.old : h.old} → ` : ''}{h.field === 'stage' ? STAGE[h.new]?.label || h.new : h.new || '—'}
            </div>
          ))}
        </Fold>
      )}
    </Sheet>
  );
}
