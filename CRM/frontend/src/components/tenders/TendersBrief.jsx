// Home > Tenders: one card with today's TenderDetail numbers (new today, closing in 48h, in progress) and whether this
// morning's sync worked. Only for people who can open Tenders (api_td_summary answers can_view = false for everyone else).
import { rpc, useLoad } from '../adsKit';
import Icon from '../icons';
import { RUN_STATUS, when } from './kit';

export default function TendersBrief({ go }) {
  const [s, , err] = useLoad(() => rpc('api_td_summary'), [], { onFocus: false });
  const [av] = useLoad(() => rpc('api_av_summary').catch(() => null), [], { onFocus: false });   // migration 165
  if (err || !s?.can_view) return null;
  const c = s.counts || {};
  const run = s.last_run;
  const bad = run && ['login_failed', 'parser_error', 'blocked', 'error'].includes(run.status);
  const cell = (n, l, params, red) => (
    <button type="button" className="flex flex-col items-start text-left min-h-[44px] tile-link" onClick={() => go('tenders', null, params)}>
      <span className="text-[24px] font-semibold leading-tight" style={{ color: red && n ? '#C62828' : 'var(--label-1, #1C1C1E)' }}>{n ?? '–'}</span>
      <span className="text-[13px] text-glass-secondary">{l}</span>
    </button>
  );
  return (
    <section className="glass-card p-4 sm:p-5" aria-label="Tenders">
      <div className="flex items-center gap-2 mb-2">
        <Icon name="policy" size={17} />
        <h2 className="m-0 text-[16px] font-semibold text-glass-primary flex-1">Tenders</h2>
        <span className="text-[12px]" style={{ color: bad ? '#B26A00' : '#8E8E93' }}>
          {run ? `${RUN_STATUS[run.status]?.[0] || run.status} ${when(run.finished_at || run.started_at)}` : 'Not synced yet'}
        </span>
      </div>
      {bad && <div className="text-[12.5px] mb-2" style={{ color: '#B26A00' }}>This morning’s TenderDetail sync didn’t work{run.error ? `: ${run.error}` : ''}.</div>}
      <div className="grid grid-cols-3 gap-3">
        {cell(c.new_today, 'New today', { sort: 'newest' })}
        {cell(c.closing_48h, 'Closing in 48h', { within: '2' }, true)}
        {cell(c.in_progress, 'In progress', { stage: 'reviewing|interested|preparing_bid' })}
      </div>
      {av ? (
        <button type="button" className="mt-3 w-full flex items-center gap-2 text-left min-h-[44px] tile-link text-[13.5px]" onClick={() => go('tenders', null, { src: 'av' })}>
          <Icon name="plane" size={15} />
          <span className="flex-1 text-glass-primary">Aviation auctions: <b>{av.live ?? 0}</b> live · <b>{av.new_today ?? 0}</b> new today · <b style={{ color: av.closing_7 ? '#C62828' : undefined }}>{av.closing_7 ?? 0}</b> closing in 7 days</span>
          <Icon name="chevronRight" size={15} />
        </button>
      ) : null}
    </section>
  );
}
