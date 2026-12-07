// MEBAA > add or change a meeting. Times are Dubai time. An overlap asks "Book anyway?".
import { useMemo, useState } from 'react';
import { confirmDialog } from '../ui/dialogs';
import { showToast } from '../../utils/toast';
import { Sheet, Field } from './ui';
import { rpc, saveOrQueue, friendly, SHOW_DAYS, dayLabel } from './kit';

export default function MeetingSheet({ meeting, company, companies, onClose, onSaved }) {
  const editing = !!meeting?.id;
  const [f, setF] = useState(() => ({
    company_id: meeting?.company_id ?? company?.id ?? null,
    date: meeting?.meet_date || SHOW_DAYS[0],
    other: meeting?.meet_date && !SHOW_DAYS.includes(meeting.meet_date),
    time: meeting?.start_time || '10:00',
    duration: meeting?.duration_min || 20,
    location: meeting?.location || company?.stand || '',
    notes: meeting?.notes || '',
    status: meeting?.status || 'planned',
  }));
  const [q, setQ] = useState('');
  const [busy, setBusy] = useState(false);
  const set = (k, v) => setF((x) => ({ ...x, [k]: v }));
  const picked = companies.find((c) => c.id === f.company_id);
  const matches = useMemo(() => {
    const t = q.trim().toLowerCase();
    if (!t) return [];
    return companies.filter((c) => c.company.toLowerCase().includes(t) || (c.category || '').toLowerCase().includes(t)).slice(0, 6);
  }, [q, companies]);

  const save = async (force = false, status = f.status) => {
    if (!f.company_id) { showToast('Pick a company', 'error'); return; }
    if (!f.date || !f.time) { showToast('Pick a date and a time', 'error'); return; }
    setBusy(true);
    const args = { p_id: meeting?.id || null, p_company: f.company_id, p_date: f.date, p_time: f.time, p_duration: Number(f.duration),
      p_location: f.location, p_notes: f.notes, p_status: status, p_force: force };
    try {
      const r = await saveOrQueue({ fn: 'api_mebaa_meeting_save', args, label: `Meeting with ${picked?.company || 'a company'}` });
      showToast(r.queued ? 'Saved on phone, will sync' : editing ? 'Meeting saved' : 'Meeting booked', r.queued ? 'info' : 'success');
      onSaved?.(r.queued ? null : r.data, r.queued ? { ...args, company: picked?.company } : null);
      onClose();
    } catch (e) {
      if (e.code === 'PT409' && !force) {
        setBusy(false);
        if (await confirmDialog('Book anyway?', { message: `${friendly(e)}. You can still book it.`, confirmText: 'Book anyway' })) return save(true, status);
        return;
      }
      showToast(friendly(e), 'error');
    } finally { setBusy(false); }
  };

  const remove = async () => {
    if (!(await confirmDialog('Delete this meeting?', { confirmText: 'Delete', danger: true }))) return;
    setBusy(true);
    try { await rpc('api_mebaa_meeting_delete', { p_id: meeting.id }); showToast('Meeting deleted', 'success'); onSaved?.(); onClose(); }
    catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(false); }
  };

  return (
    <Sheet onClose={onClose} title={editing ? 'Meeting' : 'Add meeting'} sub="Times are Dubai time (UTC+4)" guard>
      {editing && (
        <div className="mb-card mb-card-pad">
          <div className="mb-label">How did it go?</div>
          <div className="flex flex-wrap gap-2">
            {[['done', 'Done'], ['missed', 'Missed'], ['cancelled', 'Cancelled'], ['planned', 'Planned']].map(([v, l]) => (
              <button key={v} type="button" className="mb-chip" aria-pressed={f.status === v} onClick={() => set('status', v)}>{l}</button>
            ))}
          </div>
        </div>
      )}
      <Field label="Company">
        {picked && !q ? (
          <div className="flex items-center gap-2">
            <div className="mb-input flex items-center font-semibold">{picked.company}</div>
            {!company && <button type="button" className="mb-btn mb-btn-plain" onClick={() => { set('company_id', null); setQ(''); }}>Change</button>}
          </div>
        ) : (
          <div>
            <input className="mb-input" autoFocus placeholder="Search a company" value={q} onChange={(e) => setQ(e.target.value)} />
            {matches.length > 0 && (
              <div className="mb-list mt-2">
                {matches.map((c) => (
                  <button key={c.id} type="button" className="mb-row" style={{ minHeight: 48 }} onClick={() => { set('company_id', c.id); if (!f.location && c.stand) set('location', c.stand); setQ(''); }}>
                    <div className="mb-row-main"><div className="mb-row-title text-[15px]">{c.company}</div><div className="mb-row-sub">{c.category}</div></div>
                  </button>
                ))}
              </div>
            )}
          </div>
        )}
      </Field>
      <div>
        <span className="mb-label">Day</span>
        <div className="mb-chips flex-wrap">
          {SHOW_DAYS.map((d) => <button key={d} type="button" className="mb-chip" aria-pressed={!f.other && f.date === d} onClick={() => setF((x) => ({ ...x, date: d, other: false }))}>{dayLabel(d)}</button>)}
          <button type="button" className="mb-chip" aria-pressed={!!f.other} onClick={() => setF((x) => ({ ...x, other: true, date: SHOW_DAYS.includes(x.date) ? '' : x.date }))}>Another day</button>
        </div>
        {f.other && <input className="mb-input mt-2" type="date" value={f.date} onChange={(e) => set('date', e.target.value)} aria-label="Date" />}
      </div>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Time (Dubai)"><input className="mb-input" type="time" step="300" value={f.time} onChange={(e) => set('time', e.target.value)} /></Field>
        <Field label="Length">
          <select className="mb-select" value={f.duration} onChange={(e) => set('duration', e.target.value)}>
            {[15, 20, 30, 45, 60].map((m) => <option key={m} value={m}>{m} min</option>)}
          </select>
        </Field>
      </div>
      <Field label="Where"><input className="mb-input" value={f.location} placeholder="Stand, hall or a video call" onChange={(e) => set('location', e.target.value)} /></Field>
      <Field label="Notes"><textarea className="mb-textarea" style={{ minHeight: 80 }} value={f.notes} onChange={(e) => set('notes', e.target.value)} placeholder="Who you are meeting, what to bring" /></Field>
      <div className="flex flex-wrap gap-2 justify-between">
        {editing ? <button type="button" className="mb-btn mb-btn-danger" disabled={busy} onClick={remove}>Delete</button> : <span />}
        <div className="flex gap-2">
          <button type="button" className="mb-btn mb-btn-plain" onClick={onClose}>Cancel</button>
          <button type="button" className="mb-btn" disabled={busy} onClick={() => save(false)}>{busy ? 'Saving…' : editing ? 'Save' : 'Book meeting'}</button>
        </div>
      </div>
    </Sheet>
  );
}
