// Growth > WhatsApp (migrations 150, 166-169). Opens on the profiles (We One Aviation, Book My Charter, + Add).
// A profile without a number shows only "Connect WhatsApp". A connected profile shows a short checklist until it is
// ready (payment method, templates, go live), then its own Inbox, Contacts, Flow & AI, Bot answers, Templates, Insights,
// Settings.
// Address: #/whatsapp/<section>?b=<profile>&c=<chat id>. Links without a profile (phone alerts, lead window) still
// open the chat, across all profiles.
import { lazy, Suspense, useEffect, useState } from 'react';
import SectionNav from './SectionNav';
import Icon from './icons';
import LoadingSpinner from './LoadingSpinner';
import { navigate, useRoute } from '../utils/route';
import { WorkingBar } from './adsKit';
import { admin, Btn, ErrorBox, More, Pill, rpc, run, setBrands, useLoad } from './whatsapp/kit';

const Inbox = lazy(() => import('./whatsapp/Inbox'));
const Contacts = lazy(() => import('./whatsapp/Contacts'));
const Flow = lazy(() => import('./whatsapp/Flow'));
const Bot = lazy(() => import('./whatsapp/Bot'));
const Templates = lazy(() => import('./whatsapp/Templates'));
const Insights = lazy(() => import('./whatsapp/Insights'));
const Setup = lazy(() => import('./whatsapp/Setup'));
const Settings = lazy(() => import('./whatsapp/Settings'));
const SpendBar = lazy(() => import('./whatsapp/SpendBar'));
const ProfileConnect = lazy(() => import('./whatsapp/Accounts').then((m) => ({ default: m.ProfileConnect })));
const ProfileNumber = lazy(() => import('./whatsapp/Accounts').then((m) => ({ default: m.ProfileNumber })));

const COLORS = ['#1FA855', '#007AFF', '#8E3BB8', '#FF9500', '#FF3B30', '#5AC8FA', '#AF52DE', '#34C759'];
const PAY = { ok: ['Payment OK', 'green'], added: ['Card added', 'green'], needed: ['Add payment method', 'red'], unknown: ['Payment method', 'gray'] };

export default function WhatsApp({ access }) {
  const route = useRoute();
  const manage = !!access?.can_manage;
  const [d, reload, err] = useLoad(() => rpc('api_wa_profiles'), [], { refreshMs: 30000 });
  useEffect(() => { if (d?.profiles) setBrands(d.profiles); }, [d]);
  const key = route.params.b || '';
  const p = (d?.profiles || []).find((x) => x.key === key);

  if (!key && !route.section) return <Home d={d} err={err} reload={reload} manage={manage} />;
  if (key && !d) return <LoadingSpinner />;
  if (key && !p) return <Home d={d} err={err} reload={reload} manage={manage} />;
  return <ProfileSpace p={p} d={d} reload={reload} manage={manage} access={access} section={route.section} params={route.params} />;
}

