// Fleet: the small shared pieces (Edge Function call, place picker, sheet frame, contact buttons).
import { useEffect, useRef, useState } from 'react';
import { supabase, SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from '../../backend/supabaseClient';
import { rpc } from '../adsKit';
import { modalProps } from '../ui/overlay';
import Icon from '../icons';
import { telHref, waHref, isMobile } from './kit';

export async function fleetFn(body) {
  const { data } = await supabase.auth.getSession();
  const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 150000);
  try {
    const res = await fetch(`${SUPABASE_URL}/functions/v1/crm-fleet`, {
      method: 'POST', signal: ctl.signal,
      headers: { 'Content-Type': 'application/json', apikey: SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${data.session?.access_token || ''}` },
      body: JSON.stringify(body),
    });
    const out = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(out.detail || (res.status === 404 ? 'The Fleet service is not deployed yet (crm-fleet)' : `Request failed (${res.status})`));
    return out;
  } finally { clearTimeout(t); }
}

// Right-hand drawer on laptops, bottom sheet on phones. Esc / outside tap closes.
export function Sheet({ onClose, head, children, label }) {
  const ref = useRef(null);
  useEffect(() => { ref.current?.focus(); const o = document.body.style.overflow; document.body.style.overflow = 'hidden'; return () => { document.body.style.overflow = o; }; }, []);
  return (
    <div className="fl-sheet-wrap fl" {...modalProps(onClose)}>
      <div className="fl-sheet" role="dialog" aria-modal="true" aria-label={label} tabIndex={-1} ref={ref}>
        <div className="fl-sheet-head"><div className="fl-grab" />{head}</div>
        {children}
      </div>
    </div>
  );
}

export function CloseX({ onClick }) {
  return <button type="button" className="fl-x shrink-0" onClick={onClick} aria-label="Close (Esc)"><Icon name="close" size={18} /></button>;
}

// Airport / heliport / city search. value: {code, name, city, ...} or null.
export function PlacePicker({ value, onChange, placeholder = 'City or airport', autoFocus, label }) {
  const [q, setQ] = useState(value ? (value.city || value.name) : '');
  const [list, setList] = useState([]);
  const [open, setOpen] = useState(false);
  const [hi, setHi] = useState(0);
  const seq = useRef(0);
  useEffect(() => { if (value) setQ(value.city ? `${value.city} · ${value.code || value.ident}` : value.name); }, [value?.ident]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    const term = q.replace(/ · [A-Z0-9-]+$/, '').trim();
    if (!open || term.length < 2) { setList([]); return undefined; }
    const my = ++seq.current;
    const t = setTimeout(() => rpc('api_fleet_place_search', { p_q: term, p_limit: 7 }).then((r) => { if (my === seq.current) { setList(r || []); setHi(0); } }, () => {}), 160);
    return () => clearTimeout(t);
  }, [q, open]);
  const pick = (p) => { onChange(p); setOpen(false); setQ(p.city ? `${p.city} · ${p.code || p.ident}` : p.name); };
  return (
    <div className="fl-pick">
      {label && <div className="text-[12px] font-semibold text-[rgba(60,60,67,0.62)] mb-1">{label}</div>}
      <input className="fl-input" value={q} placeholder={placeholder} autoFocus={autoFocus} aria-label={label || placeholder}
        onChange={(e) => { setQ(e.target.value); setOpen(true); if (!e.target.value) onChange(null); }}
        onFocus={() => setOpen(true)} onBlur={() => setTimeout(() => setOpen(false), 150)}
        onKeyDown={(e) => {
          if (!list.length) return;
          if (e.key === 'ArrowDown') { e.preventDefault(); setHi((h) => Math.min(list.length - 1, h + 1)); }
          if (e.key === 'ArrowUp') { e.preventDefault(); setHi((h) => Math.max(0, h - 1)); }
          if (e.key === 'Enter') { e.preventDefault(); pick(list[hi]); }
        }} />
      {open && list.length > 0 && (
        <div className="fl-pick-list" role="listbox">
          {list.map((p, i) => (
            <button key={p.ident} type="button" role="option" aria-selected={i === hi} onMouseDown={(e) => e.preventDefault()} onClick={() => pick(p)}>
              <span className="w-9 h-9 rounded-xl grid place-items-center shrink-0" style={{ background: p.kind === 'heliport' ? 'rgba(255,179,64,0.14)' : 'rgba(10,99,206,0.08)', color: p.kind === 'heliport' ? '#B86E00' : '#0A63CE' }}>
                <Icon name={p.kind === 'heliport' ? 'pin' : 'plane'} size={17} />
              </span>
              <span className="min-w-0">
                <span className="block font-semibold text-[14px] truncate">{p.city || p.name} <span className="fl-mono text-[12px] text-[rgba(60,60,67,0.6)]">{p.iata || p.code}</span></span>
                <span className="block text-[12px] text-[rgba(60,60,67,0.6)] truncate">{p.name}{p.runway_ft ? ` · runway ${p.runway_ft.toLocaleString('en-IN')} ft` : ''}{p.approx ? ' · approximate position' : ''}</span>
              </span>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

const WA = <svg width="20" height="20" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M20.5 3.5A11.8 11.8 0 0 0 1.9 17.7L.5 23.5l6-1.6A11.8 11.8 0 0 0 20.5 3.5Zm-8.6 18.1c-1.8 0-3.5-.5-5-1.4l-.4-.2-3.6.9 1-3.5-.2-.4a9.8 9.8 0 1 1 8.2 4.6Zm5.4-7.3c-.3-.1-1.7-.9-2-1s-.5-.1-.7.1-.8 1-.9 1.2-.3.2-.6.1a8 8 0 0 1-4-3.5c-.3-.5.3-.5.9-1.6.1-.2 0-.4 0-.5l-.9-2.2c-.2-.6-.5-.5-.7-.5h-.6a1.1 1.1 0 0 0-.8.4 3.4 3.4 0 0 0-1 2.5 5.9 5.9 0 0 0 1.2 3.1 13.4 13.4 0 0 0 5.2 4.6c1.9.8 2.7.9 3.6.7a3.1 3.1 0 0 0 2-1.4 2.5 2.5 0 0 0 .2-1.4c-.1-.1-.3-.2-.6-.3Z" /></svg>;
export const WaIcon = WA;

// Call / WhatsApp / Email / Copy for an operator. WhatsApp only for mobile numbers (DGCA lists mostly office landlines).
export function ContactRow({ phone, whatsapp, email, waText, onCalled }) {
  const wa = whatsapp || (isMobile(phone) ? phone : '');
  const items = [
    phone && <a key="c" href={telHref(phone)} onClick={onCalled}><Icon name="phone" size={20} />Call</a>,
    wa && <a key="w" href={waHref(wa, waText)} target="_blank" rel="noreferrer noopener" style={{ color: '#1FA855', background: 'rgba(31,168,85,0.08)' }}>{WA}WhatsApp</a>,
    email && <a key="e" href={`mailto:${email}`}><Icon name="mail" size={20} />Email</a>,
    phone && <button key="p" type="button" onClick={() => navigator.clipboard?.writeText(phone)}><Icon name="copy" size={20} />Copy</button>,
  ].filter(Boolean);
  return <div className="fl-act" style={{ gridTemplateColumns: `repeat(${items.length}, minmax(0, 1fr))` }}>{items}</div>;
}
