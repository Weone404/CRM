// WhatsApp > Bot (migrations 171-172). One screen:
//   Database: everything the bot may tell students, in plain language. The AI reads it for every question the flow does
//     not cover and replies short, warm and in the student's language. Save = live. Fees stay out (counsellors send them).
//   Test chat: ask like a student; nothing is sent or charged. A wrong or missing answer: "Add the right answer".
//   Questions the bot could not answer: from real chats, most asked first; answering one adds it to the Database.
//   AI keys: up to 3 Groq and 2 Gemini keys, tried in order; all busy = a counsellor takes the chat.
import { useEffect, useRef, useState } from 'react';
import Icon from '../icons';
import { modalProps } from '../ui/overlay';
import { confirmDialog } from '../ui/dialogs';
import { Switch } from '../ui/AppleControls';
import { navigate } from '../../utils/route';
import { showToast } from '../../utils/toast';
import { admin, ago, Btn, ErrorBox, Field, More, Pill, rpc, run, Spinner, useLoad } from './kit';

const LIMIT = 20000, SOFT = 12000;
const SLOT = { groq_key: 'Groq key 1 (main)', groq_key_2: 'Groq key 2', groq_key_3: 'Groq key 3', gemini_key: 'Gemini key 1', gemini_key_2: 'Gemini key 2' };
const EXAMPLE = `Write the way you would explain it to a student, for example:

Courses: DGCA ground classes, CPL flight training with partner flying schools, ATPL guidance.
Eligibility: 12th with Physics and Maths (Arts/Commerce can add them through NIOS). Age 17 for PPL, 18 for CPL.
Ground classes: Meteorology, Navigation, Air Regulations, Technical General. Classroom in Dwarka, online batches for other cities.
Counselling: free, one-to-one, by phone or at the office.

Leave fees out: our counsellor sends them in writing.`;

export default function Bot({ manage, brand = 'aviation' }) {
  const [d, reload, err] = useLoad(() => rpc('api_wa_bot', { p_brand: brand }), [brand]);
  const [add, setAdd] = useState(null);
  const saved = (d?.keys || []).filter((k) => k.saved).length;
  if (err && !d) return <div className="glass-card p-4"><ErrorBox error={err} onRetry={reload} /></div>;
  if (!d) return <div className="glass-card p-8 text-center"><Spinner /></div>;

  return (
    <div className="space-y-4">
      <section className="glass-card p-4 space-y-3">
        <div className="flex flex-wrap items-center gap-3">
          <span className="h-11 w-11 rounded-2xl inline-flex items-center justify-center text-white shrink-0" style={{ background: 'linear-gradient(160deg,#5AC8FA,#007AFF)' }}><Icon name="sparkles" size={22} /></span>
          <div className="min-w-[200px] flex-1">
            <h2 className="text-lg font-bold text-glass-primary">Bot</h2>
            <div className="text-sm text-glass-secondary">When a student asks something the flow does not cover, the AI answers from your Database. Not in the Database: a counsellor takes the chat.</div>
          </div>
          <div className="flex items-center gap-2">
            <span className="text-sm font-semibold">{d.ai_enabled ? 'AI replies on' : 'AI replies off'}</span>
            <Switch on={!!d.ai_enabled} label="AI replies" disabled={!manage}
              onChange={(v) => {
                if (v && !saved) { showToast('Add an AI key first (AI keys, below)', 'error'); return; }
                run(rpc('api_wa_smart_save', { p: { ai_enabled: v } }), v ? 'AI replies on' : 'AI replies off').then(reload);
              }} />
          </div>
        </div>
        <More title={`AI keys · ${saved ? `${saved} saved` : 'none yet'}`} defaultOpen={!saved}>
          <Keys keys={d.keys || []} manage={manage} reload={reload} />
        </More>
      </section>

      <div className="grid xl:grid-cols-2 gap-4 items-start">
        <Database d={d} brand={brand} manage={manage} reload={reload} />
        <TestChat brand={brand} manage={manage} onAdd={setAdd} />
      </div>

      <Unanswered brand={brand} manage={manage} count={d.unanswered} onAnswer={setAdd} />

      {add && <AddAnswer init={{ brand, ...add }} onClose={() => setAdd(null)} onSaved={() => { const after = add._after; setAdd(null); reload(); after?.(); }} />}
    </div>
  );
}