// ------------------------------------------------------------------ the profiles
function Home({ d, err, reload, manage }) {
  const [adding, setAdding] = useState(false);
  const [name, setName] = useState('');
  const add = async () => {
    const k = await run(rpc('api_wa_profile_add', { p_name: name.trim(), p_color: COLORS[(d?.profiles?.length || 0) % COLORS.length] }), 'Profile added');
    if (k) { setAdding(false); setName(''); await reload(); navigate('whatsapp', 'connect', { b: k }); }
  };
  return (
    <div className="space-y-4" data-testid="whatsapp">
      <WorkingBar />
      <div className="glass-card p-4 flex items-center gap-3">
        <Logo />
        <div className="min-w-0 flex-1">
          <h1 className="text-xl font-bold text-glass-primary">WhatsApp</h1>
          <div className="text-sm text-glass-secondary">Choose a profile</div>
        </div>
        {d && <Pill tone={d.paused ? 'red' : !d.live ? 'gray' : d.test_mode ? 'orange' : 'green'}>{d.paused ? 'Paused' : !d.live ? 'Not live' : d.test_mode ? 'Test mode' : 'Live'}</Pill>}
      </div>
      <ErrorBox error={err} onRetry={reload} />
      {!d && !err && <LoadingSpinner />}
      <div className="grid sm:grid-cols-2 xl:grid-cols-3 gap-3">
        {(d?.profiles || []).map((p) => (
          <button key={p.key} type="button" onClick={() => navigate('whatsapp', p.number ? 'inbox' : 'connect', { b: p.key })}
            className="glass-card p-4 text-left flex items-start gap-3 hover:shadow-lg transition-shadow" data-testid={`wa-profile-${p.key}`}>
            <Avatar p={p} />
            <div className="min-w-0 flex-1">
              <div className="font-semibold text-glass-primary truncate">{p.name}</div>
              <div className="text-sm text-glass-secondary truncate">{p.number ? `${p.number.display_phone || 'Connected'}${p.number.shared ? ' · shared number' : ''}` : 'Not connected yet'}</div>
              <div className="flex flex-wrap gap-1.5 mt-2">
                {!p.number && <Pill tone="blue">Connect WhatsApp</Pill>}
                {p.needs_human > 0 && <Pill tone="orange">{p.needs_human} need a person</Pill>}
                {p.unread > 0 && <Pill tone="blue">{p.unread} unread</Pill>}
                {p.number && p.payment?.state === 'needed' && <Pill tone="red">Add payment method</Pill>}
                {p.templates?.waiting > 0 && <Pill tone="orange">{p.templates.waiting} templates waiting</Pill>}
              </div>
            </div>
            <Icon name="chevronRight" size={18} />
          </button>
        ))}
        {manage && d && (adding ? (
          <div className="glass-card p-4 space-y-2" style={{ boxShadow: '0 0 0 2px rgba(0,122,255,0.35)' }}>
            <div className="font-semibold">New profile</div>
            <input autoFocus className="glass-input w-full" value={name} onChange={(e) => setName(e.target.value)} placeholder="Business name, e.g. Legal Group"
              onKeyDown={(e) => { if (e.key === 'Enter' && name.trim().length > 1) add(); }} />
            <div className="flex gap-2"><Btn onClick={add} disabled={name.trim().length < 2} busyText="Adding">Add</Btn><Btn ghost onClick={() => setAdding(false)}>Cancel</Btn></div>
          </div>
        ) : (
          <button type="button" onClick={() => setAdding(true)} className="glass-card p-4 flex items-center justify-center gap-2 font-semibold min-h-[96px]" style={{ color: '#007AFF', border: '2px dashed rgba(0,122,255,0.35)' }}>
            <Icon name="plus" size={18} />Add profile
          </button>
        ))}
      </div>
    </div>
  );
}

