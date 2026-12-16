// The lead window for website / JustDial / walk-in leads. A status banner, then three steps (what happened, their
// answer, next step) from LeadWork; student details, demo and notes stay folded under "Add details".
//   Phones: a bottom sheet, actions first, a Save bar that stays at the bottom.
//   Tablet / desktop: two columns (the call on the right, the lead and its history on the left).
// Saves: api_lead_outcome (migration 151) for a call; the final result (admission / booking) through onContact.
import { lazy, Suspense, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { displayPhone, formatRelativeTime } from '../utils/formatters';
import QuoteGenerator from './QuoteGenerator';
import { CLOSURE, charterRef, formatTime, formatTripDate, labelOf, routeLine, segmentOf, shortPlace } from '../utils/charter';
import { modalProps } from './ui/overlay';
import { confirmDialog } from './ui/dialogs';
import QuickActions, { CloseButton } from './ui/QuickActions';
import { showToast } from '../utils/toast';
import Icon from './icons';
import { TEMP, temperature } from '../utils/leadPlan';
import { Section, Timeline, historyOf, useWorkspace } from './leads/LeadPlanner';
import LeadWork, { LeadWorkBar } from './leads/LeadWork';
import { organicSource } from './leads/hub';
import './leads/leads.css';
import { navigate } from '../utils/route';
import { placeQuery, PREF_CLASS } from './fleet/kit';
import { USE_SUPABASE } from '../backend/mode';

const LeadWhatsApp = lazy(() => import('./whatsapp/LeadWhatsApp'));
const LeadFleet = lazy(() => import('./fleet/LeadFleet'));

const initials = (n) => String(n || '?').trim().split(/\s+/).slice(0, 2).map((w) => w[0]?.toUpperCase() || '').join('') || '?';

function Pill({ children, fg = '#3C3C43', bg = 'rgba(118,118,128,0.12)', dot }) {
  return (
    <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-semibold whitespace-nowrap" style={{ color: fg, background: bg }}>
      {dot && <span className="w-1.5 h-1.5 rounded-full" style={{ background: dot }} />}{children}
    </span>
  );
}

export default function LeadDetail({ lead, onClose, onContact, onRefresh, nextLead, onOpenLead, canFleet }) {
  const isCharter = segmentOf(lead) === 'charter';
  const isLegal = segmentOf(lead) === 'legal';   // legalgroup.in (migration 174): no course, demo or fee quote
  const simple = isCharter || isLegal;
  const closure = CLOSURE[isCharter ? 'charter' : isLegal ? 'legal' : 'aviation'];
  const trip = lead.charter_details || {};
  const { ws, reload } = useWorkspace('lead', lead.id);

  const work = useRef(null);
  const [status, setStatus] = useState(null);
  const [showQuoteGen, setShowQuoteGen] = useState(false);
  const [closing, setClosing] = useState(false);
  const history = useMemo(() => historyOf(ws), [ws]);
  const temp = temperature(lead);
  const dirty = Boolean(status?.dirty);

  const requestClose = async () => {
    if (dirty && !(await confirmDialog('Discard your changes?', { message: 'What you picked or typed in this window will be lost.', confirmText: 'Discard', cancelText: 'Keep editing', danger: true }))) return;
    onClose();
  };
  const saved = async (goNext) => {
    await onRefresh?.();
    if (goNext && nextLead) { showToast(`Next: ${nextLead.name}`, 'success'); onOpenLead(nextLead); }
  };
  const finalResult = async (o) => {
    if (!(await confirmDialog(`Mark as ${o.label}?`, { message: 'This closes the lead with the final result.', confirmText: o.label }))) return;
    setClosing(true);
    try { await onContact(lead.id, { closure_outcome: o.value, note: '' }); await onRefresh?.(); onClose(); } catch { /* onContact showed the error */ } finally { setClosing(false); }
  };

  const waText = isCharter
    ? `Hello ${lead.name}, this is Book My Charter regarding your charter enquiry ${charterRef(lead.id)} (${routeLine(trip)}${trip.departureDate ? `, ${formatTripDate(trip.departureDate)}` : ''}).`
    : isLegal ? `Hello ${lead.name}, this is Legal Group regarding your enquiry on our website.`
    : `Hello ${lead.name}, this is We One Aviation regarding your enquiry.`;

  const tripRows = isCharter ? [
    ['From', trip.from], ['To', trip.to],
    ['Departure', [formatTripDate(trip.departureDate), formatTime(trip.departureTime)].filter(Boolean).join(' · ') || null],
    ['Trip', trip.tripType ? labelOf(trip.tripType) : null], ['Return', trip.returnDate ? formatTripDate(trip.returnDate) : null],
    ['Passengers', trip.passengers], ['Aircraft preference', trip.aircraftPreference ? labelOf(trip.aircraftPreference) : null],
    ['Purpose', trip.purpose ? labelOf(trip.purpose) : null], ['Flexible dates', trip.flexibleDates ? 'Yes' : null],
    ['Requirements', trip.additionalRequirements], ['Page', trip.sourcePath],
  ].filter(([, v]) => v !== null && v !== undefined && v !== '') : [];

  const src = organicSource(lead);
  const about = [
    !simple && ['Course', lead.course_interest],
    isLegal && ['Matter', lead.course_interest],
    isLegal && ['Message', lead.last_note],
    lead.guardian_name && ['Guardian', lead.guardian_name],
    !simple && ['Address', lead.address],
    ['Came from', src.detail],
    ['Received', lead.created_at ? new Date(lead.created_at).toLocaleString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true }) : null],
    ws?.owner && ['Looked after by', ws.owner.name],
  ].filter((r) => r && r[1]);


  return (
    <>
      {createPortal(
        <div className="fixed inset-0 glass-overlay z-50 flex items-end sm:items-center justify-center sm:p-4" data-nosheet="" {...modalProps(requestClose)}>
          <div className="lp-sheet" role="dialog" aria-modal="true" aria-label={`Lead: ${lead.name}`}>
            <div className="lp-grab" aria-hidden="true" />
            {/* header */}
            <div className="flex items-start gap-3 px-4 sm:px-6 pt-3 sm:pt-5 pb-3" style={{ borderBottom: '0.5px solid rgba(60,60,67,0.15)' }}>
              <div className="w-12 h-12 rounded-full grid place-items-center text-white font-bold text-[17px] shrink-0"
                style={{ background: isCharter ? 'linear-gradient(160deg,#5AC8FA,#007AFF)' : 'linear-gradient(160deg,#7D7AFF,#5856D6)' }}>{initials(lead.name)}</div>
              <div className="min-w-0 flex-1">
                <h2 className="text-[19px] sm:text-[22px] font-bold text-glass-primary leading-tight truncate">{lead.name}</h2>
                <div className="text-[13px] text-glass-secondary truncate">{displayPhone(lead.phone)}{lead.email ? ` · ${lead.email}` : ''}</div>
                <div className="flex flex-wrap gap-1 mt-1.5">
                  <Pill fg="#0058C2" bg="rgba(0,122,255,0.10)">{lead.status === 'new' || !lead.status ? 'New' : lead.status}</Pill>
                  {temp && <Pill fg={TEMP[temp].fg} bg={TEMP[temp].bg} dot={TEMP[temp].dot}>{TEMP[temp].label}</Pill>}
                  {lead.interest_track && <Pill>{lead.interest_track}</Pill>}
                  <Pill fg={src.key === 'walkin' ? '#8A4B00' : undefined} bg={src.key === 'walkin' ? '#FFF4E5' : undefined}>{src.key === 'walkin' ? 'Walk-in enquiry' : src.label}</Pill>
                  {lead.created_at && <Pill>{formatRelativeTime(lead.created_at)}</Pill>}
                  {isCharter && <Pill>{charterRef(lead.id)}</Pill>}
                </div>
              </div>
              <CloseButton onClick={requestClose} />
            </div>

            {/* body */}
            <div className="flex-1 overflow-y-auto overflow-x-hidden overscroll-contain px-3 sm:px-6 py-3 sm:py-4">
              <QuickActions phone={lead.phone} email={lead.email} name={lead.name} waText={waText} className="mb-3" />
              {USE_SUPABASE && <Suspense fallback={null}><LeadWhatsApp leadId={lead.id} /></Suspense>}
              <div className="grid gap-3 lg:grid-cols-[minmax(0,0.95fr)_minmax(0,1.15fr)] items-start">
                {/* right on desktop, first on phones: what to do now */}
                <div className="space-y-3 min-w-0">
                  <LeadWork ref={work} kind="lead" id={lead.id} isCharter={simple} lastNote={lead.last_note}
                    ws={ws} reloadWs={reload} onStatus={setStatus} onSaved={saved} />
                  {!lead.closure_outcome && (
                    <Section icon="checkCircle" title="Final result" hint={isCharter ? 'When the booking is confirmed or lost for good.' : isLegal ? 'When the client engages the firm, or the matter is declined.' : 'When the admission is done or lost for good.'} tone="#1C1C1E">
                      <div className="grid grid-cols-2 gap-2">
                        {[[closure.positive, '#34C759'], [closure.negative, '#8E8E93']].map(([o, c]) => (
                          <button key={o.value} type="button" className="lp-chip" disabled={closing} style={{ borderColor: c, color: c, background: '#fff' }} onClick={() => finalResult(o)}>{o.label}</button>
                        ))}
                      </div>
                    </Section>
                  )}
                </div>

                {/* left on desktop: who this is */}
                <div className="space-y-3 min-w-0 lg:order-first">
                  {isCharter ? (
                    <Section icon="plane" title={`${shortPlace(trip.from)} → ${shortPlace(trip.to)}`} hint={charterRef(lead.id)} tone="#007AFF">
                      <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-[14px]">
                        {tripRows.map(([k, v]) => <div key={k} className="contents"><dt className="text-glass-secondary">{k}</dt><dd className="text-glass-primary break-words">{v}</dd></div>)}
                      </dl>
                      {canFleet && trip.from && (
                        <button type="button" className="lp-btn w-full mt-3" style={{ color: '#08111E', background: 'linear-gradient(180deg, #F6E3A9, #E9C46A)', boxShadow: '0 6px 16px rgba(233,196,106,0.3)' }}
                          onClick={() => { navigate('fleet', 'find', { from: placeQuery(trip.from), to: placeQuery(trip.to), pax: trip.passengers, cls: PREF_CLASS[trip.aircraftPreference], date: trip.departureDate, lead: lead.id }); onClose(); }}>
                          <Icon name="plane" size={16} />Find aircraft for this trip
                        </button>
                      )}
                      {canFleet && <Suspense fallback={null}><LeadFleet leadId={lead.id} trip={{ fromCode: placeQuery(trip.from), toCode: placeQuery(trip.to) }} onLeave={onClose} /></Suspense>}
                    </Section>
                  ) : null}
                  <Section icon="profile" title="About this lead" tone="#8E8E93">
                    <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-[14px]">
                      {about.map(([k, v]) => <div key={k} className="contents"><dt className="text-glass-secondary">{k}</dt><dd className="text-glass-primary break-words">{v}</dd></div>)}
                    </dl>
                    {!simple && (
                      <button type="button" className="lp-btn lp-btn-soft w-full mt-3" onClick={() => setShowQuoteGen(true)}><Icon name="form" size={16} />Make a fee quote</button>
                    )}
                  </Section>
                  <Section icon="clock" title="History" hint={history.length ? `${history.length} so far` : null} tone="#5AC8FA">
                    <Timeline items={history} />
                  </Section>
                </div>
              </div>
            </div>

            {/* save bar */}
            <LeadWorkBar status={status} nextLabel={nextLead?.name} onSave={(goNext) => work.current?.save(goNext).then((ok) => { if (ok && !(goNext && nextLead)) onClose(); })} />
          </div>
        </div>,
        document.body,
      )}
      {showQuoteGen && <QuoteGenerator lead={lead} onClose={() => setShowQuoteGen(false)} />}
    </>
  );
}