// ---------------------------------------------------------------- the Database box
function Database({ d, brand, manage, reload }) {
  const [text, setText] = useState(d.database || '');
  const [base, setBase] = useState(d.database || '');
  // Saved elsewhere (an answer added below): show it, unless you are in the middle of typing.
  useEffect(() => { if (text === base) { setText(d.database || ''); setBase(d.database || ''); } }, [d.database]);   // eslint-disable-line react-hooks/exhaustive-deps
  const dirty = text !== base;
  const n = text.length;
  const save = () => run(rpc('api_wa_bot_save', { p_brand: brand, p_text: text }), 'Saved. The bot uses it now.')
    .then((r) => { if (r) { setBase(text.trim()); setText(text.trim()); reload(); } });
  return (
    <section className="glass-card p-4 space-y-2">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h3 className="font-semibold text-glass-primary">Database</h3>
          <div className="text-xs text-glass-secondary">{d.saved_at ? `Saved ${ago(d.saved_at)}${d.saved_by ? ` by ${d.saved_by}` : ''}` : 'Not saved yet'} · only true, current facts</div>
        </div>
        {manage && <Btn disabled={!dirty || n > LIMIT} onClick={save}>{dirty ? 'Save' : 'Saved'}</Btn>}
      </div>
      <textarea className="glass-input w-full text-[14px] leading-relaxed min-h-[420px]" value={text} readOnly={!manage} maxLength={LIMIT}
        onChange={(e) => setText(e.target.value)} placeholder={EXAMPLE} aria-label="Database" />
      <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
        <span className={n > SOFT ? 'font-semibold' : 'text-glass-secondary'} style={n > SOFT ? { color: '#B25E00' } : undefined}>
          {n.toLocaleString('en-IN')} / {LIMIT.toLocaleString('en-IN')} characters{n > SOFT ? ' · long: on the free Groq plan, shorter is faster and lasts longer' : ''}
        </span>
        {dirty && <span className="font-semibold" style={{ color: '#B25E00' }}>Not saved yet</span>}
      </div>
    </section>
  );
}

// ---------------------------------------------------------------- test chat
const WHY = { no_key: 'No AI key saved: add one above', no_knowledge: 'The Database is empty',
  no_answer: 'Not in the Database: a counsellor takes this chat', error: 'AI keys busy or out of quota: a counsellor takes this chat' };

function TestChat({ brand, manage, onAdd }) {
  const [log, setLog] = useState([]);
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const box = useRef(null);
  useEffect(() => { if (box.current) box.current.scrollTop = box.current.scrollHeight; }, [log]);
  const ask = async (t) => {
    if (busy || !t.trim()) return;
    setBusy(true);
    setLog((l) => [...l, { who: 'you', body: t }]);
    try {
      const d = await admin('simulate', { brand, ask: true, text: t });
      const body = (d.out || []).map((o) => o.body || o.caption || '').filter(Boolean).join('\n\n') || '(no reply)';
      setLog((l) => [...l, { who: 'bot', body, q: t, ai: d.matched === 'ai', why: d.ai?.why || null, model: d.ai?.model || '', flow: !d.ai }]);
    } catch (e) { setLog((l) => [...l, { who: 'sys', body: e.message }]); }
    finally { setBusy(false); }
  };
  return (
    <section className="glass-card p-4 space-y-2 xl:sticky xl:top-20">
      <div className="flex items-center justify-between gap-2">
        <div><h3 className="font-semibold text-glass-primary">Test chat</h3><div className="text-xs text-glass-secondary">Ask like a student, in any language. Nothing is sent or charged.</div></div>
        {log.length > 0 && <button type="button" className="text-sm font-semibold" style={{ color: '#007AFF' }} onClick={() => setLog([])}>Clear</button>}
      </div>
      <div ref={box} className="rounded-2xl p-3 space-y-2 h-[420px] overflow-y-auto" style={{ background: 'rgba(118,118,128,0.07)' }}>
        {!log.length && <div className="text-sm text-glass-secondary p-2">Try “CPL ke liye kya qualification chahiye?”, “Do you have online classes?” or “Hostel milega?”.</div>}
        {log.map((m, i) => (m.who === 'sys' ? <div key={i} className="text-center text-xs font-semibold" style={{ color: '#C4291F' }}>{m.body}</div> : (
          <div key={i} className={`flex ${m.who === 'you' ? 'justify-start' : 'justify-end'}`}>
            <div className="max-w-[90%] space-y-1">
              <div className="rounded-2xl px-3 py-2 text-[14px] whitespace-pre-wrap shadow-sm" style={{ background: m.who === 'you' ? '#fff' : '#DCF8C6' }}>{m.body}</div>
              {m.who === 'bot' && (
                <div className="flex flex-wrap items-center justify-end gap-1.5">
                  {m.ai && <Pill tone="green" title={m.model}>From your Database</Pill>}
                  {!m.ai && m.why && <Pill tone="orange">{WHY[m.why] || 'Not answered'}</Pill>}
                  {m.flow && <Pill>Your flow or rules answered</Pill>}
                  {manage && !m.flow && <button type="button" className="text-xs font-semibold" style={{ color: '#007AFF' }}
                    onClick={() => onAdd({ question: m.q, answer: m.ai ? m.body : '' })}>{m.ai ? 'Improve this answer' : 'Add the right answer'}</button>}
                </div>
              )}
            </div>
          </div>
        )))}
        {busy && <div className="text-center"><Spinner /></div>}
      </div>
      <form className="flex gap-2" onSubmit={(e) => { e.preventDefault(); const t = text; setText(''); ask(t); }}>
        <input className="glass-input flex-1" placeholder="Type a question" value={text} onChange={(e) => setText(e.target.value)} aria-label="Question" />
        <button type="submit" className="glass-btn px-3" disabled={!text.trim() || busy} aria-label="Ask"><Icon name="send" size={16} /></button>
      </form>
    </section>
  );
}

