// This month's WhatsApp cost at a glance (migration 168): rupees spent, free replies used of the monthly 1,000,
// and what was paid. Estimate from delivered messages and Meta's pricing in each status update; Meta's invoice is final.
import { useState } from 'react';
import Icon from '../icons';
import { rpc, useLoad } from './kit';

const inr = (n) => `₹${Number(n || 0).toLocaleString('en-IN', { maximumFractionDigits: 2 })}`;

export default function SpendBar({ brand }) {
  const [d] = useLoad(() => rpc('api_wa_spend', { p_brand: brand || null }), [brand], { refreshMs: 60000 });
  const [open, setOpen] = useState(false);
  if (!d) return null;
  const pct = Math.min(100, Math.round((d.free_used / Math.max(1, d.free_quota)) * 100));
  const tone = pct >= 90 ? '#FF3B30' : pct >= 70 ? '#FF9500' : '#34C759';
  return (
    <div className="glass-card p-3" data-testid="wa-spend">
      <button type="button" onClick={() => setOpen(!open)} aria-expanded={open} className="w-full text-left">
        <div className="flex flex-wrap items-center gap-x-4 gap-y-1">
          <span className="text-sm text-glass-secondary">{d.month}</span>
          <span className="text-sm"><b className="text-glass-primary text-base">{inr(d.spent)}</b> <span className="text-glass-secondary">spent (incl. {d.gst_pct}% GST)</span></span>
          <span className="text-sm text-glass-secondary">Free replies <b className="text-glass-primary">{d.free_used}</b> / {d.free_quota}</span>
          <span className="ml-auto text-glass-secondary" style={{ transform: open ? 'rotate(180deg)' : 'none', transition: 'transform .2s' }}><Icon name="chevronDown" size={16} /></span>
        </div>
        <div className="h-1.5 rounded-full mt-2 overflow-hidden" style={{ background: 'rgba(118,118,128,0.16)' }}>
          <div className="h-full rounded-full" style={{ width: `${Math.max(2, pct)}%`, background: tone, transition: 'width .4s' }} />
        </div>
      </button>
      {open && (
        <ul className="mt-3 grid sm:grid-cols-2 gap-x-6 gap-y-1 text-sm">
          <Li l="Paid welcomes and follow-ups (utility)" v={`${d.welcome_utility} × ${inr(d.rates?.utility)}`} />
          <Li l="Marketing templates" v={`${d.marketing} × ${inr(d.rates?.marketing)}`} />
          <Li l="Replies beyond the free 1,000" v={`${d.paid_replies} × ${inr(d.rates?.service)}`} />
          <Li l="Free templates (ads, 72-hour window)" v={d.free_templates} free />
          <Li l="Sent from the phone app" v={d.phone_app} free />
          <Li l="Free nudges before the 24 hours ran out" v={d.nudges} free />
          <Li l="Email invites sent" v={d.invites} free />
          <Li l="AI answers" v={d.ai_replies} free />
          <li className="sm:col-span-2 text-xs text-glass-secondary pt-1">Estimate from delivered messages ({inr(d.before_gst)} before GST). Meta's invoice in WhatsApp Manager is final.</li>
        </ul>
      )}
    </div>
  );
}

function Li({ l, v, free }) {
  return (
    <li className="flex justify-between gap-3">
      <span className="text-glass-secondary">{l}</span>
      <b style={{ color: free ? '#1E8E3E' : undefined }}>{v}{free ? ' · free' : ''}</b>
    </li>
  );
}
