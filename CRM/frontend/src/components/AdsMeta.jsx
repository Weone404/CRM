import { useState } from 'react';
import { useRoute, navigate, setParams } from '../utils/route';
import Icon from './icons';
import AdsLeads from './AdsLeads';
import AdsSetup, { SetupBanner, progress } from './AdsSetup';
import AdsMetaInsights from './AdsMetaInsights';
import AdsMetaStrategy from './AdsMetaStrategy';
import AdsMetaReports from './AdsMetaReports';
import AdsMetaQuality from './AdsMetaQuality';
import AdsMetaFunnel from './AdsMetaFunnel';
import AdsMetaAutomate from './AdsMetaAutomate';
import AdsMetaHealth from './AdsMetaHealth';
import AdsMetaMoney from './AdsMetaMoney';
import AdsMetaToday from './AdsMetaToday';
import { SpeedAlerts, LeadArchive } from './AdsMetaLeadTools';
import { Campaigns, Settings, edge, useSetupFor } from './Ads';
import { rpc, useLoad, WorkingBar, OfflineBar } from './adsKit';
import { PERIODS, periodRange, todayIn } from '../utils/ads';

// CRM > Meta Ads: its own section, separate from Google Ads. Same data and rules underneath (api_ads_*), filtered to
// Meta: campaigns of Meta ad accounts, Ads leads that came through Meta (lead forms, Meta ad → website, WhatsApp ads),
// the Meta setup checklist and Meta settings (keys, lead sources, the Meta-only stop).

// Four tabs (Dec 2026): Today for every day; Leads; Plan (strategy, insights, reports, funnel, campaigns) and Settings
// (account health, rules, setup, keys) keep the detail one step deeper. Old addresses (#/metaads/strategy ...) still open.
const TABS = [
  { id: 'today', label: 'Today', icon: 'chart' },
  { id: 'leads', label: 'Leads', icon: 'leads' },
  { id: 'plan', label: 'Plan', icon: 'zap' },
  { id: 'settings', label: 'Settings', icon: 'settings' },
];
const SUBS = {
  plan: [{ id: 'strategy', label: 'Strategy' }, { id: 'insights', label: 'Insights' }, { id: 'reports', label: 'Reports' },
    { id: 'funnel', label: 'Funnel' }, { id: 'campaigns', label: 'Campaigns' }],
  settings: [{ id: 'account', label: 'Account' }, { id: 'rules', label: 'Rules' }, { id: 'setup', label: 'Setup', admin: true },
    { id: 'keys', label: 'Keys', admin: true }],
};
const LEGACY = { home: ['today'], overview: ['today'], strategy: ['plan', 'strategy'], insights: ['plan', 'insights'], reports: ['plan', 'reports'],
  funnel: ['plan', 'funnel'], campaigns: ['plan', 'campaigns'], automate: ['settings', 'rules'], setup: ['settings', 'setup'] };
// Phones: the tab row scrolls sideways; keep the open tab visible without moving the page up or down.
const keepInRow = (el) => {
  const row = el?.parentElement; if (!row || row.scrollWidth <= row.clientWidth) return;
  const a = el.getBoundingClientRect(); const b = row.getBoundingClientRect();
  if (a.left < b.left) row.scrollLeft -= b.left - a.left + 8; else if (a.right > b.right) row.scrollLeft += a.right - b.right + 8;
};
const ago = (t) => { if (!t) return 'never'; const m = Math.round((Date.now() - new Date(t).getTime()) / 60000); return m < 1 ? 'just now' : m < 60 ? `${m} min ago` : m < 1440 ? `${Math.round(m / 60)} h ago` : `${Math.round(m / 1440)} d ago`; };