// ---------------------------------------------------------------- questions it could not answer
function Unanswered({ brand, manage, count, onAnswer }) {
  const [list, reload, err] = useLoad(() => rpc('api_wa_unanswered', { p_brand: brand }), [brand, count]);
  if (!list?.length && !err) return null;
  return (
    <section className="glass-card p-4 space-y-2">
      <div><h3 className="font-semibold text-glass-primary">Questions the bot could not answer ({list?.length || 0})</h3>
        <div className="text-xs text-glass-secondary">From real chats, most asked first. Answer the top few each week and the bot gets better fast.</div></div>
      <ErrorBox error={err} onRetry={reload} />
      <ul className="space-y-1.5">
        {(list || []).map((u) => (
          <li key={u.id} className="rounded-xl p-3 flex flex-wrap items-center gap-2" style={{ background: 'rgba(255,255,255,0.6)' }}>
            <div className="min-w-[200px] flex-1">
              <div className="text-sm font-semibold text-glass-primary">“{u.question}”</div>
              <div className="text-xs text-glass-secondary">Asked {u.asked}× · last {ago(u.last_at)}</div>
            </div>
            {u.conversation_id && <Btn ghost onClick={() => navigate('whatsapp', 'inbox', { b: brand, c: u.conversation_id })}>Open chat</Btn>}
            {manage && <Btn onClick={() => onAnswer({ question: u.question, answer: '', unanswered_id: u.id, _after: reload })}>Answer</Btn>}
            {manage && <Btn ghost onClick={() => run(rpc('api_wa_unanswered_set', { p_id: u.id, p_state: 'ignored' }), 'Hidden').then(reload)}>Ignore</Btn>}
          </li>
        ))}
      </ul>
    </section>
  );
}

// ---------------------------------------------------------------- AI keys
function Keys({ keys, manage, reload }) {
  const [val, setVal] = useState({});
  return (
    <div className="space-y-2">
      <p className="text-xs text-glass-secondary">Tried in this order: each Groq key on the main model, then on a lighter Groq model, then Gemini. If all are busy, a counsellor takes the chat. Groq counts limits per Groq account, so a second key from the same account adds no capacity. Keys go straight to the Vault; only “saved” is ever shown.</p>
      <ul className="space-y-1.5">
        {keys.map((k) => (
          <li key={k.slot} className="rounded-xl p-2.5 flex flex-wrap items-center gap-2" style={{ background: 'rgba(255,255,255,0.6)' }}>
            <div className="w-36 shrink-0"><div className="text-sm font-semibold">{SLOT[k.slot] || k.slot}</div>{k.label && <div className="text-xs text-glass-secondary truncate">{k.label}</div>}</div>
            {k.saved ? <Pill tone="green">Saved</Pill> : <Pill>Empty</Pill>}
            {manage && <>
              <input type="password" autoComplete="off" className="glass-input flex-1 min-w-[160px] py-1.5 text-sm" placeholder={k.provider === 'groq' ? 'gsk_…' : 'AIza…'}
                value={val[k.slot] || ''} onChange={(e) => setVal({ ...val, [k.slot]: e.target.value })} aria-label={`${SLOT[k.slot]} value`} />
              <Btn ghost disabled={!(val[k.slot] || '').trim()} onClick={() => run(rpc('api_wa_ai_key_save', { p_slot: k.slot, p_value: val[k.slot], p_label: null }), 'Key saved')
                .then((r) => { if (r) { setVal({ ...val, [k.slot]: '' }); reload(); } })}>{k.saved ? 'Replace' : 'Save'}</Btn>
              {k.saved && <button type="button" aria-label={`Remove ${SLOT[k.slot]}`} className="h-9 w-9 inline-flex items-center justify-center rounded-full text-glass-secondary" onClick={async () => {
                if (await confirmDialog(`Remove ${SLOT[k.slot]}?`, { message: 'The bot stops using it at once.', danger: true })) run(rpc('api_wa_ai_key_remove', { p_slot: k.slot }), 'Removed').then(reload);
              }}><Icon name="trash" size={15} /></button>}
            </>}
          </li>
        ))}
      </ul>
      <p className="text-xs text-glass-secondary">Groq: console.groq.com → API Keys (free). Gemini: use a key with billing on; Google uses free-tier messages to improve its products.</p>
    </div>
  );
}

