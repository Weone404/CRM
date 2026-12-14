-- Undo 167: back to the 150 templates and 2 follow-ups at 1 and 3 days. The v2 templates stay in the list (unused).
UPDATE public.wa_settings SET
  templates = (templates - 'followup_3') || '{"aviation": "weone_welcome", "justdial": "weone_justdial_ack", "followup_1": "weone_followup_1", "followup_2": "weone_followup_2"}',
  followup_hours = '{24,72}', max_followups = 2, updated_at = now()
WHERE id;
DELETE FROM public.wa_reply_rule WHERE seed_key IN ('v2_continue', 'v2_question');
