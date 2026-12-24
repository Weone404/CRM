import { useState, useEffect, useCallback, useMemo } from 'react';
import { createPortal } from 'react-dom';
import { apiFetch } from '../api';
import { showToast } from '../utils/toast';
import { countryName } from '../utils/country';
import { modalProps } from './ui/overlay';
import { GoLink } from './ui/LinkTile';
import { useRoute, setParams, navigate } from '../utils/route';
import { livePoll } from '../utils/liveGate';
import './leads/leads.css';
import './flightbridge-inbox.css';

// FlightBridge Inbox, in plain words.
// Three boxes: Replies (real messages from schools, new ones first), Automatic replies, Not delivered.
// Tap a reply: a pop-up shows what we sent, what they wrote, a one-line summary and the next steps.
// Opening a reply marks it as read; the Inbox button in the menu counts replies not opened yet.

async function call(path, opts = {}) {
  const res = await apiFetch(`/api/flightbridge${path}`, {
    token: localStorage.getItem('token'), ...opts, headers: { 'Content-Type': 'application/json', ...(opts.headers || {}) },
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.detail || `HTTP ${res.status}`);
  return data;
}

const BOXES = [
  { id: 'replies', label: 'Replies', empty: 'No replies from schools yet.' },
  { id: 'auto', label: 'Automatic replies', empty: 'No automatic replies.' },
  { id: 'bounces', label: 'Not delivered', empty: 'Every email was delivered.' },
];
const TASK_WORDS = { open: 'Reply waiting for your OK', approved: 'Reply approved', edited_approved: 'Reply approved', rejected: 'Reply rejected', more_research: 'Reply on hold', resolved: 'Handled' };

export function when(ts) {
  if (!ts) return '';
  const d = new Date(ts);
  const days = Math.floor((Date.now() - d.getTime()) / 86400000);
  if (days < 1) return d.toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' });
  if (days === 1) return 'Yesterday';
  if (days < 7) return `${days} days ago`;
  return d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', ...(d.getFullYear() !== new Date().getFullYear() ? { year: 'numeric' } : {}) });
}
const place = (c) => (c ? countryName(c) || c : '');
const school = (m) => m.org_name || (m.box === 'bounces' ? 'School not identified' : 'Unknown sender');

function Tag({ children, tone = 'blue' }) {
  return <span className={`fbi-tag fbi-tag-${tone}`}>{children}</span>;
}

function Row({ m, onOpen }) {
  const waiting = m.task_status === 'open';
  return (
    <li>
      <button type="button" className={`fbi-row${m.seen ? '' : ' fbi-new'}${m.done ? ' fbi-done' : ''}`} onClick={() => onOpen(m.id)} data-testid="fbi-row">
        <span className="fbi-dot" aria-hidden="true" />
        <span className="fbi-main">
          <span className="fbi-top">
            <span className="fbi-name">{school(m)}{m.country ? <span className="fbi-place"> · {place(m.country)}</span> : null}</span>
            <span className="fbi-when">{when(m.occurred_at)}</span>
          </span>
          {m.snippet ? <span className="fbi-snip">“{m.snippet}”</span> : null}
          <span className="fbi-tags">
            {(Array.isArray(m.tags) ? m.tags : []).map((t) => <Tag key={t} tone={t === 'Interested' ? 'green' : t === 'Not interested' || t === 'Asked to stop emails' ? 'gray' : 'blue'}>{t}</Tag>)}
            {waiting ? <Tag tone="amber">Reply waiting for your OK</Tag> : null}
            {m.done ? <Tag tone="gray">Done</Tag> : null}
            {m.unmatched ? <Tag tone="gray">Not linked to a school</Tag> : null}
          </span>
          <span className="sr-only">{m.seen ? 'Opened' : 'New'}</span>
        </span>
      </button>
    </li>
  );
}

// Not delivered: one line per address, with how many times and the reason in plain words.
function BounceList({ rows, onOpen }) {
  const groups = useMemo(() => {
    const map = new Map();
    for (const m of rows) {
      const key = m.bounce?.address || m.from_address;
      const g = map.get(key) || { key, address: m.bounce?.address, reason: m.bounce?.reason, school: school(m), country: m.country, last: m.occurred_at, n: 0, first: m.id };
      g.n += 1;
      map.set(key, g);
    }
    return [...map.values()];
  }, [rows]);
  return (
    <ul className="fbi-list">
      {groups.map((g) => (
        <li key={g.key}>
          <button type="button" className="fbi-row fbi-bounce" onClick={() => onOpen(g.first)} data-testid="fbi-bounce">
            <span className="fbi-main">
              <span className="fbi-top"><span className="fbi-name">{g.school}{g.country ? <span className="fbi-place"> · {place(g.country)}</span> : null}</span><span className="fbi-when">{when(g.last)}</span></span>
              <span className="fbi-snip">Couldn't reach <b>{g.address || 'this address'}</b>: {g.reason}.</span>
              {g.n > 1 ? <span className="fbi-tags"><Tag tone="gray">{g.n} times</Tag></span> : null}
            </span>
          </button>
        </li>
      ))}
    </ul>
  );
}

function Bubble({ who, date, children, mine }) {
  return (
    <div className={`fbi-msg${mine ? ' fbi-mine' : ''}`}>
      <div className="fbi-msg-head">{who} · {date}</div>
      <div className="fbi-msg-body">{children}</div>
    </div>
  );
}

// The email we sent: folded to its subject, so their reply stays the first thing you read.
function Sent({ e }) {
  const [open, setOpen] = useState(false);
  return (
    <Bubble mine who="Your email" date={when(e.occurred_at)}>
      {e.subject ? <div className="fbi-subj">{e.subject}</div> : null}
      {open ? <div className="fbi-pre">{e.text || ''}</div> : null}
      <button type="button" className="fbi-more" aria-expanded={open} onClick={() => setOpen(!open)}>{open ? 'Hide your email' : 'Show your email'}</button>
    </Bubble>
  );
}

function Sheet({ id, onClose, onChanged }) {
  const [m, setM] = useState(null);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    let live = true;
    call(`/inbox/${id}`).then((x) => { if (live) { setM(x); onChanged?.(); } }, (e) => live && setErr(e.message));
    return () => { live = false; };
  }, [id]); // eslint-disable-line react-hooks/exhaustive-deps
  const setDone = async (done) => {
    setBusy(true);
    try { await call(`/inbox/${id}/done`, { method: 'POST', body: JSON.stringify({ done }) }); showToast(done ? 'Marked as done' : 'Moved back to new', 'success'); onChanged?.(); onClose(); }
    catch (e) { showToast(e.message, 'error'); } finally { setBusy(false); }
  };
  const bounce = m?.box === 'bounces';
  const copy = async (text) => { try { await navigator.clipboard.writeText(text); showToast('Copied', 'success'); } catch { showToast('Could not copy', 'error'); } };
  return createPortal(
    <div className="fixed inset-0 glass-overlay z-50 flex items-end sm:items-center justify-center sm:p-4" {...modalProps(onClose)}>
      <div className="lp-sheet fbi-sheet" role="dialog" aria-modal="true" aria-label={m ? school(m) : 'Message'} data-testid="fbi-sheet">
        <div className="fbi-sheet-head">
          <div className="min-w-0">
            <h2 className="fbi-sheet-title">{m ? school(m) : 'Loading…'}</h2>
            <div className="fbi-sheet-sub">{m ? [place(m.country), m.from_address].filter(Boolean).join(' · ') : ' '}</div>
          </div>
          <button type="button" className="fbi-x" aria-label="Close" onClick={onClose}>×</button>
        </div>
        <div className="fbi-sheet-body">
          {err ? <p className="text-red-600 text-sm">{err}</p> : null}
          {m && !bounce ? (
            <>
              <div className="fbi-short" data-testid="fbi-short"><b>In short:</b> {m.in_short}</div>
              {m.questions?.length ? (
                <div className="fbi-qs"><div className="fbi-qs-h">They asked</div><ul>{m.questions.map((q) => <li key={q}>{q}</li>)}</ul></div>
              ) : null}
              {m.careful ? <div className="fbi-warn">This email contains instructions aimed at an AI. Read it yourself before acting on it.</div> : null}
              <Bubble who={m.box === 'auto' ? 'Automatic reply' : 'They replied'} date={when(m.occurred_at)}>
                {m.subject ? <div className="fbi-subj">{m.subject}</div> : null}
                <div className="fbi-pre">{m.text || '(empty message)'}</div>
              </Bubble>
              {(m.earlier || []).length ? <div className="fbi-earlier-h">Earlier in this conversation</div> : null}
              {[...(m.earlier || [])].reverse().map((e) => (e.direction === 'outbound'
                ? <Sent key={e.id} e={e} />
                : <Bubble key={e.id} who="They wrote earlier" date={when(e.occurred_at)}><div className="fbi-pre">{e.text}</div></Bubble>))}
            </>
          ) : null}
          {m && bounce ? (
            <>
              <div className="fbi-short"><b>Not delivered:</b> the email to <b>{m.bounce?.address || 'this school'}</b> did not arrive, because {m.bounce?.reason}.</div>
              <p className="fbi-help">Nothing more will be sent to an address that bounced. To reach this school, find another email address on its website and add it in the Pipeline.</p>
              {(m.earlier || []).filter((e) => e.direction === 'outbound').slice(-1).map((e) => <Sent key={e.id} e={e} />)}
            </>
          ) : null}
        </div>
        {m ? (
          <div className="fbi-sheet-foot">
            {m.task_id && m.task_status === 'open' ? (
              <button type="button" className="fbi-btn fbi-btn-primary" onClick={() => { onClose(); navigate('partnerships', 'queue', { open: m.task_id }); }} data-testid="fbi-review">Review our reply</button>
            ) : m.task_id ? (
              <button type="button" className="fbi-btn" onClick={() => { onClose(); navigate('partnerships', 'queue', { open: m.task_id, status: m.task_status }); }}>{TASK_WORDS[m.task_status] || 'See our reply'}</button>
            ) : null}
            {m.org_name ? (
              <GoLink to={['partnerships', 'pipeline', { q: m.org_name }]} className="fbi-btn" onClick={onClose}>Open in Pipeline</GoLink>
            ) : null}
            <button type="button" className="fbi-btn" onClick={() => copy(bounce ? (m.bounce?.address || m.from_address) : m.from_address)}>{bounce ? 'Copy failed address' : 'Copy their email'}</button>
            {!bounce ? (
              <button type="button" className="fbi-btn" disabled={busy} onClick={() => setDone(!m.done)} data-testid="fbi-done">{m.done ? 'Move back to new' : 'Mark as done'}</button>
            ) : null}
          </div>
        ) : null}
      </div>
    </div>,
    document.body,
  );
}