// ---------------------------------------------------------------- add an answer to the Database
// init: {brand, question, answer, unanswered_id?}
export function AddAnswer({ init, onClose, onSaved }) {
  const [q, setQ] = useState(init.question || '');
  const [a, setA] = useState(init.answer || '');
  const save = () => run(rpc('api_wa_bot_add', { p_brand: init.brand, p_question: q, p_answer: a, p_unanswered_id: init.unanswered_id ?? null }),
    'Added to the Database. The bot knows it now.').then((r) => { if (r) onSaved?.(); });
  return (
    <div className="fixed inset-0 glass-overlay flex items-center justify-center p-4 z-50 overflow-y-auto" {...modalProps(onClose, { guard: true })}>
      <div className="glass-strong max-w-lg w-full p-6 my-8 max-h-[90vh] overflow-y-auto animate-glass-in space-y-3" role="dialog" aria-modal="true" aria-label="Add to the Database">
        <div className="flex justify-between items-start gap-3">
          <div><h2 className="text-xl font-bold text-glass-primary">Add to the Database</h2>
            <div className="text-sm text-glass-secondary">It goes at the end of the Database. Only facts that are true today.</div></div>
          <button type="button" className="glass-btn-ghost p-2 shrink-0" aria-label="Close" onClick={onClose}><Icon name="close" size={16} /></button>
        </div>
        <Field label="What they asked"><input className="glass-input w-full" value={q} maxLength={300} onChange={(e) => setQ(e.target.value)} /></Field>
        <Field label="The right answer" hint="Plain facts. The bot words it warmly and in the student's language by itself.">
          <textarea rows={5} className="glass-input w-full" value={a} maxLength={4000} onChange={(e) => setA(e.target.value)} autoFocus />
        </Field>
        <div className="flex gap-2 pt-1">
          <Btn onClick={save} disabled={a.trim().length < 2}>Add</Btn>
          <Btn ghost onClick={onClose}>Cancel</Btn>
        </div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- saved replies (Inbox)
// A list to tap; "Save this text" keeps what is typed. Free to send inside the 24-hour window.
export function SavedReplies({ brand, text, onPick, onClose }) {
  const [list, reload, err] = useLoad(() => rpc('api_wa_saved_replies', { p_brand: brand || 'aviation' }), [brand]);
  const [title, setTitle] = useState('');
  return (
    <div className="rounded-2xl p-3 space-y-2" style={{ background: 'rgba(118,118,128,0.08)' }}>
      <div className="flex items-center justify-between"><span className="text-sm font-semibold">Saved replies</span>
        <button type="button" aria-label="Close saved replies" className="text-glass-secondary" onClick={onClose}><Icon name="close" size={15} /></button></div>
      <ErrorBox error={err} onRetry={reload} />
      {list && !list.length && <div className="text-xs text-glass-secondary">None yet. Type a message below, give it a name here and save it.</div>}
      <ul className="max-h-48 overflow-y-auto space-y-1">
        {(list || []).map((r) => (
          <li key={r.id} className="flex items-center gap-2">
            <button type="button" className="flex-1 min-w-0 text-left rounded-xl px-2.5 py-1.5 hover:bg-white/70" onClick={() => onPick(r.body)}>
              <div className="text-sm font-semibold truncate">{r.title}</div><div className="text-xs text-glass-secondary truncate">{r.body}</div>
            </button>
            <button type="button" aria-label={`Delete ${r.title}`} className="text-glass-secondary p-1" onClick={async () => {
              if (await confirmDialog(`Delete "${r.title}"?`)) run(rpc('api_wa_saved_reply_delete', { p_id: r.id }), 'Deleted').then(reload);
            }}><Icon name="trash" size={14} /></button>
          </li>
        ))}
      </ul>
      {text.trim() && (
        <div className="flex gap-2">
          <input className="glass-input flex-1 py-1.5 text-sm" placeholder="Name for what you typed" value={title} maxLength={60} onChange={(e) => setTitle(e.target.value)} />
          <Btn ghost disabled={!title.trim()} onClick={() => run(rpc('api_wa_saved_reply_save', { p: { brand: brand || 'aviation', title, body: text } }), 'Saved').then(() => { setTitle(''); reload(); })}>Save this text</Btn>
        </div>
      )}
    </div>
  );
}
