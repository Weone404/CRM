// WhatsApp > Bot (migration 171): what the bot may answer, a test chat, and the questions it could not answer.
//   Answers: question -> answer pairs, grouped by category. Drafts (from the website or a teammate) wait for Approve;
//     only approved answers reach students. Each shows how often the bot used it.
//   Test chat: type as a student (any language); you see the exact reply, which answers it came from, or "not answered".
//     Nothing is sent. "Fix this reply" / "Teach the bot" saves the right answer at once.
//   Unanswered: real students' questions the bot could not answer, most asked first. Answer one and the bot knows it.
// Teaching from a real chat: the Inbox's "Teach bot" on a team reply (TeachSheet below).
import { useEffect, useMemo, useRef, useState } from 'react';
import Icon from '../icons';
import { modalProps } from '../ui/overlay';
import { confirmDialog } from '../ui/dialogs';
import { navigate } from '../../utils/route';
import { admin, ago, Btn, Empty, ErrorBox, Field, Pill, rpc, run, Spinner, useLoad } from './kit';

export const CATEGORIES = ['Courses', 'Fees', 'Eligibility', 'DGCA exams', 'Medical', 'Location & timings', 'Admissions', 'General'];
const TABS = [['answers', 'Answers'], ['test', 'Test chat'], ['unanswered', 'Unanswered']];

export default function Bot({ manage, brand = 'aviation' }) {
  const [d, reload, err] = useLoad(() => rpc('api_wa_knowledge', { p_brand: brand }), [brand]);
  const [tab, setTab] = useState('answers');
  const [teach, setTeach] = useState(null);
  const items = d?.items || [];
  const drafts = items.filter((k) => k.status === 'draft');
  const ready = items.filter((k) => k.status === 'approved' && k.active);
  const keyOk = d?.keys?.groq || d?.keys?.gemini;
  const open = (init) => setTeach({ brand, category: 'General', status: 'approved', questions: [], ...init });

  return (
    <div className="space-y-4">
      <section className="glass-card p-4 space-y-3">
        <div className="flex flex-wrap items-center gap-3">
          <span className="h-11 w-11 rounded-2xl inline-flex items-center justify-center text-white shrink-0" style={{ background: 'linear-gradient(160deg,#5AC8FA,#007AFF)' }}><Icon name="sparkles" size={22} /></span>
          <div className="min-w-0 flex-1">
            <h2 className="text-lg font-bold text-glass-primary">Bot answers</h2>
            <div className="text-sm text-glass-secondary">The bot answers only from approved answers. Anything else goes to your team.</div>
          </div>
          {manage && <Btn onClick={() => open({})}><Icon name="plus" size={15} />Add answer</Btn>}
        </div>
        <div className="flex flex-wrap gap-1.5">
          <Pill tone={d?.ai_enabled ? 'green' : 'gray'}>{d?.ai_enabled ? 'AI replies on' : 'AI replies off'}</Pill>
          <Pill tone={keyOk ? 'green' : 'red'}>{keyOk ? 'AI key saved' : 'AI key missing'}</Pill>
          <Pill tone="blue">{ready.length} approved</Pill>
          {drafts.length > 0 && <Pill tone="orange">{drafts.length} waiting for approval</Pill>}
          {d?.unanswered > 0 && <Pill tone="red">{d.unanswered} unanswered</Pill>}
        </div>
        {d && (!keyOk || !d.ai_enabled) && (
          <div className="rounded-xl p-3 text-sm flex flex-wrap items-center gap-2" style={{ background: 'rgba(0,122,255,0.07)' }}>
            <Icon name="alert" size={16} />
            <span className="flex-1 min-w-[200px]">{!keyOk ? 'Add a free Groq key once (console.groq.com > API Keys), then switch AI replies on.' : 'AI replies are off: students get the flow and your team only. The test chat still works.'}</span>
            {manage && <Btn ghost onClick={() => navigate('whatsapp', 'settings', { b: brand })}>Open Settings</Btn>}
          </div>
        )}
        <ErrorBox error={err} onRetry={reload} />
      </section>

      <div className="flex gap-1.5 overflow-x-auto no-scrollbar" role="tablist">
        {TABS.map(([id, label]) => (
          <button key={id} type="button" role="tab" aria-selected={tab === id} onClick={() => setTab(id)}
            className="px-4 py-2 rounded-full text-sm font-semibold whitespace-nowrap"
            style={tab === id ? { background: '#007AFF', color: '#fff' } : { background: 'rgba(118,118,128,0.12)', color: '#3C3C43' }}>
            {label}{id === 'unanswered' && d?.unanswered ? ` (${d.unanswered})` : id === 'answers' && drafts.length ? ` (${drafts.length} new)` : ''}
          </button>
        ))}
      </div>

      {tab === 'answers' && <Answers items={items} loading={!d} manage={manage} reload={reload} onEdit={open} />}
      {tab === 'test' && <TestChat brand={brand} manage={manage} hasDrafts={drafts.length > 0} onTeach={open} />}
      {tab === 'unanswered' && <Unanswered brand={brand} manage={manage} onAnswer={open} reloadTop={reload} />}

      {teach && <TeachSheet init={teach} onClose={() => setTeach(null)} onSaved={() => { setTeach(null); reload(); }} />}
    </div>
  );
}