// ------------------------------------------------------------------ one profile
function ProfileSpace({ p, d, reload, manage, access, section, params }) {
  const key = p?.key || '';
  const connected = !!p?.number;
  const items = [
    { id: 'inbox', label: 'Inbox', icon: 'inbox', count: p?.needs_human || 0 },
    { id: 'contacts', label: 'Contacts', icon: 'leads' },
    { id: 'flow', label: 'Flow & AI', icon: 'zap' },
    { id: 'bot', label: 'Bot answers', icon: 'sparkles' },
    { id: 'templates', label: 'Templates', icon: 'form', count: p ? (p.templates?.rejected || 0) : 0 },
    { id: 'insights', label: 'Insights', icon: 'chart' },
    manage && { id: 'settings', label: 'Settings', icon: 'settings' },
  ].filter(Boolean);
  const ids = items.map((i) => i.id);
  const sec = p && !connected ? 'connect' : ids.includes(section) ? section : 'inbox';
  const go = (id) => navigate('whatsapp', id, key ? { b: key } : {});
  const chatOpen = sec === 'inbox' && !!params.c;

  return (
    <div className="space-y-4" data-testid="whatsapp">
      <WorkingBar />
      <div className={`glass-card p-4 ${chatOpen ? 'hidden lg:flex' : 'flex'} items-center gap-3`}>
        <button type="button" onClick={() => navigate('whatsapp', '', {})} aria-label="All profiles" className="text-glass-secondary"><Icon name="chevronLeft" size={22} /></button>
        {p ? <Avatar p={p} /> : <Logo />}
        <div className="min-w-0 flex-1">
          <h1 className="text-xl font-bold text-glass-primary truncate">{p ? p.name : 'All profiles'}</h1>
          <div className="text-sm text-glass-secondary truncate">{p?.number ? `${p.number.verified_name || p.name} · ${p.number.display_phone || ''}` : p ? 'Not connected yet' : 'Every chat, every profile'}</div>
        </div>
        {d && <Pill tone={d.paused ? 'red' : !d.live ? 'gray' : d.test_mode ? 'orange' : 'green'}>{d.paused ? 'Paused' : !d.live ? 'Not live' : d.test_mode ? 'Test mode' : 'Live'}</Pill>}
      </div>

      {sec === 'connect' ? (
        <section className="glass-card p-5 space-y-3 max-w-2xl">
          <div className="flex items-center gap-3">
            <span className="h-12 w-12 rounded-2xl inline-flex items-center justify-center text-white" style={{ background: '#25D366' }}><Icon name="chat" size={24} /></span>
            <div><h2 className="text-lg font-bold">Connect WhatsApp</h2><div className="text-sm text-glass-secondary">Your number keeps working in the WhatsApp Business app on your phone.</div></div>
          </div>
          {manage ? <Suspense fallback={<LoadingSpinner />}><ProfileConnect brand={key} onDone={reload} /></Suspense>
            : <div className="text-sm text-glass-secondary">Ask an admin to connect this profile.</div>}
        </section>
      ) : (
        <>
          {p && !chatOpen && <Checklist p={p} d={d} manage={manage} reload={reload} go={go} />}
          {!chatOpen && <Suspense fallback={null}><SpendBar brand={key || undefined} /></Suspense>}
          <div className={chatOpen ? 'hidden lg:block' : ''}><SectionNav groups={[{ label: p ? p.name : 'All profiles', items }]} value={sec} onChange={go} /></div>
          <Suspense fallback={<LoadingSpinner />}>
            {sec === 'inbox' && <Inbox manage={manage} onChange={reload} />}
            {sec === 'contacts' && <Contacts brand={key || undefined} />}
            {sec === 'flow' && <Flow manage={manage} brand={key || 'aviation'} />}
            {sec === 'bot' && <Bot manage={manage} brand={key || 'aviation'} />}
            {sec === 'templates' && <Templates manage={manage} brand={key || undefined} profileName={p?.name} />}
            {sec === 'insights' && <Insights />}
            {sec === 'settings' && manage && (
              <div className="space-y-4">
                {p && <ProfileSettings p={p} reload={reload} />}
                <Settings isAdmin={!!access?.is_admin} onChange={reload} brand={key || 'aviation'} />
                <More title="Advanced: Meta setup checks">
                  <Setup onChange={reload} />
                </More>
              </div>
            )}
          </Suspense>
        </>
      )}
    </div>
  );
}

// Until the profile is ready: payment method, templates approved, live. Each item is one tap. Hidden when all done.
function Checklist({ p, d, manage, reload, go }) {
  const pay = p.payment || {};
  const t = p.templates || {};
  const payOk = ['ok', 'added'].includes(pay.state);
  const tplOk = t.welcome === 'approved';
  const live = d?.live && !d?.test_mode;
  if (payOk && tplOk && live) return null;
  const Row = ({ ok, title, hint, children }) => (
    <li className="flex flex-wrap items-center gap-3 py-2">
      <span style={{ color: ok ? '#34C759' : '#C7C7CC' }}><Icon name={ok ? 'checkCircle' : 'clock'} size={20} /></span>
      <div className="min-w-0 flex-1"><div className="font-semibold text-sm">{title}</div>{hint && <div className="text-xs text-glass-secondary">{hint}</div>}</div>
      {!ok && manage && children}
    </li>
  );
  return (
    <section className="glass-card p-4">
      <div className="font-semibold mb-1">Finish setting up {p.name}</div>
      <ul className="divide-y" style={{ borderColor: 'var(--hairline)' }}>
        <Row ok title="WhatsApp connected" hint={p.number?.display_phone} />
        <Row ok={payOk} title="Add a payment method" hint={pay.state === 'needed' ? 'Meta refused a message for payment. Add a card in Meta.' : 'Meta bills each business directly (₹0.115 per utility template). Add a card once in Meta.'}>
          <a href={pay.link} target="_blank" rel="noopener noreferrer" className="px-3 py-1.5 rounded-xl text-sm font-semibold text-white" style={{ background: '#007AFF' }}>Add in Meta</a>
          <Btn ghost onClick={() => run(rpc('api_wa_payment_confirm', { p_key: p.key }), 'Marked as added').then(reload)}>I've added it</Btn>
        </Row>
        <Row ok={tplOk} title="Templates approved by Meta" hint={tplOk ? '' : t.draft ? `${t.draft} not sent yet` : t.waiting ? `${t.waiting} waiting for Meta (minutes, up to 24 hours)` : t.rejected ? `${t.rejected} rejected: open Templates` : 'Checking'}>
          {t.draft > 0 ? <Btn onClick={() => run(admin('templates_submit', { brand: p.key }), 'Sent to Meta').then(reload)} busyText="Sending">Send to Meta</Btn>
            : <Btn ghost onClick={() => run(admin('templates_sync', { brand: p.key }), 'Status updated').then(reload)} busyText="Checking">Check now</Btn>}
        </Row>
        <Row ok={live} title="Go live" hint={d?.live ? 'Test mode is on: only test numbers get messages.' : 'Turn on when the steps above are done. Applies to all profiles.'}>
          <Btn ghost onClick={() => go('settings')}>Open Settings</Btn>
        </Row>
      </ul>
    </section>
  );
}