function Account({ access, st, go, edge }) {
  const [m] = useLoad(() => (access.is_admin ? rpc('api_ads_meta_settings').catch(() => null) : Promise.resolve(null)), [access.is_admin]);
  const p = st ? progress('meta', st) : null;
  const src = (k) => m?.sources?.find((s) => s.source === k) || {};
  const card = (label, value, sub, tone) => (
    <div className="glass-card p-3"><div className="text-[11px] text-glass-muted">{label}</div>
      <div className="text-2xl font-bold" style={{ color: tone || 'var(--glass-primary, #1C1C1E)' }}>{value}</div>
      {sub && <div className="text-[11px] text-glass-muted">{sub}</div>}</div>
  );
  return (
    <div className="space-y-3">
      {access.is_admin && p && (
        <button type="button" onClick={() => go('settings', 'setup')} className="w-full glass-card p-4 text-left">
          <div className="flex items-center gap-2"><span className="font-bold flex-1">Setup</span>
            <span className="text-sm font-semibold" style={{ color: p.first ? '#B25E00' : '#1E7B34' }}>{p.done} of {p.total} done</span></div>
          <div className="mt-2 h-2 rounded-full overflow-hidden" style={{ background: 'rgba(118,118,128,0.16)' }}>
            <div className="h-full rounded-full" style={{ width: `${Math.round((p.done / p.total) * 100)}%`, background: p.first ? '#0088FF' : '#34C759' }} /></div>
          <div className="text-xs text-glass-secondary mt-1">{p.first ? `Next: ${p.first.title}` : 'Everything is set up.'}</div>
        </button>)}
      {m && (
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
          {card('Form leads filed', src('instant_form').leads?.ingested ?? 0, `${src('instant_form').leads?.pending ?? 0} waiting`)}
          {card('Reports sent to Meta', ['instant_form', 'website', 'ctwa'].reduce((n, k) => n + (src(k).reports?.sent || 0), 0),
            `${['instant_form', 'website', 'ctwa'].reduce((n, k) => n + (src(k).reports?.failed || 0), 0)} not accepted`)}
          {card('Last call from Meta', ago(m.config.webhook_last_at), m.config.webhook_last_at ? 'webhook' : 'no lead yet')}
          {card('Sending to Meta', m.config.execution_paused ? 'Stopped' : 'On', m.config.execution_paused ? 'Settings → Resume' : 'emergency stop is off', m.config.execution_paused ? '#C4261D' : '#1E7B34')}
        </div>)}
      <AdsMetaHealth access={access} edge={edge} />
      <div className="grid md:grid-cols-2 gap-3"><SpeedAlerts access={access} /><LeadArchive access={access} /></div>
    </div>
  );
}

