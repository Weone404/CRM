// MEBAA > Settings: mailbox (Check now, test email), sending pace, follow-up texts, who can open MEBAA, contacts import.
import { useEffect, useState } from 'react';
import { confirmDialog } from '../ui/dialogs';
import { showToast } from '../../utils/toast';
import { parseCsv } from '../../utils/csv';
import { Fold, Field, Pill, Toggle } from './ui';
import { rpc, mebaaFn, friendly, when } from './kit';

export default function Settings({ access, onChanged }) {
  const manage = !!access?.can_manage;
  const admin = !!access?.is_admin;
  const [s, setS] = useState(null);
  const [err, setErr] = useState('');
  const load = () => (manage ? rpc('api_mebaa_settings').then((r) => { setS(r); setErr(''); }).catch((e) => setErr(friendly(e))) : Promise.resolve());
  useEffect(() => { load(); }, [manage]); // eslint-disable-line react-hooks/exhaustive-deps

  if (!manage) {
    return (
      <div className="mb-card mb-card-pad">
        <div className="font-semibold">Settings</div>
        <div className="mb-note mt-1">Only people who can send MEBAA emails can change the mailbox and texts. Ask Admin if you need this.</div>
      </div>
    );
  }
  if (err) return <div className="mb-banner"><span>{err}</span></div>;
  if (!s) return <div className="mb-note p-4">Loading settings…</div>;
  return (
    <div className="flex flex-col gap-3">
      <Mailbox s={s} reload={() => { load(); onChanged?.(); }} />
      <Pace s={s} reload={load} />
      <Texts s={s} reload={load} />
      <Import onDone={onChanged} />
      {admin && <People />}
    </div>
  );
}

function Mailbox({ s, reload }) {
  const snd = s.sender || {};
  const [f, setF] = useState({ username: snd.username || '', host: snd.host || 'host2.dnsinweb.com', from_name: snd.from_name || '', reply_to: snd.reply_to || '', password: '' });
  const [busy, setBusy] = useState('');
  const [check, setCheck] = useState(null);
  const [to, setTo] = useState('');
  const set = (k, v) => setF((x) => ({ ...x, [k]: v }));
  const ready = !!snd.username && !!s.password?.set;

  const save = async () => {
    setBusy('save');
    try {
      await rpc('api_mebaa_sender_save', { p_cfg: { username: f.username, host: f.host, from_name: f.from_name, reply_to: f.reply_to }, p_password: f.password || null });
      setF((x) => ({ ...x, password: '' })); showToast('Mailbox saved', 'success'); reload();
    } catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };
  const doCheck = async () => {
    setBusy('check'); setCheck(null);
    try { const r = await mebaaFn('check'); setCheck(r); if (r.ok) reload(); } catch (e) { setCheck({ ok: false, detail: friendly(e) }); } finally { setBusy(''); }
  };
  const test = async () => {
    setBusy('test');
    try { const r = await mebaaFn('test', { to }); showToast(r.warning ? `Test sent. ${r.warning}` : `Test sent to ${to}. Check that inbox and the Sent folder.`, r.warning ? 'info' : 'success'); }
    catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(''); }
  };

  return (
    <Fold title="Mailbox" open={!ready} right={ready ? <Pill tone="green">Set up</Pill> : <Pill tone="orange">Needs setup</Pill>}>
      <div className="mb-note">Emails go from this company mailbox (HIOX). Use a separate mailbox for MEBAA: partnership@weoneaviation.in belongs to FlightBridge AI.</div>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Mailbox address"><input className="mb-input" type="email" value={f.username} onChange={(e) => set('username', e.target.value)} placeholder="nitin@weoneaviation.in" autoComplete="off" /></Field>
        <Field label="Mail server"><input className="mb-input" value={f.host} onChange={(e) => set('host', e.target.value)} placeholder="host2.dnsinweb.com" autoComplete="off" /></Field>
        <Field label="Sender name"><input className="mb-input" value={f.from_name} onChange={(e) => set('from_name', e.target.value)} /></Field>
        <Field label="Replies go to (optional)" hint="Leave empty to receive replies in the same mailbox (needed for reply tracking)."><input className="mb-input" type="email" value={f.reply_to} onChange={(e) => set('reply_to', e.target.value)} autoComplete="off" /></Field>
        <Field label="Password" hint={s.password?.set ? `Saved (ends …${s.password.last4}, ${when(s.password.updated_at)}). Leave empty to keep it.` : 'Not saved yet.'}>
          <input className="mb-input" type="password" value={f.password} onChange={(e) => set('password', e.target.value)} autoComplete="new-password" />
        </Field>
        <div className="flex items-end"><button type="button" className="mb-btn w-full" disabled={!!busy} onClick={save}>{busy === 'save' ? 'Saving…' : 'Save mailbox'}</button></div>
      </div>
      <div className="flex flex-wrap items-center gap-2">
        <button type="button" className="mb-btn mb-btn-soft" disabled={!ready || !!busy} onClick={doCheck}>{busy === 'check' ? 'Checking…' : 'Check now'}</button>
        {snd.sent_folder ? <span className="mb-note">Sent copies go to “{snd.sent_folder}”.</span> : null}
      </div>
      {check && <div className="mb-banner" style={check.ok ? { background: 'rgba(52,199,89,0.10)', borderColor: 'rgba(52,199,89,0.25)' } : undefined}><span>{check.ok ? '✓ ' : ''}{check.detail}</span></div>}
      <div className="flex flex-wrap gap-2 items-end">
        <div className="flex-1 min-w-[220px]"><Field label="Send a test to"><input className="mb-input" type="email" value={to} onChange={(e) => setTo(e.target.value)} placeholder="your own address" /></Field></div>
        <button type="button" className="mb-btn mb-btn-plain" disabled={!ready || !to || !!busy} onClick={test}>{busy === 'test' ? 'Sending…' : 'Send test'}</button>
      </div>
    </Fold>
  );
}

