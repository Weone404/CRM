// WhatsApp > Accounts: the business numbers the CRM sends from, one per company (migration 166).
// "+ New" > Connect WhatsApp opens Meta's own Embedded Signup window (v4, WhatsApp Business app onboarding = Coexistence):
// the number keeps working in the WhatsApp Business app on the phone. Meta returns a one-time code (valid 30 seconds) and
// the account + number ids; wa-admin "connect" does everything else. The token never reaches the browser.
//   Meta docs: developers.facebook.com/docs/whatsapp/embedded-signup/implementation (FB.login with config_id, response_type
//   "code", message event WA_EMBEDDED_SIGNUP) and .../onboarding-business-app-users (featureType whatsapp_business_app_onboarding).
import { useEffect, useRef, useState } from 'react';
import Icon from '../icons';
import { showToast } from '../../utils/toast';
import { admin, ago, BRAND, Btn, Empty, ErrorBox, Field, More, Pill, rpc, run, useLoad } from './kit';

const API_VERSION = 'v26.0';
const STATE = {
  connected: ['Connected', 'green', 'Sending and receiving.'],
  syncing: ['Copying phone chats', 'blue', 'Contacts and up to 180 days of chats are coming in from the phone.'],
  attention: ['Needs attention', 'orange', ''],
  disconnected: ['Disconnected', 'red', 'The CRM no longer sends from this number.'],
};
const STEP_NAMES = { token: 'Business token', number: 'Number', subscribed: 'Messages to the CRM', registered: 'Registration',
  sync: 'Phone contacts and chats', templates: 'Starter templates' };

// Facebook JavaScript SDK, loaded once. FB.login must run straight from the click (pop-up blockers), so it loads early.
let sdk = null;
function loadSdk(appId) {
  if (sdk) return sdk;
  sdk = new Promise((resolve, reject) => {
    window.fbAsyncInit = () => {
      window.FB.init({ appId, autoLogAppEvents: true, xfbml: false, version: API_VERSION });
      resolve(window.FB);
    };
    const s = document.createElement('script');
    s.src = 'https://connect.facebook.net/en_US/sdk.js';
    s.async = true; s.defer = true; s.crossOrigin = 'anonymous';
    s.onerror = () => { sdk = null; reject(new Error('Could not load Facebook sign-in. Check the internet or an ad blocker, then try again.')); };
    document.body.appendChild(s);
  });
  return sdk;
}

export default function Accounts({ onChange }) {
  const [d, reload, err] = useLoad(() => rpc('api_wa_accounts'), [], { refreshMs: 15000 });
  const [adding, setAdding] = useState(false);
  const list = d?.accounts || [];
  const active = list.filter((a) => a.active);
  const old = list.filter((a) => !a.active);
  const refresh = () => { reload(); onChange?.(); };

  return (
    <div className="space-y-3">
      <ErrorBox error={err} onRetry={reload} />
      <div className="glass-card p-4 space-y-3">
        <div className="flex flex-wrap items-center gap-2">
          <div className="flex-1 min-w-0">
            <div className="font-semibold text-glass-primary">WhatsApp numbers</div>
            <div className="text-sm text-glass-secondary">One number per company. Numbers stay on the WhatsApp Business app on the phone too.</div>
          </div>
          {!adding && <Btn onClick={() => setAdding(true)}><Icon name="plus" size={15} />New</Btn>}
        </div>
        {adding && d && <Connect d={d} onDone={() => { setAdding(false); refresh(); }} onCancel={() => setAdding(false)} />}
        {d && !active.length && !adding && (
          <Empty icon="phone" title="No number connected">Press New, pick the company and tap Connect WhatsApp. Meta's window does the rest.</Empty>
        )}
        {active.map((a) => <Card key={a.id} a={a} onChange={refresh} />)}
      </div>
      {old.length > 0 && (
        <More title={`Disconnected numbers (${old.length})`}>
          <div className="space-y-2">{old.map((a) => <Card key={a.id} a={a} onChange={refresh} />)}</div>
        </More>
      )}
      {d && <ConfigBox d={d} onSaved={reload} />}
    </div>
  );
}