export default function AdsMeta({ access }) {
  const route = useRoute();
  const p = route.tab === 'metaads' ? route.params : {};
  const legacy = LEGACY[route.section];
  const view = TABS.some((t) => t.id === route.section) ? route.section : legacy ? legacy[0] : 'today';
  const subs = (SUBS[view] || []).filter((t) => !t.admin || access.is_admin);
  const want = legacy && legacy[1] ? legacy[1] : p.sub;
  const sub = subs.some((t) => t.id === want) ? want : subs[0]?.id;
  const go = (v, s) => navigate('metaads', v, s ? { ...p, sub: s } : { ...p, sub: undefined });
  const [clients] = useLoad(() => rpc('api_ads_clients'));
  const client = (clients || []).find((c) => c.id === p.client);
  const tz = client?.timezone || 'Asia/Kolkata';
  const period = PERIODS.some(([k]) => k === p.period) ? p.period : '30d';
  const { from, to } = periodRange(period, todayIn(tz), { from: p.from, to: p.to });
  const ctx = { client: client ? client.id : '', period, from, to, tz };
  const [st, check] = useSetupFor(access.is_admin, 'meta');
  const [, force] = useState(0);
  const setupLeft = access.is_admin && st && !st.loading && progress('meta', st).first;
  return (
    <div className="space-y-4" data-testid="meta-ads">
      <WorkingBar /><OfflineBar />
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div><h2 className="text-2xl font-bold text-glass-primary">Meta Ads</h2>
          <div className="text-xs text-glass-muted">{new Date().toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' })} · Facebook and Instagram</div></div>
        <div role="tablist" aria-label="Meta Ads" className="grid grid-cols-4 gap-1 p-1 rounded-2xl w-full sm:w-auto" style={{ background: 'rgba(118,118,128,0.14)' }} data-testid="meta-tabs">
          {TABS.map((t) => {
            const active = view === t.id;
            return (
              <button key={t.id} role="tab" aria-selected={active} onClick={() => go(t.id)}
                className="relative rounded-xl min-h-[44px] px-4 text-sm font-semibold"
                style={active ? { background: 'var(--glass-bg-solid, #fff)', boxShadow: '0 1px 2px rgba(0,0,0,0.10)' } : { color: 'var(--glass-secondary, #4A4F5C)' }}>
                {t.label}
                {t.id === 'settings' && setupLeft && <span aria-label="setup steps left" className="absolute top-1.5 right-1.5 h-2 w-2 rounded-full" style={{ background: '#FF9500' }} />}
              </button>);
          })}
        </div>
      </div>
      {access.is_admin && view === 'today' && <SetupBanner platform="meta" st={st} onOpen={() => go('settings', 'setup')} />}
      {subs.length > 0 && (
        <div role="tablist" aria-label={view === 'plan' ? 'Plan' : 'Settings'} className="flex gap-1.5 overflow-x-auto no-scrollbar" data-testid="meta-subtabs">
          {subs.map((t) => (
            <button key={t.id} role="tab" aria-selected={sub === t.id} onClick={() => go(view, t.id)} ref={sub === t.id ? keepInRow : undefined}
              className="shrink-0 rounded-full border px-4 min-h-[40px] text-sm font-semibold whitespace-nowrap"
              style={sub === t.id ? { borderColor: '#0088FF', background: 'rgba(0,136,255,0.10)', color: '#0A4FB4' } : { borderColor: 'rgba(118,118,128,0.24)' }}>{t.label}</button>))}
        </div>)}
      {view === 'plan' && sub === 'campaigns' && (
        <div className="flex flex-wrap gap-2 items-center">
          <select aria-label="Client" className="glass-input px-3 py-2 text-sm" value={ctx.client} onChange={(e) => setParams({ client: e.target.value })}>
            <option value="">All clients</option>{(clients || []).filter((c) => c.active).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </select>
          <select aria-label="Period" className="glass-input px-3 py-2 text-sm" value={period} onChange={(e) => setParams({ period: e.target.value })}>
            {PERIODS.filter(([k]) => k !== 'custom').map(([k, l]) => <option key={k} value={k}>{l}</option>)}
          </select>
        </div>)}
      {view === 'today' && <AdsMetaToday access={access} edge={edge} />}
      {view === 'leads' && <AdsLeads access={access} platform="meta" />}
      {view === 'plan' && sub === 'strategy' && <AdsMetaStrategy access={access} edge={edge} />}
      {view === 'plan' && sub === 'insights' && <AdsMetaInsights access={access} edge={edge} />}
      {view === 'plan' && sub === 'reports' && <ReportsView access={access} edge={edge} />}
      {view === 'plan' && sub === 'funnel' && <AdsMetaFunnel access={access} edge={edge} />}
      {view === 'plan' && sub === 'campaigns' && <div className="space-y-3"><AdsMetaMoney access={access} edge={edge} /><Campaigns ctx={ctx} access={access} platform="meta" /></div>}
      {view === 'settings' && sub === 'account' && <Account access={access} st={st} go={go} edge={edge} />}
      {view === 'settings' && sub === 'rules' && <AdsMetaAutomate access={access} edge={edge} />}
      {view === 'settings' && sub === 'setup' && access.is_admin && <AdsSetup platform="meta" edge={edge} st={st || {}} check={async () => { const r = await check(); force((n) => n + 1); return r; }} />}
      {view === 'settings' && sub === 'keys' && access.is_admin && <Settings platform="meta" />}
    </div>
  );
}

// Reports: Meta's numbers (Ads Manager style) or what the CRM adds (lead quality and score).
function ReportsView({ access, edge }) {
  const [mode, setMode] = useState('meta');
  return (
    <div className="space-y-3">
      <div role="tablist" aria-label="Report type" className="inline-flex rounded-xl overflow-hidden no-print" style={{ background: 'rgba(118,118,128,0.12)' }}>
        {[['meta', 'Meta results'], ['quality', 'Lead quality (CRM)']].map(([id, l]) => (
          <button key={id} role="tab" aria-selected={mode === id} onClick={() => setMode(id)} className="px-3 py-1.5 text-sm font-semibold"
            style={mode === id ? { background: '#0088FF', color: '#fff' } : {}}>{l}</button>))}
      </div>
      {mode === 'meta' ? <AdsMetaReports access={access} edge={edge} /> : <AdsMetaQuality access={access} />}
    </div>);
}