export default function FlightBridgeInbox({ counts, onCountsChange }) {
  const route = useRoute();
  const box = BOXES.some((b) => b.id === route.params.box) ? route.params.box : 'replies';
  const openId = route.params.msg || null;
  const [rows, setRows] = useState(null);
  const load = useCallback(async () => {
    try { const got = await call(`/inbox?box=${box}`); setRows(Array.isArray(got) ? got : []); } catch (e) { showToast(e.message, 'error'); setRows([]); }
  }, [box]);
  useEffect(() => { setRows(null); load(); return livePoll(load, 60000); }, [load]);
  const changed = () => { load(); onCountsChange?.(); };
  const n = { replies: counts?.replies, auto: counts?.auto, bounces: counts?.bounces };
  return (
    <div className="space-y-3" data-testid="fb-inbox">
      <div className="fbi-boxes" role="tablist" aria-label="Inbox">
        {BOXES.map((b) => (
          <button key={b.id} type="button" role="tab" aria-selected={box === b.id} className={`fbi-box${box === b.id ? ' on' : ''}`}
            onClick={() => setParams({ box: b.id === 'replies' ? undefined : b.id, msg: undefined })} data-testid={`fbi-box-${b.id}`}>
            {b.label}
            {b.id === 'replies' && counts?.new ? <span className="fbi-count" aria-label={`${counts.new} new`}>{counts.new} new</span>
              : n[b.id] != null ? <span className="fbi-num">{n[b.id]}</span> : null}
          </button>
        ))}
      </div>
      {rows === null ? <div className="text-center text-glass-muted py-10">Loading…</div> : null}
      {rows && rows.length === 0 ? <div className="text-center text-glass-muted py-10">{BOXES.find((b) => b.id === box).empty}</div> : null}
      {rows && rows.length > 0 && box !== 'bounces' ? (
        <ul className="fbi-list">{rows.map((m) => <Row key={m.id} m={m} onOpen={(id) => setParams({ msg: id })} />)}</ul>
      ) : null}
      {rows && rows.length > 0 && box === 'bounces' ? <BounceList rows={rows} onOpen={(id) => setParams({ msg: id })} /> : null}
      {openId ? <Sheet id={openId} onClose={() => setParams({ msg: undefined })} onChanged={changed} /> : null}
    </div>
  );
}
