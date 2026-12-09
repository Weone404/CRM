// Tenders: small shared pieces (sheet frame, pills, folds, empty state).
import { useState } from 'react';
import { modalProps } from '../ui/overlay';
import Icon from '../icons';
import { STAGE, TONES } from './kit';

// Centred window on laptops, bottom sheet on phones. Outside tap / Esc closes (modalProps).
export function Sheet({ onClose, title, sub, right, label, wide, guard, children }) {
  return (
    <div className="td td-overlay" {...modalProps(onClose, { guard })}>
      <div className={`td-sheet ${wide ? 'td-sheet-wide' : ''}`} role="dialog" aria-modal="true" aria-label={label || title}>
        <div className="td-grab" aria-hidden="true" />
        <div className="td-sheet-head">
          <div className="flex-1 min-w-0">
            <h2 className="text-[22px] font-bold leading-tight m-0 truncate">{title}</h2>
            {sub ? <div className="td-sub">{sub}</div> : null}
          </div>
          {right}
          <button type="button" className="td-x" onClick={onClose} aria-label="Close (Esc)"><Icon name="close" size={18} /></button>
        </div>
        <div className="td-sheet-body">{children}</div>
      </div>
    </div>
  );
}

export function Pill({ tone = 'gray', children, title }) {
  const [bg, fg] = TONES[tone] || TONES.gray;
  return <span className="td-pill" style={{ background: bg, color: fg }} title={title}>{children}</span>;
}
export const StagePill = ({ stage }) => <Pill tone={STAGE[stage]?.tone}>{STAGE[stage]?.label || stage}</Pill>;

// Opens or closes only when the person taps it: `open` is just where it starts.
export function Fold({ title, right, open, children }) {
  const [start] = useState(!!open);
  return (
    <details className="td-fold" open={start}>
      <summary><span>{title}</span><span className="flex items-center gap-2 text-[13px] font-normal text-[#6C6C72]">{right}<span className="td-chev"><Icon name="chevronDown" size={16} /></span></span></summary>
      <div className="td-fold-body">{children}</div>
    </details>
  );
}

export function Empty({ title, children, icon = 'inbox' }) {
  return (
    <div className="td-empty">
      <div className="mx-auto td-3 h-12 w-12 rounded-2xl inline-flex items-center justify-center" style={{ background: 'rgba(10,99,206,0.10)', color: '#0A63CE' }}><Icon name={icon} size={22} /></div>
      <b>{title}</b>{children}
    </div>
  );
}

export function Field({ label, children, hint }) {
  return <label className="block"><span className="td-label">{label}</span>{children}{hint ? <span className="td-note block mt-1 px-0.5">{hint}</span> : null}</label>;
}

// iOS switch inside a 44 px tall tap area (the track itself stays the usual size).
export function Toggle({ on, onChange, label, disabled }) {
  return (
    <button type="button" role="switch" aria-checked={!!on} aria-label={label} disabled={disabled} onClick={() => onChange(!on)} className="td-toggle">
      <span className="td-toggle-track" data-on={on ? '1' : '0'}><span className="td-toggle-thumb" /></span>
    </button>
  );
}
