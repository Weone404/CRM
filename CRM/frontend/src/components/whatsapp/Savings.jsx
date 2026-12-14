// WhatsApp > Settings > Save money (migration 168): free nudge before the 24-hour window closes, invite-first by email,
// the "Chat on WhatsApp" link for websites, and AI answers from your approved knowledge. Keys go straight to the Vault.
import { useEffect, useState } from 'react';
import Icon from '../icons';
import { Switch } from '../ui/AppleControls';
import { confirmDialog } from '../ui/dialogs';
import { showToast } from '../../utils/toast';
import { Btn, CopyRow, Empty, ErrorBox, Field, More, rpc, run, Spinner, useLoad } from './kit';

export default function Savings() {
  const [s, reload, err] = useLoad(() => rpc('api_wa_smart'), []);
  const [f, setF] = useState(null);
  useEffect(() => { if (s) setF({ nudge_after_hours: s.nudge_after_hours, nudge_text: s.nudge_text, invite_wait_hours: s.invite_wait_hours,
    chat_text: s.chat_text, host: s.invite_mailbox?.host || '', username: s.invite_mailbox?.username || '', from_name: s.invite_mailbox?.from_name || 'We One Aviation',
    invite_password: '', groq_key: '', gemini_key: '' }); }, [s]);
  if (err && !s) return <ErrorBox error={err} onRetry={reload} />;
  if (!s || !f) return <div className="glass-card p-6 text-center"><Spinner /></div>;
  const save = (p, msg = 'Saved') => run(rpc('api_wa_smart_save', { p }), msg).then(reload);
  const link = s.number ? `https://wa.me/${s.number}?text=${encodeURIComponent(f.chat_text)}` : '';
  const providers = s.ai_providers || [];

  return (
    <section className="glass-card p-4 space-y-4" data-testid="wa-savings">
      <div>
        <h2 className="font-semibold text-glass-primary">Save money</h2>
        <p className="text-xs text-glass-secondary">Replies within 24 hours of the student's last message are free (1,000 a month). These keep most chats inside that free window.</p>
      </div>

      <Block title="Free nudge before the 24 hours run out" hint="If a student goes quiet after the bot answered, one gentle normal message is sent (free) instead of a paid follow-up later."
        on={s.nudge_enabled} onToggle={(v) => save({ nudge_enabled: v }, v ? 'Free nudge on' : 'Free nudge off')}>
        <div className="grid sm:grid-cols-4 gap-3">
          <Field label="Send after (hours)" hint="1–23, after their last message">
            <input type="number" min="1" max="23" className="glass-input w-full" value={f.nudge_after_hours} onChange={(e) => setF({ ...f, nudge_after_hours: e.target.value })} />
          </Field>
          <div className="sm:col-span-3"><Field label="Message" hint="{{name}} = first name">
            <textarea rows={2} className="glass-input w-full" value={f.nudge_text} onChange={(e) => setF({ ...f, nudge_text: e.target.value })} />
          </Field></div>
        </div>
        <Btn ghost onClick={() => save({ nudge_after_hours: Number(f.nudge_after_hours), nudge_text: f.nudge_text })}>Save nudge</Btn>
      </Block>

      <Block title="Invite first (free), paid welcome only if needed" hint="New leads with an email get a free invite with your WhatsApp link. If they have not written within the wait, the paid welcome goes as usual."
        on={s.invite_first} onToggle={async (v) => {
          if (v && !(s.invite_mailbox?.host && s.invite_password_saved)) { showToast('Fill in the sending mailbox below and save it first', 'error'); return; }
          await save({ invite_first: v }, v ? 'Invite first on' : 'Invite first off');
        }}>
        <div className="grid sm:grid-cols-4 gap-3">
          <Field label="Wait before the paid welcome (hours)"><input type="number" min="1" max="48" className="glass-input w-full" value={f.invite_wait_hours} onChange={(e) => setF({ ...f, invite_wait_hours: e.target.value })} /></Field>
          <Field label="Mail server (SSL, port 465)"><input className="glass-input w-full" value={f.host} onChange={(e) => setF({ ...f, host: e.target.value })} placeholder="mail.weoneaviation.in" /></Field>
          <Field label="Email address"><input className="glass-input w-full" value={f.username} onChange={(e) => setF({ ...f, username: e.target.value })} placeholder="admissions@…" /></Field>
          <Field label="Password" hint={s.invite_password_saved ? 'Saved in the Vault' : 'Stored in the Vault'}>
            <input type="password" autoComplete="off" className="glass-input w-full" value={f.invite_password} onChange={(e) => setF({ ...f, invite_password: e.target.value })} placeholder={s.invite_password_saved ? '••••••••' : ''} />
          </Field>
        </div>
        <Btn ghost onClick={() => save({ invite_wait_hours: Number(f.invite_wait_hours), invite_password: f.invite_password,
          invite_mailbox: { host: f.host.trim(), username: f.username.trim(), from_name: f.from_name.trim() } }).then(() => setF((x) => ({ ...x, invite_password: '' })))}>Save mailbox</Btn>
      </Block>

      <div className="space-y-2">
        <div className="font-semibold">"Chat on WhatsApp" link</div>
        <p className="text-xs text-glass-secondary">Put it on your websites, the form's thank-you page, brochures and Instagram bio. The student writes first, so every reply is free.</p>
        <Field label="Message the student sends"><input className="glass-input w-full" value={f.chat_text} onChange={(e) => setF({ ...f, chat_text: e.target.value })} onBlur={() => f.chat_text !== s.chat_text && save({ chat_text: f.chat_text })} /></Field>
        {link ? <CopyRow label="Link" value={link} /> : <div className="text-sm text-glass-secondary">Connect the We One Aviation number in Accounts to get the link.</div>}
      </div>

      <Block title="AI answers from your knowledge" hint="When the bot does not understand, AI answers only from the facts below, in the student's language. Fees and anything not written below go to a counsellor."
        on={s.ai_enabled} onToggle={(v) => save({ ai_enabled: v }, v ? 'AI answers on' : 'AI answers off')}>
        <div className="grid sm:grid-cols-2 gap-3">
          <Field label="Groq API key (used first)" hint={s.groq_saved ? 'Saved in the Vault. Paste a new one to replace it.' : 'console.groq.com > API Keys'}>
            <input type="password" autoComplete="off" className="glass-input w-full" value={f.groq_key} onChange={(e) => setF({ ...f, groq_key: e.target.value })} placeholder={s.groq_saved ? '••••••••' : 'gsk_…'} />
          </Field>
          <Field label="Gemini API key (backup, optional)" hint="Only with a paid (billing on) key: Google uses free-tier messages to improve its products.">
            <input type="password" autoComplete="off" className="glass-input w-full" value={f.gemini_key} onChange={(e) => setF({ ...f, gemini_key: e.target.value })} placeholder={s.gemini_saved ? '••••••••' : 'AIza…'} />
          </Field>
        </div>
        <div className="flex flex-wrap items-center gap-3">
          <label className="inline-flex items-center gap-2 text-sm"><input type="checkbox" checked={providers.includes('gemini')}
            onChange={(e) => save({ ai_providers: e.target.checked ? ['groq', 'gemini'] : ['groq'] })} />Use Gemini when Groq is busy</label>
          <Btn ghost onClick={() => save({ groq_key: f.groq_key, gemini_key: f.gemini_key }, 'Keys saved').then(() => setF((x) => ({ ...x, groq_key: '', gemini_key: '' })))}
            disabled={!f.groq_key && !f.gemini_key}>Save keys</Btn>
        </div>
        <p className="text-xs text-glass-secondary">Add the facts the AI may use in each profile's <b>Flow &amp; AI</b> page.</p>
      </Block>
    </section>
  );
}

