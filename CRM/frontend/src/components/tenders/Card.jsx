// Tenders > one card in the list: countdown, title, the key facts in one line, image (or file badges), quick actions.
import { Pill } from './ui';
import { STAGE, valueLabel, dateLabel, daysLeft, KIND_LABEL } from './kit';

export default function Card({ t, active, onOpen, onQuick, busy, canAssignMe }) {
  const d = daysLeft(t);
  const kinds = Object.entries(t.doc_kinds || {}).filter(([k]) => k !== 'image');
  const place = [t.city, t.state].filter(Boolean).join(', ');
  return (
    <div className={`td-tcard ${active ? 'is-active' : ''}`} data-tdr={t.tdr}>
      <button type="button" className="td-tcard-main" onClick={() => onOpen(t.tdr)} aria-label={`Open tender ${t.tdr}`}>
        {t.image ? (
          <img className="td-thumb" src={t.image} alt="" loading="lazy" referrerPolicy="no-referrer" onError={(e) => { e.currentTarget.style.display = 'none'; }} />
        ) : null}
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-1.5 mb-1">
            <span className={`td-count-chip ${d.cls}`}>{d.text}</span>
            {t.is_new && <Pill tone="blue">New</Pill>}
            {t.changed && <Pill tone="orange" title="Closing date or value changed since you last opened it">Changed</Pill>}
            {t.corrigendum && <Pill tone="purple">Corrigendum</Pill>}
            {t.auction && <Pill tone="teal">Auction</Pill>}
            {t.stage !== 'new' && <Pill tone={STAGE[t.stage]?.tone}>{STAGE[t.stage]?.label}</Pill>}
          </div>
          <div className="td-tcard-title">{t.title}</div>
          <div className="td-facts">
            <span className="td-fact-strong">{t.authority || 'Authority in notice'}</span>
            {place && <span>{place}</span>}
            <span>{valueLabel(t)}</span>
            {t.emd && !/ref\.?\s*doc/i.test(t.emd) && <span>EMD {t.emd.replace(/^INR\s*/i, '₹').replace(/\.0\s*\/-$/, '')}</span>}
            {t.closing_date && <span>Closes {dateLabel(t.closing_date)}</span>}
          </div>
          {(kinds.length > 0 || t.assignee) && (
            <div className="flex flex-wrap items-center gap-1.5 mt-1.5">
              {kinds.map(([k, n]) => <span key={k} className="td-file-badge">{n} {KIND_LABEL[k] || k}</span>)}
              {t.assignee && <span className="td-note">· {t.assignee}</span>}
            </div>
          )}
        </div>
      </button>
      <div className="td-quick" role="group" aria-label="Quick actions">
        {t.stage === 'new' || t.stage === 'reviewing'
          ? <button type="button" className="td-btn td-btn-sm td-btn-soft" disabled={busy} onClick={() => onQuick(t, 'interested')}>Interested</button>
          : null}
        {!t.assignee_id && canAssignMe && <button type="button" className="td-btn td-btn-sm td-btn-plain" disabled={busy} onClick={() => onQuick(t, 'me')}>Assign to me</button>}
        {t.stage !== 'skipped' && <button type="button" className="td-btn td-btn-sm td-btn-plain" disabled={busy} onClick={() => onQuick(t, 'skip')}>Skip</button>}
      </div>
    </div>
  );
}