function Pace({ s, reload }) {
  const [f, setF] = useState({ throttle_seconds: Number(s.throttle_seconds ?? 5), max_per_hour: Number(s.max_per_hour ?? 40), append_to_sent: s.append_to_sent !== false });
  const save = () => rpc('api_mebaa_settings_save', { p_patch: { throttle_seconds: Number(f.throttle_seconds), max_per_hour: Number(f.max_per_hour), append_to_sent: f.append_to_sent } })
    .then(() => { showToast('Saved', 'success'); reload(); }, (e) => showToast(friendly(e), 'error'));
  return (
    <Fold title="Sending pace" right={`${f.max_per_hour} per hour`}>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Seconds between emails" hint="2 to 120"><input className="mb-input" type="number" min={2} max={120} value={f.throttle_seconds} onChange={(e) => setF({ ...f, throttle_seconds: e.target.value })} /></Field>
        <Field label="Most emails per hour" hint="Set this to your mail host's limit (ask HIOX)"><input className="mb-input" type="number" min={1} max={500} value={f.max_per_hour} onChange={(e) => setF({ ...f, max_per_hour: e.target.value })} /></Field>
      </div>
      <div className="flex items-center justify-between gap-3">
        <div><div className="font-semibold text-[15px]">Keep a copy in Sent</div><div className="mb-note">So every email shows in the mailbox's Sent folder.</div></div>
        <Toggle label="Keep a copy in Sent" on={f.append_to_sent} onChange={(v) => setF({ ...f, append_to_sent: v })} />
      </div>
      <div className="flex justify-end"><button type="button" className="mb-btn" onClick={save}>Save</button></div>
    </Fold>
  );
}

function Texts({ s, reload }) {
  const keys = ['followup1_subject', 'followup1_body', 'followup2_subject', 'followup2_body', 'signature'];
  const [f, setF] = useState(() => Object.fromEntries(keys.map((k) => [k, typeof s[k] === 'string' ? s[k] : ''])));
  const save = () => rpc('api_mebaa_settings_save', { p_patch: f }).then(() => { showToast('Texts saved', 'success'); reload(); }, (e) => showToast(friendly(e), 'error'));
  return (
    <Fold title="Follow-up texts">
      <div className="mb-note">{'{company}'} becomes the company name, {'{subject}'} the first email's subject, {'{signature}'} the signature below. Follow-up 1 goes 3 days after the first email, follow-up 2 after 10 days (India dates).</div>
      <Field label="Follow-up 1 subject"><input className="mb-input" value={f.followup1_subject} onChange={(e) => setF({ ...f, followup1_subject: e.target.value })} /></Field>
      <Field label="Follow-up 1 text"><textarea className="mb-textarea" rows={8} value={f.followup1_body} onChange={(e) => setF({ ...f, followup1_body: e.target.value })} /></Field>
      <Field label="Follow-up 2 subject"><input className="mb-input" value={f.followup2_subject} onChange={(e) => setF({ ...f, followup2_subject: e.target.value })} /></Field>
      <Field label="Follow-up 2 text"><textarea className="mb-textarea" rows={7} value={f.followup2_body} onChange={(e) => setF({ ...f, followup2_body: e.target.value })} /></Field>
      <Field label="Signature"><textarea className="mb-textarea" rows={10} value={f.signature} onChange={(e) => setF({ ...f, signature: e.target.value })} /></Field>
      <div className="flex justify-end"><button type="button" className="mb-btn" onClick={save}>Save texts</button></div>
    </Fold>
  );
}

