-- 167: We One Aviation WhatsApp templates v2 (utility, warmer wording) and 3 follow-ups at 1, 3 and 7 days.
--   New templates are added as drafts; Setup > "Submit starter templates" (or Accounts) sends them to Meta.
--   {{1}} = first name, {{2}} = enquiry reference (WOA-xxxxxx, filled by wa_run.ts from the chat id).
--   Enquiries are never closed: after the 3rd follow-up the bot stops and the lead stays open for the counsellor.
--   Book My Charter is unchanged (it gets its own number and templates later).
-- Run after 150 and 166. Re-runnable. Undo: 167_wa_templates_v2_down.sql.

INSERT INTO public.wa_template (name, language, category, purpose, brand, body, footer, buttons) VALUES
  ('weone_welcome_v2', 'en', 'UTILITY', 'aviation', 'aviation',
   'Hi {{1}}, thank you for reaching out to We One Aviation. Your pilot training enquiry is safely with us. So we can guide you personally, who are we speaking with?',
   'We One Aviation', '["I''m a student", "I''m a parent"]'),
  ('weone_justdial_ack_v2', 'en', 'UTILITY', 'justdial', 'aviation',
   'Hi {{1}}, thank you for contacting We One Aviation through JustDial. Your enquiry is registered, and we are here to help. How would you prefer to continue?',
   'We One Aviation', '["Chat here", "Call me"]'),
  ('weone_followup_a', 'en', 'UTILITY', 'followup_1', 'aviation',
   'Hi {{1}}, your enquiry (Ref {{2}}) is still open with us. Whenever you are ready, just reply here and we will pick up right where you left off.',
   'We One Aviation', '["Continue here", "Call me"]'),
  ('weone_followup_b', 'en', 'UTILITY', 'followup_2', 'aviation',
   'Hi {{1}}, just checking in on your enquiry (Ref {{2}}). If you have any questions, even small ones, our team is happy to help at your pace.',
   'We One Aviation', '["I have a question", "Call me"]'),
  ('weone_followup_c', 'en', 'UTILITY', 'followup_3', 'aviation',
   'Hi {{1}}, your enquiry (Ref {{2}}) stays open with We One Aviation. No rush. Reply here anytime and we will be glad to assist.',
   'We One Aviation', '["Continue here", "Call me"]')
ON CONFLICT (name, language) DO NOTHING;

-- Which template each message uses (charter keys untouched), and the follow-up timing: 1, 3 and 7 days after the welcome.
UPDATE public.wa_settings SET
  templates = templates || '{"aviation": "weone_welcome_v2", "justdial": "weone_justdial_ack_v2", "followup_1": "weone_followup_a", "followup_2": "weone_followup_b", "followup_3": "weone_followup_c"}',
  followup_hours = '{24,72,168}', max_followups = 3, updated_at = now()
WHERE id;

-- Replies to the new buttons ("Call me" already goes to a counsellor through the existing "call me" rule).
INSERT INTO public.wa_reply_rule (brand, step_key, match_type, patterns, priority, action, goto_key, reply_text, seed_key) VALUES
  ('aviation', NULL, 'button', '{"chat here","continue here"}', 35, 'goto', 'welcome', NULL, 'v2_continue'),
  ('aviation', NULL, 'button', '{"i have a question"}', 35, 'handoff', NULL,
   'Of course. Please type your question here, and our team will reply shortly.', 'v2_question')
ON CONFLICT (seed_key) DO NOTHING;