function Block({ title, hint, on, onToggle, children }) {
  return (
    <div className="rounded-xl p-3 space-y-3" style={{ background: 'rgba(118,118,128,0.06)' }}>
      <div className="flex items-start gap-3">
        <div className="min-w-0 flex-1"><div className="font-semibold">{title}</div><div className="text-xs text-glass-secondary">{hint}</div></div>
        <Switch on={!!on} label={title} onChange={onToggle} />
      </div>
      {children}
    </div>
  );
}

// What the AI may say for one profile. Short, factual notes; one topic each.
export function Knowledge({ brand = 'aviation', can = true }) {
  const [d, reload, err] = useLoad(() => rpc('api_wa_knowledge'), []);
  const [edit, setEdit] = useState(null);
  const items = (d?.items || []).filter((k) => k.brand === brand);
  const save = () => run(rpc('api_wa_knowledge_save', { p: { ...edit, brand } }), 'Saved').then((r) => { if (r) { setEdit(null); reload(); } });
  return (
    <More title={`What the AI may say (${items.filter((k) => k.active).length} topics)`} defaultOpen={!items.length}>
      <ErrorBox error={err} onRetry={reload} />
      {!items.length && !edit && <Empty icon="list" title="No topics yet">Add short facts: courses, eligibility, duration, process, location, timings. Leave out fees: those go to a counsellor.</Empty>}
      <ul className="space-y-2">
        {items.map((k) => (
          <li key={k.id} className="rounded-lg p-2 flex items-start gap-2" style={{ background: 'rgba(255,255,255,0.6)', opacity: k.active ? 1 : 0.5 }}>
            <div className="min-w-0 flex-1"><div className="font-semibold text-sm">{k.title}</div><div className="text-xs text-glass-secondary line-clamp-2">{k.content}</div></div>
            {can && <button type="button" className="text-sm font-semibold" style={{ color: '#007AFF' }} onClick={() => setEdit({ id: k.id, title: k.title, content: k.content, active: k.active })}>Edit</button>}
            {can && <button type="button" aria-label="Delete" className="text-glass-secondary" onClick={async () => {
              if (await confirmDialog(`Delete "${k.title}"?`, { message: 'The AI stops using it at once.' })) run(rpc('api_wa_knowledge_delete', { p_id: k.id }), 'Deleted').then(reload);
            }}><Icon name="trash" size={15} /></button>}
          </li>
        ))}
      </ul>
      {edit ? (
        <div className="space-y-2 mt-2">
          <Field label="Topic"><input className="glass-input w-full" value={edit.title} onChange={(e) => setEdit({ ...edit, title: e.target.value })} placeholder="CPL eligibility" /></Field>
          <Field label="Facts" hint="Only what is true and current. Up to 4,000 characters.">
            <textarea rows={4} className="glass-input w-full" value={edit.content} onChange={(e) => setEdit({ ...edit, content: e.target.value })} />
          </Field>
          <label className="inline-flex items-center gap-2 text-sm"><input type="checkbox" checked={edit.active !== false} onChange={(e) => setEdit({ ...edit, active: e.target.checked })} />In use</label>
          <div className="flex gap-2"><Btn onClick={save} disabled={!edit.title?.trim() || !edit.content?.trim()}>Save topic</Btn><Btn ghost onClick={() => setEdit(null)}>Cancel</Btn></div>
        </div>
      ) : can && <Btn ghost className="mt-2" onClick={() => setEdit({ title: '', content: '', active: true })}><Icon name="plus" size={14} />Add topic</Btn>}
    </More>
  );
}