function Card({ a, onChange }) {
  const [st, tone, note] = STATE[a.connect_state] || STATE.connected;
  const brands = (a.brands || []).map((b) => BRAND[b] || b).join(' + ');
  const t = a.templates || {};
  const syncing = a.connect_state === 'syncing';
  return (
    <div className="rounded-2xl p-3 space-y-2" style={{ background: 'rgba(118,118,128,0.07)' }}>
      <div className="flex flex-wrap items-center gap-2">
        <span className="h-9 w-9 rounded-xl inline-flex items-center justify-center text-white shrink-0" style={{ background: a.active ? '#25D366' : '#8E8E93' }}>
          <Icon name="phone" size={17} />
        </span>
        <div className="min-w-0 flex-1">
          <div className="font-semibold text-glass-primary truncate">{a.verified_name || a.label}{a.display_phone ? ` · ${a.display_phone}` : ''}</div>
          <div className="text-xs text-glass-secondary truncate">{brands || 'Not used by any company'}{a.connected_at ? ` · connected ${ago(a.connected_at)} ago` : ''}</div>
        </div>
        <Pill tone={tone} title={note}>{st}</Pill>
        {a.is_coexistence && <Pill tone="purple" title="Also works in the WhatsApp Business app on the phone">Phone app too</Pill>}
      </div>
      {syncing && (
        <div>
          <div className="h-1.5 rounded-full overflow-hidden" style={{ background: 'rgba(0,122,255,0.12)' }}>
            <div className="h-full rounded-full" style={{ width: `${Math.max(4, a.history_progress || 0)}%`, background: '#007AFF', transition: 'width .4s' }} />
          </div>
          <div className="text-xs text-glass-secondary mt-1">
            {a.history_sync_at ? `Chats ${a.history_progress || 0}% · ${a.messages_imported} messages, ${a.contacts_imported} contacts so far`
              : 'Asking the phone for its contacts and chats. On the phone, accept "Share chat history" when WhatsApp asks.'}
          </div>
        </div>
      )}
      {a.sync_error && a.connect_state !== 'connected' && <div className="text-xs rounded-lg p-2" style={{ background: 'rgba(255,149,0,0.1)', color: '#B25E00' }}>{a.sync_error}</div>}
      {a.disconnect_reason && !a.active && <div className="text-xs text-glass-secondary">Reason: {a.disconnect_reason}</div>}
      <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-glass-secondary">
        {a.quality_rating && <span>Quality {String(a.quality_rating).toLowerCase()}</span>}
        {a.messaging_limit && <span>Limit {String(a.messaging_limit).replace(/_/g, ' ').toLowerCase()}</span>}
        {a.active && <span>Templates: {t.approved || 0} approved{t.waiting ? `, ${t.waiting} waiting` : ''}{t.rejected ? `, ${t.rejected} rejected` : ''}{t.draft ? `, ${t.draft} not sent` : ''}</span>}
      </div>
      {a.active && (
        <div className="flex flex-wrap gap-2">
          {(a.brands || []).length === 1 && (
            <Btn ghost onClick={() => run(admin('templates_sync', { brand: a.brands[0] }), 'Template status updated').then(onChange)} busyText="Checking">
              <Icon name="refresh" size={14} />Check templates
            </Btn>
          )}
          {syncing && <Btn ghost onClick={() => run(admin('sync_now'), 'Asked Meta again').then(onChange)} busyText="Asking">Ask phone again</Btn>}
          <Btn ghost tone="#FF3B30" onClick={() => {
            if (!window.confirm(`Stop using ${a.display_phone || 'this number'} in the CRM? Its chats stay. To fully unlink, also remove the CRM in the WhatsApp Business app (Settings > Account > Business Platform).`)) return undefined;
            return run(rpc('api_wa_account_remove', { p_id: a.id }), 'Number removed from the CRM').then(onChange);
          }}>Remove</Btn>
        </div>
      )}
    </div>
  );
}