// ---------------------------------------------------------------- answers
function Answers({ items, loading, manage, reload, onEdit }) {
  const [q, setQ] = useState('');
  const [cat, setCat] = useState('');
  const cats = useMemo(() => [...new Set(items.map((k) => k.category))].sort(), [items]);
  const s = q.trim().toLowerCase();
  const shown = items.filter((k) => (!cat || k.category === cat)
    && (!s || `${k.title} ${k.content} ${(k.questions || []).join(' ')}`.toLowerCase().includes(s)));
  const drafts = items.filter((k) => k.status === 'draft');
  const groups = useMemo(() => {
    const m = new Map();
    for (const k of shown) { if (!m.has(k.category)) m.set(k.category, []); m.get(k.category).push(k); }
    return [...m.entries()].sort((a, b) => a[0].localeCompare(b[0]));
  }, [shown]);

  if (loading) return <div className="glass-card p-8 text-center"><Spinner /></div>;
  return (
    <section className="glass-card p-4 space-y-3">
      {drafts.length > 0 && manage && (
        <div className="rounded-xl p-3 flex flex-wrap items-center gap-2" style={{ background: 'rgba(255,149,0,0.10)' }}>
          <span className="text-sm flex-1 min-w-[200px]"><b>{drafts.length} new answer{drafts.length > 1 ? 's' : ''}</b> waiting. Read each one; the bot uses them only after you approve.</span>
          <Btn tone="#FF9500" onClick={async () => {
            if (await confirmDialog(`Approve all ${drafts.length}?`, { message: 'Only if you have read them: the bot will start using them at once.', confirmText: 'Approve all' })) {
              await run(rpc('api_wa_knowledge_approve', { p_ids: drafts.map((k) => k.id) }), 'Approved'); reload();
            }
          }}>Approve all</Btn>
        </div>
      )}
      <div className="flex flex-col sm:flex-row gap-2">
        <div className="relative flex-1">
          <span className="absolute left-3 top-1/2 -translate-y-1/2 text-glass-secondary"><Icon name="search" size={16} /></span>
          <input className="glass-input w-full pl-9" placeholder="Search answers" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search answers" />
        </div>
        <select className="glass-input sm:w-56" value={cat} onChange={(e) => setCat(e.target.value)} aria-label="Category">
          <option value="">All categories</option>
          {cats.map((c) => <option key={c} value={c}>{c}</option>)}
        </select>
      </div>
      {!items.length && <Empty icon="sparkles" title="No answers yet">Add what students ask most: courses, eligibility, duration, medical, location, timings. Or use the test chat: ask a question and teach the right answer.</Empty>}
      {items.length > 0 && !shown.length && <Empty icon="search" title="Nothing matches">Try other words.</Empty>}
      {groups.map(([g, list]) => (
        <div key={g} className="space-y-1.5">
          <div className="text-xs font-bold uppercase tracking-wide text-glass-secondary pt-1">{g} · {list.length}</div>
          <ul className="space-y-1.5">
            {list.map((k) => (
              <li key={k.id} className="rounded-xl p-3 flex items-start gap-3" style={{ background: k.status === 'draft' ? 'rgba(255,149,0,0.07)' : 'rgba(255,255,255,0.6)', opacity: k.active ? 1 : 0.55 }}>
                <div className="min-w-0 flex-1">
                  <div className="font-semibold text-sm text-glass-primary">{k.title}</div>
                  <div className="text-sm text-glass-secondary whitespace-pre-wrap line-clamp-3">{k.content}</div>
                  <div className="flex flex-wrap gap-1 mt-1.5">
                    {k.status === 'draft' && <Pill tone="orange">Waiting for approval</Pill>}
                    {!k.active && <Pill>Not in use</Pill>}
                    {k.source === 'website' && <Pill tone="purple">From website</Pill>}
                    {k.source === 'inbox' && <Pill tone="blue">Taught from a chat</Pill>}
                    {(k.questions || []).length > 0 && <Pill>{k.questions.length} other way{k.questions.length > 1 ? 's' : ''} to ask</Pill>}
                    {k.used_count > 0 && <Pill tone="green">Used {k.used_count}× · {ago(k.last_used_at)}</Pill>}
                  </div>
                </div>
                {manage && (
                  <div className="flex flex-col sm:flex-row gap-1.5 shrink-0">
                    {k.status === 'draft' && <Btn tone="#34C759" onClick={() => run(rpc('api_wa_knowledge_approve', { p_ids: [k.id] }), 'Approved').then(reload)}>Approve</Btn>}
                    <Btn ghost onClick={() => onEdit({ ...k })}>Edit</Btn>
                    <button type="button" aria-label={`Delete ${k.title}`} className="h-9 w-9 inline-flex items-center justify-center rounded-full text-glass-secondary" onClick={async () => {
                      if (await confirmDialog(`Delete "${k.title}"?`, { message: 'The bot stops using it at once.', danger: true })) run(rpc('api_wa_knowledge_delete', { p_id: k.id }), 'Deleted').then(reload);
                    }}><Icon name="trash" size={15} /></button>
                  </div>
                )}
              </li>
            ))}
          </ul>
        </div>
      ))}
    </section>
  );
}

