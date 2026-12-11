// Tenders > Aviation auctions > Sellers & contacts: every bank, department, liquidator and auctioneer the checks have found,
// with the latest contact details and when we last drafted an inquiry. Editable (person, email, phone, notes).
import { useEffect, useState } from 'react';
import { showToast } from '../../utils/toast';
import Icon from '../icons';
import { Empty } from './ui';
import { rpc, friendly, when } from './kit';
import { SELLER_TYPES, flag } from './av';

export default function AvContacts() {
  const [rows, setRows] = useState(null);
  const [q, setQ] = useState('');
  const [edit, setEdit] = useState(null);
  const [err, setErr] = useState('');
  const load = (term = q) => rpc('api_av_contacts', { p_q: term || null }).then((r) => { setRows(r); setErr(''); }).catch((e) => setErr(friendly(e)));
  useEffect(() => { const t = setTimeout(() => load(q), 300); return () => clearTimeout(t); }, [q]); // eslint-disable-line react-hooks/exhaustive-deps

  const save = async () => {
    try {
      const r = await rpc('api_av_contact_save', { p_id: edit.id, p_patch: { person: edit.person, email: edit.email, phone: edit.phone, notes: edit.notes } });
      setRows((xs) => xs.map((x) => (x.id === r.id ? { ...x, ...r } : x)));
      setEdit(null); showToast('Contact saved', 'success');
    } catch (e) { showToast(friendly(e), 'error'); }
  };

  return (
    <div className="flex flex-col gap-2">
      <input className="td-input" type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search seller or email" aria-label="Search sellers" />
      {err && <div className="td-banner"><span className="flex-1">{err}</span></div>}
      {rows && !rows.length ? <Empty title="No sellers yet" icon="globe">Sellers appear here as auctions are found.</Empty> : null}
      {(rows || []).map((c) => (
        <div key={c.id} className="td-card td-card-pad">
          {edit?.id === c.id ? (
            <div className="flex flex-col gap-2">
              <b>{c.org}</b>
              <input className="td-input" value={edit.person || ''} onChange={(e) => setEdit({ ...edit, person: e.target.value })} placeholder="Contact person" />
              <input className="td-input" value={edit.email || ''} onChange={(e) => setEdit({ ...edit, email: e.target.value })} placeholder="Email" />
              <input className="td-input" value={edit.phone || ''} onChange={(e) => setEdit({ ...edit, phone: e.target.value })} placeholder="Phone" />
              <textarea className="td-textarea" value={edit.notes || ''} onChange={(e) => setEdit({ ...edit, notes: e.target.value })} placeholder="Notes" maxLength={2000} />
              <div className="flex gap-2">
                <button type="button" className="td-btn td-btn-sm" onClick={save}>Save</button>
                <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => setEdit(null)}>Cancel</button>
              </div>
            </div>
          ) : (
            <div className="flex flex-wrap items-start gap-2">
              <div className="min-w-0 flex-1">
                <div className="text-[15px] font-semibold">{flag(c.country)} {c.org}</div>
                <div className="td-facts">
                  {c.org_type && <span>{SELLER_TYPES[c.org_type] || c.org_type}</span>}
                  <span>{c.auctions} auction{c.auctions === 1 ? '' : 's'}</span>
                  {c.last_draft_at ? <span>Inquiry drafted {when(c.last_draft_at)}</span> : <span>Not contacted yet</span>}
                </div>
                <div className="flex flex-wrap items-center gap-2 mt-1 text-[13.5px]">
                  {c.person && <span>{c.person}</span>}
                  {c.email && <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => { navigator.clipboard?.writeText(c.email); showToast('Email copied', 'success'); }}><Icon name="mail" size={14} />{c.email}</button>}
                  {c.phone && <a className="td-btn td-btn-sm td-btn-plain" href={`tel:${c.phone.replace(/[^\d+]/g, '')}`}><Icon name="phone" size={14} />{c.phone}</a>}
                  {c.website && <a className="td-btn td-btn-sm td-btn-plain" href={c.website} target="_blank" rel="noopener noreferrer"><Icon name="external" size={14} />Website</a>}
                </div>
                {c.notes && <div className="td-note mt-1 whitespace-pre-line">{c.notes}</div>}
              </div>
              <button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={() => setEdit(c)}>Edit</button>
            </div>
          )}
        </div>
      ))}
    </div>
  );
}