function Import({ onDone }) {
  const [rows, setRows] = useState(null);
  const [pv, setPv] = useState(null);
  const [busy, setBusy] = useState(false);
  const read = async (text) => {
    const [head = [], ...body] = parseCsv(text);
    const cols = head.map((h) => h.trim().toLowerCase().replace(/[^a-z_]/g, ''));
    const at = (names) => cols.findIndex((c) => names.includes(c));
    const iNo = at(['list_no', 'no', 'listno']); const iName = at(['contact_name', 'name']); const iMail = at(['contact_email', 'email', 'toemail']); const iPh = at(['contact_phone', 'phone']);
    if (iNo < 0 || iMail < 0) { showToast('The CSV needs the columns list_no and contact_email', 'error'); return; }
    const r = body.map((x) => ({ list_no: x[iNo], contact_name: iName >= 0 ? x[iName] : '', contact_email: x[iMail], contact_phone: iPh >= 0 ? x[iPh] : '' }))
      .filter((x) => String(x.contact_email || '').trim());
    setRows(r);
    try { setPv(await rpc('api_mebaa_import_contacts', { p_rows: r, p_apply: false })); } catch (e) { showToast(friendly(e), 'error'); }
  };
  const apply = async () => {
    const n = pv?.good?.length || 0;
    if (!n || !(await confirmDialog(`Save ${n} contact${n === 1 ? '' : 's'}?`, { confirmText: 'Save' }))) return;
    setBusy(true);
    try { await rpc('api_mebaa_import_contacts', { p_rows: rows, p_apply: true }); showToast(`${n} contacts saved`, 'success'); setRows(null); setPv(null); onDone?.(); }
    catch (e) { showToast(friendly(e), 'error'); } finally { setBusy(false); }
  };
  return (
    <Fold title="Import contacts (CSV)">
      <div className="mb-note">Columns: list_no, contact_name, contact_email, contact_phone. list_no is the company number (1–128) from the MEBAA list. Nothing is saved until you check the preview.</div>
      <input type="file" accept=".csv,text/csv" className="mb-input" onChange={(e) => { const file = e.target.files?.[0]; if (file) file.text().then(read); e.target.value = ''; }} />
      {pv && (
        <>
          <div className="flex gap-2 flex-wrap"><Pill tone="green">{pv.good.length} ready</Pill>{pv.bad.length ? <Pill tone="red">{pv.bad.length} with a problem</Pill> : null}</div>
          {pv.bad.length > 0 && (
            <div className="mb-list max-h-[200px] overflow-auto">
              {pv.bad.map((b) => <div key={b.row} className="mb-row" style={{ minHeight: 44 }}><div className="mb-row-main"><div className="text-[14px] font-semibold">Row {b.row}{b.company ? ` · ${b.company}` : ''}</div><div className="mb-row-sub">{b.reason}</div></div></div>)}
            </div>
          )}
          {pv.good.length > 0 && (
            <div className="mb-list max-h-[240px] overflow-auto">
              {pv.good.map((g) => <div key={g.row} className="mb-row" style={{ minHeight: 44 }}><div className="mb-row-main"><div className="text-[14px] font-semibold">{g.list_no}. {g.company}</div><div className="mb-row-sub">{g.contact_email}{g.replaces ? ` (replaces ${g.replaces})` : ''}</div></div></div>)}
            </div>
          )}
          <div className="flex justify-end gap-2">
            <button type="button" className="mb-btn mb-btn-plain" onClick={() => { setRows(null); setPv(null); }}>Cancel</button>
            <button type="button" className="mb-btn" disabled={busy || !pv.good.length} onClick={apply}>Save {pv.good.length}</button>
          </div>
        </>
      )}
    </Fold>
  );
}

function People() {
  const [list, setList] = useState(null);
  const load = () => rpc('api_mebaa_access_list').then(setList, (e) => showToast(friendly(e), 'error'));
  useEffect(() => { load(); }, []);
  const set = (p, on, manage) => rpc('api_mebaa_access_set', { p_employee: p.id, p_on: on, p_manage: manage })
    .then(() => { showToast(on ? `${p.name} can open MEBAA${manage ? ' and send' : ''}` : `${p.name} removed`, 'success'); load(); }, (e) => showToast(friendly(e), 'error'));
  return (
    <Fold title="Who can open MEBAA" right={list ? `${list.filter((p) => p.has_access).length} people` : ''}>
      <div className="mb-note">Admin always can. “Can send” lets someone send emails and change these settings.</div>
      {!list ? <div className="mb-note">Loading…</div> : (
        <div className="mb-list">
          {list.map((p) => (
            <div key={p.id} className="mb-row">
              <div className="mb-row-main"><div className="mb-row-title text-[15px]">{p.name}</div><div className="mb-row-sub">{p.department || ''}</div></div>
              {p.has_access && <label className="flex items-center gap-2 text-[13px] text-[#4A4A50]">Can send<Toggle label={`${p.name} can send`} on={p.can_manage} onChange={(v) => set(p, true, v)} /></label>}
              <Toggle label={`${p.name} can open MEBAA`} on={p.has_access} onChange={(v) => set(p, v, false)} />
            </div>
          ))}
        </div>
      )}
    </Fold>
  );
}
