// Lead settings on the Leads page (Admin only): the retry plan for unanswered calls (how many tries, the wait between
// them) and who may mark a lead Invalid besides Admin. Data: api_lead_settings / api_lead_settings_save (migration 151).
import { useEffect, useState } from 'react';
import Icon from '../icons';
import { rpc } from '../adsKit';
import { showToast } from '../../utils/toast';
import { Switch } from '../ui/AppleControls';
import './leads.css';

const WAITS = [[0.25, '15 min'], [0.5, '30 min'], [1, '1 h'], [2, '2 h'], [4, '4 h'], [24, 'Next day'], [48, '2 days'], [72, '3 days'], [168, '1 week']];
const waitLabel = (h) => (WAITS.find(([v]) => v === h) || [, `${h} h`])[1];

export default function LeadSettingsCard() {
  const [s, setS] = useState(null);
  const [open, setOpen] = useState(false);
  const [tries, setTries] = useState(3);
  const [gaps, setGaps] = useState([2, 24]);
  const [marks, setMarks] = useState([]);
  const [busy, setBusy] = useState(false);
  const load = () => rpc('api_lead_settings').then((x) => {
    setS(x); setTries(x.retry?.max_attempts || 3); setGaps(x.retry?.gaps_hours || [2, 24]); setMarks(x.invalid_markers || []);
  }, () => setS(null));
  useEffect(() => { load(); }, []);
  if (!s?.is_admin) return null;

  const setTryCount = (n) => {
    const k = Math.min(10, Math.max(1, n));
    setTries(k);
    setGaps((g) => Array.from({ length: k - 1 }, (_, i) => g[i] ?? g[g.length - 1] ?? 24));
  };
  const save = async () => {
    setBusy(true);
    try { const x = await rpc('api_lead_settings_save', { p_data: { retry: { max_attempts: tries, gaps_hours: gaps }, invalid_markers: marks } }); setS(x); setOpen(false); showToast('Lead settings saved', 'success'); }
    catch (e) { showToast(e.message, 'error'); } finally { setBusy(false); }
  };
  const people = (s.people || []).filter((p) => p.department !== 'Admin');
  const plan = `${s.retry?.max_attempts || 3} tries${(s.retry?.gaps_hours || []).length ? ` · waits ${(s.retry.gaps_hours).map(waitLabel).join(', ')}` : ''}`;

  return (
    <div className="glass-card p-3 mb-3" data-testid="lead-settings">
      <button type="button" className="w-full flex items-center gap-3 text-left" aria-expanded={open} onClick={() => setOpen(!open)}>
        <span className="lp-ico" style={{ background: '#8E8E931F', color: '#636366' }}><Icon name="settings" size={16} /></span>
        <span className="min-w-0 flex-1">
          <span className="block text-[15px] font-semibold text-glass-primary">Lead settings</span>
          <span className="block text-[12px] text-glass-muted truncate">No answer: {plan} · Mark invalid: Admin{(s.invalid_markers || []).length ? ` + ${s.invalid_markers.length}` : ' only'}</span>
        </span>
        <Icon name={open ? 'chevronDown' : 'chevronRight'} size={16} />
      </button>
      {open && (
        <div className="mt-3 space-y-4 lp-reveal">
          <div>
            <div className="lp-label">When nobody answers</div>
            <div className="flex items-center gap-3 mb-2">
              <span className="text-[14px] text-glass-secondary flex-1">Calls before the lead closes as Unreachable</span>
              <div className="flex items-center gap-1" role="group" aria-label="Number of tries">
                <button type="button" className="lp-iconbtn" aria-label="One try less" disabled={tries <= 1} onClick={() => setTryCount(tries - 1)}>−</button>
                <span className="w-6 text-center text-[16px] font-bold tabular-nums" data-testid="tries">{tries}</span>
                <button type="button" className="lp-iconbtn" aria-label="One try more" disabled={tries >= 10} onClick={() => setTryCount(tries + 1)}>+</button>
              </div>
            </div>
            <div className="space-y-2">
              {gaps.map((g, i) => (
                <label key={i} className="flex items-center gap-3">
                  <span className="text-[13px] text-glass-secondary flex-1">After try {i + 1}, wait</span>
                  <select className="glass-input px-3 py-2 rounded-xl text-[14px]" value={g} aria-label={`Wait after try ${i + 1}`}
                    onChange={(e) => setGaps(gaps.map((x, j) => (j === i ? Number(e.target.value) : x)))}>
                    {WAITS.some(([v]) => v === g) ? null : <option value={g}>{g} h</option>}
                    {WAITS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
                  </select>
                </label>
              ))}
            </div>
            <p className="text-[12px] text-glass-muted mt-2">Each retry goes on Today and the caller's tasks. An unreachable lead reopens on its own if they enquire again.</p>
          </div>
          <div>
            <div className="lp-label">Who can mark a lead Invalid</div>
            <p className="text-[12px] text-glass-muted mb-2">Admin always can. Invalid leads leave the counts, stop WhatsApp, and Meta is told they were not real.</p>
            <div className="space-y-1.5">
              {people.map((p) => (
                <div key={p.id} className="flex items-center gap-3">
                  <span className="text-[14px] text-glass-primary flex-1 truncate">{p.name}<span className="text-glass-muted text-[12px]"> · {p.department}</span></span>
                  <Switch size="sm" label={`${p.name} can mark Invalid`} on={marks.includes(p.id)}
                    onChange={(on) => setMarks(on ? [...marks, p.id] : marks.filter((x) => x !== p.id))} />
                </div>
              ))}
              {!people.length && <div className="text-[13px] text-glass-muted">No Sales team members yet.</div>}
            </div>
          </div>
          <div className="flex gap-2">
            <button type="button" className="lp-btn lp-btn-soft" onClick={() => { setOpen(false); load(); }}>Cancel</button>
            <button type="button" className="lp-btn lp-btn-primary flex-1" disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Save settings'}</button>
          </div>
        </div>
      )}
    </div>
  );
}
