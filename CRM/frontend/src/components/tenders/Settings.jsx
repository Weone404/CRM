// Tenders > Settings: sync health (last runs), the TenderDetail sign-in (Admin), subscription renewal, who can open Tenders.
import { useEffect, useState } from 'react';
import { showToast } from '../../utils/toast';
import { confirmDialog } from '../ui/dialogs';
import { Pill, Fold, Field, Toggle } from './ui';
import { rpc, friendly, RUN_STATUS, when, dateLabel } from './kit';

export default function TenderSettings({ access, onChanged }) {
  const [o, setO] = useState(null);
  const [err, setErr] = useState('');
  const [login, setLogin] = useState('');
  const [pass, setPass] = useState('');
  const [busy, setBusy] = useState('');
  const [people, setPeople] = useState(null);
  const [words, setWords] = useState(null);
  const manage = !!access?.can_manage;
  const admin = !!access?.is_admin;

  const load = () => rpc('api_td_overview').then((r) => { setO(r); setErr(''); setLogin(r?.credentials?.login_id?.value || ''); }).catch((e) => setErr(friendly(e)));
  useEffect(() => { rpc('api_td_meta').then((m) => setWords((m.mute_words || []).join(', '))).catch(() => setWords('')); }, []);
  useEffect(() => { load(); if (admin) rpc('api_td_access_list').then(setPeople).catch(() => setPeople([])); }, [admin]); // eslint-disable-line react-hooks/exhaustive-deps

  const saveCreds = async () => {
    setBusy('creds');
    try {
      await rpc('api_td_credentials_save', { p_login_id: login.trim(), p_password: pass });
      setPass(''); showToast('TenderDetail sign-in saved', 'success'); await load(); onChanged?.();
    } catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };
  const removeCreds = async () => {
    if (!(await confirmDialog('Remove the TenderDetail sign-in?', { message: 'The morning sync stops until it is saved again.', danger: true, confirmText: 'Remove' }))) return;
    try { await rpc('api_td_credentials_remove'); setLogin(''); showToast('Removed', 'success'); await load(); } catch (e) { showToast(friendly(e), 'error'); }
  };
  const saveWords = async () => {
    setBusy('words');
    try {
      const r = await rpc('api_td_mute_save', { p_words: words.split(/[,\n]/).map((w) => w.trim()).filter(Boolean) });
      setWords((r.mute_words || []).join(', ')); showToast('Hide words saved', 'success'); onChanged?.();
    } catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };
  const setAccess = async (p, has, manage) => {
    try {
      await rpc('api_td_access_set', { p_employee: p.employee_id, p_has: has, p_manage: manage });
      setPeople((l) => l.map((x) => (x.employee_id === p.employee_id ? { ...x, has_access: has, can_manage: has && manage } : x)));
    } catch (e) { showToast(friendly(e), 'error'); }
  };

  if (!o) return err ? <div className="td-banner"><span className="flex-1">{err}</span><button type="button" className="td-btn td-btn-sm td-btn-plain" onClick={load}>Try again</button></div> : <div className="td-note p-2">Loading…</div>;
  const last = o.runs?.[0];
  const c = o.credentials || {};

  return (
    <div className="flex flex-col gap-4 max-w-[860px]">
      <div className="td-card td-card-pad flex flex-col gap-2">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <b className="text-[17px]">Morning sync</b>
          {last ? <Pill tone={RUN_STATUS[last.status]?.[1]}>{RUN_STATUS[last.status]?.[0] || last.status}</Pill> : <Pill>Not run yet</Pill>}
        </div>
        <div className="td-note">{o.schedule}. One sign-in per day, reads only your saved queries.</div>
        {last && (
          <div className="text-[14px]">
            Last run {when(last.started_at)} · {last.live_total ?? 0} live · {last.new_count} new · {last.details} notices read
            {o.pending_details ? ` · ${o.pending_details} notices still to read` : ''}
          </div>
        )}
        {last?.error && <div className="td-banner"><span>{last.error}</span></div>}
        {o.renewal_date && (
          <div className={o.renewal_days <= 15 ? 'td-banner' : 'td-note'}>
            TenderDetail subscription renews on <b>{dateLabel(o.renewal_date)}</b>{o.renewal_days <= 15 ? ` (in ${o.renewal_days} day${o.renewal_days === 1 ? '' : 's'}). Renew it, or the morning sync stops.` : ''}
          </div>
        )}
      </div>

      <div className="td-card td-card-pad flex flex-col gap-3">
        <b className="text-[17px]">Hide words</b>
        <div className="td-note">Tenders whose title contains one of these stay out of the list and the counts (for example: book, isbn, selfie point, trees). Search still finds them, and the list offers “show hidden”.</div>
        <textarea className="td-textarea" style={{ minHeight: 70 }} value={words ?? ''} onChange={(e) => setWords(e.target.value)} disabled={!manage || words === null}
          placeholder="Separate with commas" aria-label="Hide words" />
        {manage ? <div><button type="button" className="td-btn td-btn-sm" onClick={saveWords} disabled={busy === 'words' || words === null}>{busy === 'words' ? 'Saving…' : 'Save hide words'}</button></div>
          : <div className="td-note">Only Admin or a Tenders manager can change these.</div>}
      </div>

      <div className="td-card td-card-pad flex flex-col gap-3">
        <b className="text-[17px]">TenderDetail sign-in</b>
        <div className="td-note">Kept in Supabase Vault (also listed in Setup › Connections &amp; keys). The password is never shown again.</div>
        <div className="flex flex-wrap gap-2">
          <Pill tone={c.login_set ? 'green' : 'orange'}>{c.login_set ? 'Login ID saved' : 'No Login ID'}</Pill>
          <Pill tone={c.password_set ? 'green' : 'orange'}>{c.password_set ? 'Password saved' : 'No password'}</Pill>
          {c.updated_at ? <span className="td-note">changed {when(c.updated_at)}</span> : null}
        </div>
        {admin ? (
          <>
            <div className="grid gap-3 sm:grid-cols-2">
              <Field label="Login ID"><input className="td-input" value={login} onChange={(e) => setLogin(e.target.value)} autoComplete="off" /></Field>
              <Field label={c.password_set ? 'New password (leave empty to keep)' : 'Password'}>
                <input className="td-input" type="password" value={pass} onChange={(e) => setPass(e.target.value)} autoComplete="new-password" />
              </Field>
            </div>
            <div className="flex flex-wrap gap-2">
              <button type="button" className="td-btn td-btn-sm" onClick={saveCreds} disabled={busy === 'creds' || (!login.trim() && !pass)}>{busy === 'creds' ? 'Saving…' : 'Save'}</button>
              {(c.login_set || c.password_set) && <button type="button" className="td-btn td-btn-sm td-btn-danger" onClick={removeCreds}>Remove</button>}
            </div>
          </>
        ) : <div className="td-note">Only Admin can change the sign-in.</div>}
      </div>

      <Fold title="Sync history" right={`${o.runs?.length || 0} runs`}>
        {(o.runs || []).map((r) => (
          <div key={r.id} className="flex flex-wrap items-center gap-2 text-[14px]">
            <Pill tone={RUN_STATUS[r.status]?.[1]}>{RUN_STATUS[r.status]?.[0] || r.status}</Pill>
            <span>{when(r.started_at)}</span>
            <span className="td-note">{r.kind} · {r.live_total ?? '–'} live · {r.new_count} new · {r.details} notices{r.error ? ` · ${r.error}` : ''}</span>
          </div>
        ))}
        {!o.runs?.length && <div className="td-note">No runs yet.</div>}
      </Fold>

      <Fold title="Saved queries on TenderDetail" right={`${(o.queries || []).filter((q) => q.active).length}`}>
        <div className="td-note">Read from your TenderDetail dashboard on every sync. Add or change queries there.</div>
        {(o.queries || []).map((q) => (
          <div key={q.id} className="flex flex-wrap items-center gap-2 text-[14px]">
            <b>{q.name}</b><span className="td-note">{q.live_count ?? '–'} live · renews {dateLabel(q.renewal_date) || '–'}</span>
            {!q.active && <Pill>No longer on the dashboard</Pill>}
          </div>
        ))}
      </Fold>

      {admin && (
        <Fold title="Who can open Tenders">
          <div className="td-note">Admin always can. Managers can also press Refresh now.</div>
          {(people || []).map((p) => (
            <div key={p.employee_id} className="flex items-center gap-3">
              <div className="flex-1 min-w-0"><div className="font-medium truncate">{p.name}</div><div className="td-note">{p.department || ''}</div></div>
              <span className="td-note">Open</span><Toggle on={p.has_access} label={`${p.name} can open Tenders`} onChange={(v) => setAccess(p, v, v && p.can_manage)} />
              <span className="td-note">Manager</span><Toggle on={p.can_manage} disabled={!p.has_access} label={`${p.name} is a Tenders manager`} onChange={(v) => setAccess(p, true, v)} />
            </div>
          ))}
          {people && !people.length && <div className="td-note">No other active staff.</div>}
        </Fold>
      )}
    </div>
  );
}
