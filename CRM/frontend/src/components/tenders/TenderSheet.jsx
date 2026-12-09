// Tenders > one tender. Key facts first, then images and files (straight from tenderfiles.com, no TenderDetail login),
// then details and history. Stage, assignee and notes stay pinned at the bottom. Opening it clears "New" and "Changed".
import { useEffect, useState } from 'react';
import { showToast } from '../../utils/toast';
import { promptDialog } from '../ui/dialogs';
import AppleSelect from '../ui/AppleSelect';
import Icon from '../icons';
import { Sheet, Pill, Fold } from './ui';
import { rpc, friendly, STAGES, STAGE, KIND_LABEL, valueLabel, dateLabel, daysLeft, when, shareText, downloadAll } from './kit';

const money = (s) => (s && !/ref\.?\s*doc/i.test(s) ? s.replace(/^INR\s*/i, '₹').replace(/\.0\s*\/-$/, '').replace(/\s*\/-$/, '') : 'In documents');

export default function TenderSheet({ tdr, staff, me, onClose, onChanged }) {
  const [t, setT] = useState(null);
  const [err, setErr] = useState('');
  const [notes, setNotes] = useState('');
  const [busy, setBusy] = useState('');
  const [zoom, setZoom] = useState(null);

  const load = () => rpc('api_td_tender', { p_tdr: tdr }).then((r) => { setT(r); setNotes(r.notes || ''); setErr(''); onChanged?.({ tdr, is_new: false, changed: false }); })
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
      if (e.code === 'PT409') load();
    } finally { setBusy(''); }
  };
  const setStage = async (stage) => {
    if (stage === t.stage) return;
    if (stage === 'skipped') {
      const reason = await promptDialog('Why skip this tender?', { placeholder: 'e.g. Not our product, too far, value too low', required: true, confirmText: 'Skip' });
      if (!reason) return;
      return save({ stage, skip_reason: reason }, 'stage', 'Skipped');
    }
    return save({ stage }, 'stage', `Stage: ${STAGE[stage].label}`);
  };
  const share = async () => {
    const text = shareText(t);
    if (navigator.share) { try { await navigator.share({ text }); return; } catch { /* closed */ } }
    window.open(`https://wa.me/?text=${encodeURIComponent(text)}`, '_blank', 'noopener');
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
  const docs = t.documents || [];
  const images = docs.filter((x) => x.kind === 'image' && x.url);
  const files = docs.filter((x) => x.kind !== 'image');
  const facts = [
    ['Closing', t.closing_date ? dateLabel(t.closing_date) : 'In documents', d.text],
    ['Value', valueLabel(t)], ['EMD', money(t.emd)], ['Document fee', money(t.doc_fee)],
    ['Authority', t.authority || '—'], ['Location', [t.city, t.state].filter(Boolean).join(', ') || '—'],
    ['Type', t.auction ? 'Auction / sale' : (t.bidding_type || t.tender_type || '—')], ['Category', t.category || '—'],
  ];
  const more = [
    ['TDR', t.tdr], ['Tender no', t.tender_no], ['Published', dateLabel(t.publish_date)], ['Competition', t.competition_type],
    ['Exemption', t.exemption], ['Saved queries', (t.queries || []).join(', ')], ['Notice read', t.detail_fetched_at ? when(t.detail_fetched_at) : 'Not yet'],
  ].filter(([, v]) => v !== null && v !== undefined && v !== '');

  return (
    <Sheet onClose={onClose} wide label="Tender" title={t.title}
      sub={<span className="flex flex-wrap items-center gap-1.5 mt-1">
        <span className={`td-count-chip ${d.cls}`}>{t.live ? d.text : 'Closed'}</span>
        {t.auction && <Pill tone="teal">Auction</Pill>}
        {t.corrigendum && <Pill tone="purple">Corrigendum</Pill>}
        {t.changed_since && <Pill tone="orange">Changed since you last looked</Pill>}
        {t.stage !== 'new' && <Pill tone={STAGE[t.stage]?.tone}>{STAGE[t.stage]?.label}</Pill>}
      </span>}>

      <div className="td-facts-grid">
        {facts.map(([k, v, sub]) => (
          <div key={k} className="td-fact-tile"><div className="k">{k}</div><div className="v">{v}</div>{sub && t.closing_date ? <div className={`td-days text-[12.5px] ${d.cls}`}>{sub}</div> : null}</div>
        ))}
      </div>
      {t.brief && t.brief !== t.title ? <div className="td-note">{t.brief}</div> : null}

      {images.length > 0 && (
        <div className="td-gallery">
          {images.map((im, i) => <img key={i} src={im.url} alt={im.description || im.name} loading="lazy" referrerPolicy="no-referrer" onClick={() => setZoom(im.url)}
            onError={(e) => { e.currentTarget.style.display = 'none'; }} />)}
        </div>
      )}

      {docs.length > 0 ? (
        <div className="flex flex-col gap-2">
          <div className="flex items-center justify-between">
            <b className="text-[15px]">Files ({docs.length})</b>
            {docs.length > 1 && <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => { downloadAll(docs); showToast('Downloading… your browser may ask to allow several files', 'info'); }}>
              <Icon name="outbox" size={15} />Download all</button>}
          </div>
          {files.map((f, i) => (
            <a key={i} className="td-file" href={f.url} target="_blank" rel="noopener noreferrer">
              <span className="td-file-kind">{KIND_LABEL[f.kind] || 'File'}</span>
              <span className="min-w-0 flex-1"><span className="block truncate text-[14px]">{f.name}</span>{f.description ? <span className="td-note">{f.description}</span> : null}</span>
              <Icon name="external" size={15} />
            </a>
          ))}
        </div>
      ) : <div className="td-note">{t.has_detail ? 'No files attached on TenderDetail.' : 'Files and full notice arrive with the next morning sync.'}</div>}

      <div className="flex flex-wrap gap-2">
        <button type="button" className="td-btn td-btn-sm td-btn-soft" onClick={share}><Icon name="chat" size={15} />Share on WhatsApp</button>
        {t.source_url && <a className="td-btn td-btn-plain td-btn-sm" href={t.source_url} target="_blank" rel="noopener noreferrer"><Icon name="external" size={15} />Original portal</a>}
        <a className="td-btn td-btn-plain td-btn-sm" href="https://www.tenderdetail.com/RegisterUser/Dashboard" target="_blank" rel="noopener noreferrer"><Icon name="external" size={15} />TenderDetail</a>
        <button type="button" className="td-btn td-btn-plain td-btn-sm" onClick={() => { navigator.clipboard?.writeText(`${window.location.origin}/#/tenders?tdr=${t.tdr}`); showToast('Link copied', 'success'); }}><Icon name="copy" size={15} />Copy link</button>
      </div>

      <Fold title="More details">
        <dl className="td-kv">{more.flatMap(([k, v]) => [<dt key={`k${k}`}>{k}</dt>, <dd key={`v${k}`}>{v}</dd>])}</dl>
      </Fold>
      {(t.history || []).length > 0 && (
        <Fold title={`History (${t.history.length})`}>
          {t.history.map((h, i) => (
            <div key={i} className="td-note">
              {when(h.at)} · {h.by || 'TenderDetail'}: {{ stage: 'stage', assignee: 'assigned', closing_date: 'closing date', value: 'value' }[h.field] || h.field} {h.old ? `${h.field === 'stage' ? STAGE[h.old]?.label || h.old : h.old} → ` : ''}{h.field === 'stage' ? STAGE[h.new]?.label || h.new : h.new || '—'}
            </div>
          ))}
        </Fold>
      )}

      <div className="td-actionbar">
        <div className="td-chips" style={{ paddingBottom: 0 }}>
          {STAGES.filter((s) => s.id !== 'new').map((s) => (
            <button key={s.id} type="button" className="td-chip" aria-pressed={t.stage === s.id} disabled={!!busy} onClick={() => setStage(s.id)}>{s.label}</button>
          ))}
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <div className="min-w-[180px] flex-1">
            <AppleSelect value={t.assignee_id || ''} onChange={(e) => save({ assignee_id: e.target.value || null }, 'assign', 'Assigned')} aria-label="Assigned to" disabled={!!busy}>
              <option value="">Not assigned</option>
              {staff.map((s) => <option key={s.id} value={s.id}>{s.id === me ? `${s.name} (me)` : s.name}</option>)}
            </AppleSelect>
          </div>
          {t.stage === 'skipped' && t.skip_reason ? <span className="td-note">Skipped: “{t.skip_reason}”</span> : null}
        </div>
        <textarea className="td-textarea" style={{ minHeight: 64 }} value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="Notes: who to call, what to quote, documents needed…" maxLength={4000} />
        {notes !== (t.notes || '') && (
          <div className="flex gap-2">
            <button type="button" className="td-btn td-btn-sm" onClick={() => save({ notes }, 'notes', 'Notes saved')} disabled={busy === 'notes'}>{busy === 'notes' ? 'Saving…' : 'Save notes'}</button>
            <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => setNotes(t.notes || '')}>Cancel</button>
          </div>
        )}
      </div>

      {zoom && <div className="td-zoom" role="presentation" onClick={() => setZoom(null)}><img src={zoom} alt="" referrerPolicy="no-referrer" /></div>}
    </Sheet>
  );
}