function ProfileSettings({ p, reload }) {
  const [f, setF] = useState({ name: p.name, contact_phone: p.contact_phone || '', color: p.color });
  useEffect(() => { setF({ name: p.name, contact_phone: p.contact_phone || '', color: p.color }); }, [p.key]); // eslint-disable-line react-hooks/exhaustive-deps
  const pay = p.payment || {};
  return (
    <section className="glass-card p-4 space-y-4">
      <h2 className="font-semibold text-glass-primary">Profile</h2>
      <div className="grid sm:grid-cols-3 gap-3">
        <label className="block"><span className="block text-[13px] font-semibold mb-1">Business name</span><input className="glass-input w-full" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></label>
        <label className="block"><span className="block text-[13px] font-semibold mb-1">Call-us number in replies</span><input className="glass-input w-full" inputMode="tel" value={f.contact_phone} onChange={(e) => setF({ ...f, contact_phone: e.target.value })} placeholder="Uses the main counsellor number" /></label>
        <div><span className="block text-[13px] font-semibold mb-1">Colour</span>
          <div className="flex gap-1.5 flex-wrap">{COLORS.map((c) => <button key={c} type="button" aria-label={c} onClick={() => setF({ ...f, color: c })} className="h-7 w-7 rounded-full" style={{ background: c, boxShadow: f.color === c ? '0 0 0 3px rgba(0,0,0,0.25)' : 'none' }} />)}</div>
        </div>
      </div>
      <Btn onClick={() => run(rpc('api_wa_profile_save', { p_key: p.key, p: f }), 'Profile saved').then(reload)}>Save profile</Btn>

      <div className="space-y-2">
        <div className="font-semibold">WhatsApp number</div>
        <Suspense fallback={<LoadingSpinner />}><ProfileNumber brand={p.key} onChange={reload} /></Suspense>
      </div>

      <div className="space-y-1">
        <div className="font-semibold">Payment method</div>
        <div className="text-sm text-glass-secondary">{({ ok: 'Working: paid messages are being delivered.', added: 'Marked as added.', needed: 'Meta refused a message for payment: add or fix the card.', unknown: 'Not checked yet: add a card once in Meta.' })[pay.state || 'unknown']}</div>
        <div className="flex flex-wrap gap-2 pt-1">
          <a href={pay.link} target="_blank" rel="noopener noreferrer" className="px-3 py-1.5 rounded-xl text-sm font-semibold text-white" style={{ background: '#007AFF' }}>Open payment settings in Meta</a>
          {!['ok', 'added'].includes(pay.state) && <Btn ghost onClick={() => run(rpc('api_wa_payment_confirm', { p_key: p.key }), 'Marked as added').then(reload)}>I've added it</Btn>}
        </div>
        <div className="text-xs text-glass-secondary">Meta keeps card details; the CRM never sees them.</div>
      </div>
    </section>
  );
}

const Logo = () => <span className="h-11 w-11 rounded-[13px] inline-flex items-center justify-center text-white shrink-0" style={{ background: 'linear-gradient(160deg, #3BD16F, #1FA855)' }}><Icon name="chat" size={22} /></span>;
const Avatar = ({ p }) => (
  <span className="h-11 w-11 rounded-[13px] inline-flex items-center justify-center text-white text-lg font-bold shrink-0" style={{ background: p.color || '#25D366' }}>
    {(p.name || '?').trim().charAt(0).toUpperCase()}
  </span>
);