function Connect({ d, onDone, onCancel, fixedBrand }) {
  const [brand, setBrand] = useState(fixedBrand || 'aviation');
  const [label, setLabel] = useState('');
  const [phase, setPhase] = useState('form');      // form | meta | saving | done | pin
  const [result, setResult] = useState(null);
  const [error, setError] = useState('');
  const [pin, setPin] = useState('');
  const got = useRef({});
  const ready = !!(d.app_id && d.config_id && d.app_secret_set);
  const taken = (d.accounts || []).find((a) => a.active && (a.brands || []).includes(brand));

  useEffect(() => { if (d.app_id) loadSdk(d.app_id).catch(() => {}); }, [d.app_id]);

  // Meta's window posts the account and number ids; FB.login's callback gets the code. Whichever comes second sends both.
  useEffect(() => {
    const onMsg = (e) => {
      let host = '';
      try { host = new URL(e.origin).hostname; } catch { return; }
      if (!/(^|\.)facebook\.com$/.test(host)) return;
      let m;
      try { m = typeof e.data === 'string' ? JSON.parse(e.data) : e.data; } catch { return; }
      if (m?.type !== 'WA_EMBEDDED_SIGNUP') return;
      if (String(m.event).startsWith('FINISH')) {
        got.current.info = { ...m.data, coexistence: m.event === 'FINISH_WHATSAPP_BUSINESS_APP_ONBOARDING' };
        maybeSend();
      } else if (m.event === 'CANCEL') {
        got.current = {};
        setPhase('form');
        setError(m.data?.error_message ? `Meta: ${m.data.error_message}` : `Closed before finishing${m.data?.current_step ? ` (at ${m.data.current_step})` : ''}. Press Connect WhatsApp to start again.`);
      } else if (m.event === 'ERROR') {
        setError(`Meta: ${m.data?.error_message || 'sign-up error'}`);
      }
    };
    window.addEventListener('message', onMsg);
    return () => window.removeEventListener('message', onMsg);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [brand, label]);

  const send = async (body) => {
    setPhase('saving');
    try {
      const r = await admin('connect', body);
      setResult(r);
      setPhase(r.need_pin ? 'pin' : 'done');
      if (r.ok) showToast('WhatsApp connected', 'success');
    } catch (e) { setError(e.message); setPhase('form'); }
  };
  function maybeSend() {
    const { code, info } = got.current;
    if (!code || !info) return;
    got.current = {};
    send({ code, waba_id: info.waba_id, phone_number_id: info.phone_number_id, business_id: info.business_id, brand,
      label: label.trim() || BRAND[brand], coexistence: !!info.coexistence });
  }

  const start = () => {
    setError(''); setResult(null); got.current = {};
    if (!window.FB) { setError('Facebook sign-in is still loading. Wait a second and tap again.'); loadSdk(d.app_id).catch((e) => setError(e.message)); return; }
    setPhase('meta');
    window.FB.login((resp) => {
      const code = resp?.authResponse?.code;
      if (!code) { setPhase('form'); if (!got.current.info) setError('Meta did not finish the sign-up. Press Connect WhatsApp to try again.'); return; }
      got.current.code = code;
      maybeSend();
      // the ids normally arrive first; if they never come, the code expires in 30 seconds
      setTimeout(() => { if (got.current.code) { got.current = {}; setPhase('form'); setError('Meta did not send the number details. Press Connect WhatsApp again and finish every screen.'); } }, 12000);
    }, {
      config_id: d.config_id, response_type: 'code', override_default_response_type: true,
      extras: { setup: {}, featureType: 'whatsapp_business_app_onboarding', sessionInfoVersion: '3' },
    });
  };

  if (phase === 'done' || phase === 'pin') {
    return (
      <div className="rounded-2xl p-3 space-y-2" style={{ border: '1px solid rgba(52,199,89,0.4)' }}>
        <div className="font-semibold text-glass-primary">{result?.number?.display_phone || 'Number'} · {BRAND[brand]}</div>
        <ul className="space-y-1">
          {(result?.steps || []).map((s) => (
            <li key={s.key} className="flex items-start gap-2 text-sm">
              <span style={{ color: s.ok ? '#34C759' : '#FF9500' }}><Icon name={s.ok ? 'checkCircle' : 'alert'} size={15} /></span>
              <span><b>{STEP_NAMES[s.key] || s.key}:</b> {s.detail}</span>
            </li>
          ))}
        </ul>
        {phase === 'pin' && (
          <div className="flex gap-2">
            <input className="glass-input flex-1 font-mono" inputMode="numeric" maxLength={6} value={pin} onChange={(e) => setPin(e.target.value.replace(/\D/g, ''))} placeholder="6-digit PIN" />
            <Btn disabled={pin.length !== 6} onClick={() => run(admin('register', { pin, brand }), 'Number registered').then(onDone)} busyText="Registering">Register</Btn>
          </div>
        )}
        {result?.number?.coexistence && <div className="text-xs text-glass-secondary">On the phone, accept "Share chat history" when WhatsApp asks. Linked computers (WhatsApp Web/desktop) get logged out once; link them again.</div>}
        <Btn onClick={onDone}>Done</Btn>
      </div>
    );
  }

  return (
    <div className="rounded-2xl p-3 space-y-3" style={{ border: '1px solid rgba(0,122,255,0.3)' }}>
      {!fixedBrand && <div className="grid sm:grid-cols-2 gap-3">
        <Field label="Company">
          <select className="glass-input w-full" value={brand} onChange={(e) => setBrand(e.target.value)} disabled={phase !== 'form'}>
            {Object.entries(BRAND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </select>
        </Field>
        <Field label="Name in the CRM" hint="Optional">
          <input className="glass-input w-full" value={label} onChange={(e) => setLabel(e.target.value)} placeholder={BRAND[brand]} disabled={phase !== 'form'} />
        </Field>
      </div>}
      {taken && <div className="text-xs rounded-lg p-2" style={{ background: 'rgba(255,149,0,0.1)', color: '#B25E00' }}>{BRAND[brand]} now uses {taken.display_phone || 'another number'}. Connecting a new one moves {BRAND[brand]}'s chats and templates to it.</div>}
      <ol className="text-xs text-glass-secondary list-decimal pl-4 space-y-0.5">
        <li>Keep the phone with the WhatsApp Business app (latest version) next to you.</li>
        <li>In Meta's window pick the business, choose "Connect your existing WhatsApp Business app", and scan the QR code shown in the app.</li>
        <li>Accept chat history sharing on the phone. The CRM sets up the rest.</li>
      </ol>
      <ErrorBox error={error} />
      {!ready && <div className="text-sm" style={{ color: '#C4291F' }}>{!d.app_secret_set || !d.app_id ? 'Save the App ID and App Secret in Setup first.' : 'Add the Configuration ID below.'}</div>}
      <div className="flex flex-wrap gap-2">
        <button type="button" onClick={start} disabled={!ready || phase !== 'form'}
          className="inline-flex items-center gap-2 px-4 py-2.5 rounded-xl text-sm font-semibold text-white disabled:opacity-50"
          style={{ background: '#25D366' }}>
          <Icon name="chat" size={16} />{phase === 'meta' ? 'Finish in Meta\'s window…' : phase === 'saving' ? 'Setting up…' : 'Connect WhatsApp'}
        </button>
        {onCancel && <Btn ghost onClick={onCancel} disabled={phase === 'saving'}>Cancel</Btn>}
      </div>
    </div>
  );
}

function ConfigBox({ d, onSaved }) {
  const [v, setV] = useState(d.config_id || '');
  return (
    <More title="Meta sign-in settings">
      <div className="space-y-2 text-sm">
        <Field label="Configuration ID" hint="Meta app > Facebook Login for Business > Configurations (System-user token, never expires, WhatsApp Embedded Signup).">
          <div className="flex gap-2">
            <input className="glass-input flex-1 font-mono" inputMode="numeric" value={v} onChange={(e) => setV(e.target.value)} />
            <Btn onClick={() => run(rpc('api_wa_accounts_config_save', { p_config_id: v }), 'Saved').then(onSaved)}>Save</Btn>
          </div>
        </Field>
        <div className="text-xs text-glass-secondary">
          In the Meta app, Facebook Login for Business &gt; Settings needs "Login with the JavaScript SDK" on, and this CRM's address in
          Allowed domains and Valid OAuth redirect URIs: <span className="font-mono">{typeof window !== 'undefined' ? `${window.location.origin}/` : ''}</span>
        </div>
      </div>
    </More>
  );
}

// One profile's number: the connect screen when it has none, its card (and Meta sign-in settings) when it has one.
export function ProfileConnect({ brand, onDone }) {
  const [d, reload, err] = useLoad(() => rpc('api_wa_accounts'), []);
  if (err && !d) return <ErrorBox error={err} onRetry={reload} />;
  if (!d) return null;
  return (
    <div className="space-y-3">
      <Connect d={d} fixedBrand={brand} onDone={() => { reload(); onDone?.(); }} />
      <OwnNumbers brand={brand} onDone={() => { reload(); onDone?.(); }} />
      <ConfigBox d={d} onSaved={reload} />
    </div>
  );
}

// Numbers in your own Meta business (the portfolio that owns the app): Meta's Connect window refuses these, so the CRM
// connects them directly with the system user token, only when they are already on the Cloud API.
function OwnNumbers({ brand, onDone }) {
  const [list, setList] = useState(null);
  const [error, setError] = useState('');
  const [result, setResult] = useState(null);
  const [waba, setWaba] = useState('');
  const [why, setWhy] = useState([]);
  const load = () => { setError(''); return admin('own_numbers', { waba_id: waba || null }).then((r) => { setList(r.numbers || []); setWhy(r.why || []); }, (e) => setError(e.message)); };
  const use = (n) => admin('connect_own', { brand, waba_id: n.waba_id, phone_number_id: n.phone_number_id }).then((r) => { setResult(r); if (r.ok) onDone?.(); }, (e) => setError(e.message));
  return (
    <More title="Number is in your own Meta business? Use it directly">
      <div className="space-y-2 text-sm">
        <p className="text-xs text-glass-secondary">Meta's window refuses numbers in the business that owns this app ("Go back and enter a different phone number"). Pick it here instead.
          If it is missing: Meta Business Settings &gt; System users &gt; CRM WApp &gt; Assign assets &gt; WhatsApp accounts &gt; tick it (Full control).</p>
        <ErrorBox error={error} />
        <div className="flex flex-wrap gap-2">
          <input className="glass-input flex-1 min-w-[200px] font-mono" inputMode="numeric" value={waba} onChange={(e) => setWaba(e.target.value.replace(/\D/g, ''))}
            placeholder="WhatsApp account ID (optional, from WhatsApp Manager)" />
          <Btn ghost onClick={load} busyText="Asking Meta">{list ? 'Look again' : 'Show my numbers'}</Btn>
        </div>
        {list && !list.length && <div className="text-glass-secondary">No numbers found. Paste the WhatsApp account ID of the number (WhatsApp Manager &gt; Overview, under the account name) and tap Look again.</div>}
        {why.length > 0 && list && !list.length && <div className="text-xs text-glass-secondary">{why.join(' · ')}</div>}
        {list && list.map((n) => (
          <div key={n.phone_number_id} className="rounded-xl p-2.5 flex flex-wrap items-center gap-2" style={{ background: 'rgba(118,118,128,0.07)' }}>
            <div className="min-w-0 flex-1">
              <div className="font-semibold">{n.display_phone} · {n.verified_name || ''}</div>
              <div className="text-xs text-glass-secondary">{n.waba_name || n.waba_id} · {n.status === 'CONNECTED' ? 'On the Cloud API' : `Not on the Cloud API (${n.status || '?'})`}{n.on_phone_app ? ' · also in the phone app' : ''}</div>
            </div>
            {n.status === 'CONNECTED' ? <Btn onClick={() => use(n)} busyText="Connecting">Use this number</Btn>
              : <Pill tone="gray" title="Connecting it here would take it off the WhatsApp Business app">Phone app only</Pill>}
          </div>
        ))}
        {result && (
          <ul className="space-y-1">
            {(result.steps || []).map((x) => (
              <li key={x.key} className="flex items-start gap-2"><span style={{ color: x.ok ? '#34C759' : '#FF9500' }}><Icon name={x.ok ? 'checkCircle' : 'alert'} size={15} /></span><span>{x.detail}</span></li>
            ))}
          </ul>
        )}
      </div>
    </More>
  );
}

export function ProfileNumber({ brand, onChange }) {
  const [d, reload, err] = useLoad(() => rpc('api_wa_accounts'), [], { refreshMs: 15000 });
  const [again, setAgain] = useState(false);
  if (err && !d) return <ErrorBox error={err} onRetry={reload} />;
  if (!d) return null;
  const mine = (d.accounts || []).filter((a) => (a.brands || []).includes(brand));
  const refresh = () => { reload(); onChange?.(); };
  return (
    <div className="space-y-2">
      {mine.map((a) => <Card key={a.id} a={a} onChange={refresh} />)}
      {again ? <Connect d={d} fixedBrand={brand} onDone={() => { setAgain(false); refresh(); }} onCancel={() => setAgain(false)} />
        : <Btn ghost onClick={() => setAgain(true)}><Icon name="refresh" size={14} />{mine.length ? 'Connect a different number' : 'Connect WhatsApp'}</Btn>}
      <ConfigBox d={d} onSaved={reload} />
    </div>
  );
}