// ---------------------------------------------------------------- test chat
function TestChat({ brand, manage, hasDrafts, onTeach }) {
  const [log, setLog] = useState([]);
    const [text, setText] = useState('');
  const [drafts, setDrafts] = useState(false);
  const [busy, setBusy] = useState(false);
  const box = useRef(null);
  useEffect(() => { if (box.current) box.current.scrollTop = box.current.scrollHeight; }, [log]);
  const ask = async (t) => {
    if (busy || !t.trim()) return;
    setBusy(true);
    setLog((l) => [...l, { who: 'you', body: t }]);
    try {
      const d = await admin('simulate', { brand, ask: true, text: t, drafts });
      const replies = (d.out || []).map((o) => o.body || o.caption || '').filter(Boolean);
      setLog((l) => [...l, { who: 'bot', body: replies.join('\n\n') || '(no reply)', q: t, ai: d.ai || null, matched: d.matched }]);
    } catch (e) { setLog((l) => [...l, { who: 'sys', body: e.message }]); }
    finally { setBusy(false); }
  };
  const why = { no_key: 'No AI key saved yet, so only the flow answered. Add the Groq key in Settings.', no_knowledge: 'No approved answers yet.',
    no_answer: 'Not in your answers, so a counsellor would take this chat.', error: 'The AI service did not answer (limit or network). A counsellor would take this chat.' };

  return (
    <section className="glass-card p-4 space-y-2 max-w-3xl">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div><h3 className="font-semibold text-glass-primary">Ask like a student</h3><div className="text-xs text-glass-secondary">English, Hindi or Hinglish. Nothing is sent to WhatsApp and nothing is charged.</div></div>
        <div className="flex items-center gap-3">
          {hasDrafts && <label className="inline-flex items-center gap-1.5 text-xs font-semibold"><input type="checkbox" checked={drafts} onChange={(e) => setDrafts(e.target.checked)} />Include drafts</label>}
          <button type="button" className="text-sm font-semibold" style={{ color: '#007AFF' }} onClick={() => setLog([])}>Clear</button>
        </div>
      </div>
      <div ref={box} className="rounded-2xl p-3 space-y-2 h-[52vh] min-h-[300px] overflow-y-auto" style={{ background: 'rgba(118,118,128,0.07)' }}>
        {!log.length && <div className="text-sm text-glass-secondary p-2">Try “CPL ke liye kya qualification chahiye?”, “Do you have hostel?” or “What is the duration of the course?”.</div>}
        {log.map((m, i) => (m.who === 'sys' ? <div key={i} className="text-center text-xs font-semibold" style={{ color: '#C4291F' }}>{m.body}</div> : (
          <div key={i} className={`flex ${m.who === 'you' ? 'justify-start' : 'justify-end'}`}>
            <div className="max-w-[88%] space-y-1">
              <div className="rounded-2xl px-3 py-2 text-[14px] whitespace-pre-wrap shadow-sm" style={{ background: m.who === 'you' ? '#fff' : '#DCF8C6' }}>{m.body}</div>
              {m.who === 'bot' && (
                <div className="flex flex-wrap items-center justify-end gap-1">
                  {m.matched === 'ai' && (m.ai?.used || []).map((k) => <Pill key={k.id} tone="green">From: {k.title}</Pill>)}
                  {m.matched === 'ai' && !(m.ai?.used || []).length && <Pill tone="green">AI answer</Pill>}
                  {m.matched !== 'ai' && m.ai?.why && <Pill tone="orange">{why[m.ai.why] || 'Not answered'}</Pill>}
                  {m.matched !== 'ai' && !m.ai && <Pill>From the flow</Pill>}
                  {manage && m.matched === 'ai' && <button type="button" className="text-xs font-semibold" style={{ color: '#007AFF' }} onClick={() => onTeach({ title: m.q, content: m.body, source: 'test' })}>Fix this reply</button>}
                  {manage && m.matched !== 'ai' && m.ai && <Btn onClick={() => onTeach({ title: m.q, content: '', source: 'test' })}>Teach the bot</Btn>}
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

// ---------------------------------------------------------------- unanswered
function Unanswered({ brand, manage, onAnswer, reloadTop }) {
  const [list, reload, err] = useLoad(() => rpc('api_wa_unanswered', { p_brand: brand }), [brand]);
  const again = () => { reload(); reloadTop(); };
  return (
    <section className="glass-card p-4 space-y-2">
      <div className="text-sm text-glass-secondary">Real questions the bot could not answer, most asked first. Answer the top few each week and the bot gets better fast.</div>
      <ErrorBox error={err} onRetry={reload} />
      {!list && !err && <div className="p-6 text-center"><Spinner /></div>}
      {list && !list.length && <Empty icon="checkCircle" title="Nothing waiting">Every question so far had an answer.</Empty>}
      <ul className="space-y-1.5">
        {(list || []).map((u) => (
          <li key={u.id} className="rounded-xl p-3 flex flex-wrap items-center gap-2" style={{ background: 'rgba(255,255,255,0.6)' }}>
            <div className="min-w-[200px] flex-1">
              <div className="text-sm font-semibold text-glass-primary">“{u.question}”</div>
              <div className="text-xs text-glass-secondary">Asked {u.asked}× · last {ago(u.last_at)}</div>
            </div>
            {u.conversation_id && <Btn ghost onClick={() => navigate('whatsapp', 'inbox', { b: brand, c: u.conversation_id })}>Open chat</Btn>}
            {manage && <Btn onClick={() => onAnswer({ title: u.question, content: '', source: 'inbox', unanswered_id: u.id, _after: again })}>Answer</Btn>}
            {manage && <Btn ghost onClick={() => run(rpc('api_wa_unanswered_set', { p_id: u.id, p_state: 'ignored' }), 'Hidden').then(again)}>Ignore</Btn>}
          </li>
        ))}
      </ul>
    </section>
  );
}

// ---------------------------------------------------------------- the teach / edit window
// init: {id?, brand, title (the question), content (the answer), category, questions[], status, source, unanswered_id?}
export function TeachSheet({ init, onClose, onSaved }) {
  const [f, setF] = useState({ ...init, other: (init.questions || []).join('\n') });
  const set = (k, v) => setF((x) => ({ ...x, [k]: v }));
  const custom = f.category && !CATEGORIES.includes(f.category);
  const save = async () => {
    const p = { id: f.id, brand: f.brand, title: f.title, content: f.content, category: f.category || 'General',
      status: f.status === 'draft' ? 'draft' : 'approved', source: f.source || 'team', active: f.active !== false,
      questions: String(f.other || '').split('\n').map((x) => x.trim()).filter(Boolean), unanswered_id: f.unanswered_id };
    const r = await run(rpc('api_wa_knowledge_save', { p }), p.status === 'approved' ? 'Saved. The bot knows this now.' : 'Saved as a draft');
    if (r !== undefined && r !== null) { init._after?.(); onSaved?.(); }
  };
  return (
    <div className="fixed inset-0 glass-overlay flex items-center justify-center p-4 z-50 overflow-y-auto" {...modalProps(onClose, { guard: true })}>
      <div className="glass-strong max-w-lg w-full p-6 my-8 max-h-[90vh] overflow-y-auto animate-glass-in space-y-3" role="dialog" aria-modal="true" aria-label="Bot answer">
        <div className="flex justify-between items-start gap-3">
          <div><h2 className="text-xl font-bold text-glass-primary">{f.id ? 'Edit answer' : 'Teach the bot'}</h2>
            <div className="text-sm text-glass-secondary">Write it as you would reply on WhatsApp. Only facts that are true today.</div></div>
          <button type="button" className="glass-btn-ghost p-2 shrink-0" aria-label="Close" onClick={onClose}><Icon name="close" size={16} /></button>
        </div>
        <Field label="Question students ask"><input className="glass-input w-full" value={f.title || ''} maxLength={120} onChange={(e) => set('title', e.target.value)} placeholder="What is the eligibility for CPL?" /></Field>
        <Field label="Answer" hint="1 to 3 short sentences work best. The bot replies in the student's language by itself.">
          <textarea rows={5} className="glass-input w-full" value={f.content || ''} maxLength={4000} onChange={(e) => set('content', e.target.value)} autoFocus={!!f.title} />
        </Field>
        <Field label="Other ways they ask it (optional, one per line)">
          <textarea rows={2} className="glass-input w-full" value={f.other || ''} onChange={(e) => set('other', e.target.value)} placeholder={'CPL ke liye kya chahiye\nwho can become a pilot'} />
        </Field>
        <Field label="Category">
          <select className="glass-input w-full" value={custom ? '__other' : (f.category || 'General')} onChange={(e) => set('category', e.target.value === '__other' ? '' : e.target.value)}>
            {CATEGORIES.map((c) => <option key={c} value={c}>{c}</option>)}
            <option value="__other">Other…</option>
          </select>
        </Field>
        {(custom || f.category === '') && <input className="glass-input w-full" placeholder="Category name" maxLength={40} value={f.category || ''} onChange={(e) => set('category', e.target.value)} />}
        <label className="flex items-start gap-2 text-sm"><input type="checkbox" className="mt-1" checked={f.status !== 'draft'} onChange={(e) => set('status', e.target.checked ? 'approved' : 'draft')} />
          <span><b>Approved</b>: the bot can use it with students now. Untick to keep it as a draft.</span></label>
        <div className="flex gap-2 pt-1">
          <Btn onClick={save} disabled={!String(f.title || '').trim() || String(f.title).trim().length < 2 || !String(f.content || '').trim() || String(f.content).trim().length < 2}>Save answer</Btn>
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
