// MEBAA > sending several emails: one company per call, a pause between them, progress, Pause / Continue.
// Stops at the first login problem or when the hourly limit is reached, and says when it can go on.
import { useEffect, useRef, useState } from 'react';
import { Sheet, Pill } from './ui';
import { mebaaFn, KIND } from './kit';

export default function SendRun({ items, throttle = 5, title, onClose, onSent }) {
  const [state, setState] = useState('ready');        // ready | running | paused | stopped | done
  const [i, setI] = useState(0);
  const [log, setLog] = useState([]);
  const [stopNote, setStopNote] = useState('');
  const pause = useRef(false);
  const alive = useRef(true);
  useEffect(() => () => { alive.current = false; }, []);

  const go = async () => {
    pause.current = false; setState('running'); setStopNote('');
    for (let k = i; k < items.length; k++) {
      if (!alive.current) return;
      if (pause.current) { setState('paused'); setI(k); return; }
      const it = items[k];
      let line;
      try {
        const r = await mebaaFn('send', { company_id: it.id, kind: it.kind });
        line = { ...it, ok: r.ok, detail: r.ok ? (r.warning || 'Sent') : r.detail };
        if (r.ok) onSent?.(r.company);
        if (!r.ok && r.auth) { setLog((l) => [line, ...l]); setI(k + 1); setState('stopped'); setStopNote('The mail server refused the login. Check the mailbox password in Settings.'); return; }
      } catch (e) {
        line = { ...it, ok: false, detail: e.message };
        if (e.status === 429 || e.status === 401 || e.status === 0) {
          setLog((l) => [line, ...l]); setI(k); setState('stopped');
          setStopNote(e.status === 429 ? e.message : e.status === 0 ? 'Connection lost. Continue when you are back online.' : e.message);
          return;
        }
      }
      if (!alive.current) return;
      setLog((l) => [line, ...l]); setI(k + 1);
      if (k < items.length - 1) await new Promise((r) => setTimeout(r, Math.max(2, throttle) * 1000));
    }
    if (alive.current) setState('done');
  };

  const sent = log.filter((l) => l.ok).length;
  const failed = log.filter((l) => !l.ok).length;
  const pct = items.length ? Math.round((i / items.length) * 100) : 0;
  const close = () => { pause.current = true; onClose(); };

  return (
    <Sheet onClose={state === 'running' ? () => { pause.current = true; } : close} title={title} sub={`${items.length} email${items.length === 1 ? '' : 's'} · ${throttle} s between each`}>
      <div className="mb-card mb-card-pad">
        <div className="flex items-center justify-between mb-2 text-[15px]">
          <span className="font-semibold">{state === 'done' ? 'Finished' : state === 'running' ? `Sending ${Math.min(i + 1, items.length)} of ${items.length}…` : state === 'paused' ? 'Paused' : state === 'stopped' ? 'Stopped' : 'Ready'}</span>
          <span className="mb-note">{sent} sent{failed ? ` · ${failed} not sent` : ''}</span>
        </div>
        <div className="mb-progress" role="progressbar" aria-valuenow={pct} aria-valuemin={0} aria-valuemax={100}><span style={{ width: `${pct}%` }} /></div>
        {stopNote && <div className="mb-banner mt-3"><span>{stopNote}</span></div>}
        <div className="flex gap-2 justify-end mt-4">
          {state === 'running' && <button type="button" className="mb-btn mb-btn-plain" onClick={() => { pause.current = true; }}>Pause</button>}
          {(state === 'ready' || state === 'paused' || state === 'stopped') && i < items.length && (
            <button type="button" className="mb-btn" onClick={go}>{state === 'ready' ? `Send ${items.length}` : 'Continue'}</button>
          )}
          {state !== 'running' && <button type="button" className="mb-btn mb-btn-plain" onClick={close}>{state === 'done' ? 'Done' : 'Close'}</button>}
        </div>
        {state === 'running' && <div className="mb-note mt-2">Keep this window open until it finishes. Pause stops after the current email.</div>}
      </div>
      {state === 'ready' && (
        <div className="mb-list max-h-[320px] overflow-auto">
          {items.map((it) => (
            <div key={`${it.id}-${it.kind}`} className="mb-row" style={{ minHeight: 48 }}>
              <div className="mb-row-main"><div className="mb-row-title text-[15px]">{it.company}</div><div className="mb-row-sub">{it.to}</div></div>
              <Pill tone="blue">{KIND[it.kind]}</Pill>
            </div>
          ))}
        </div>
      )}
      {log.length > 0 && (
        <div className="mb-list max-h-[320px] overflow-auto">
          {log.map((l, k) => (
            <div key={k} className="mb-row" style={{ minHeight: 48 }}>
              <div className="mb-row-main"><div className="mb-row-title text-[15px]">{l.company}</div><div className="mb-row-sub">{l.detail}</div></div>
              <Pill tone={l.ok ? 'green' : 'red'}>{l.ok ? 'Sent' : 'Not sent'}</Pill>
            </div>
          ))}
        </div>
      )}
    </Sheet>
  );
}
