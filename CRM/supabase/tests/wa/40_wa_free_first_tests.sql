-- Spend bar, free nudge, invite first, AI knowledge (migration 168). Run by run.sh after the v2 tests.
\set QUIET on
SET client_min_messages = warning;
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', name; END IF; RAISE NOTICE 'PASS %', name; END $$;
CREATE OR REPLACE FUNCTION pg_temp.fails(p_sql text, p_like text, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM ILIKE p_like THEN RAISE NOTICE 'PASS %', name; RETURN; END IF;
    RAISE EXCEPTION 'FAIL % (wrong error: %)', name, SQLERRM;
  END;
  RAISE EXCEPTION 'FAIL % (no error)', name;
END $$;
CREATE OR REPLACE FUNCTION pg_temp.as_(who text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-00000000000' || who, false) $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO authenticated, anon, service_role;
SET client_min_messages = notice;
UPDATE public.wa_settings SET enabled = true, test_mode = false, pause_all = false;

-- ---------------------------------------------------------------- spend bar
CREATE TEMP TABLE sp0 (j jsonb); CREATE TEMP TABLE sp1 (j jsonb);
GRANT ALL ON sp0, sp1 TO authenticated;
SET ROLE authenticated; SELECT pg_temp.as_('a'); INSERT INTO sp0 SELECT public.api_wa_spend(); RESET ROLE;
INSERT INTO public.wa_contact (wa_id, name) VALUES ('919744400001', 'Spend Test');
INSERT INTO public.wa_conversation (contact_id, brand, status) SELECT id, 'aviation', 'bot' FROM public.wa_contact WHERE wa_id = '919744400001';
CREATE TEMP TABLE cv AS SELECT v.id FROM public.wa_conversation v JOIN public.wa_contact c ON c.id = v.contact_id WHERE c.wa_id = '919744400001';
INSERT INTO public.wa_message (conversation_id, direction, wamid, kind, template_name, category, status, sent_by)
SELECT id, 'out', 'wamid.s' || g, CASE WHEN g <= 3 THEN 'template' ELSE 'text' END,
       CASE WHEN g <= 2 THEN 'weone_welcome_v2' WHEN g = 3 THEN 'weone_followup_1' END,
       CASE WHEN g <= 2 THEN 'utility' WHEN g = 3 THEN 'marketing' ELSE 'service' END,
       'delivered', CASE WHEN g = 7 THEN 'phone' ELSE 'bot' END
  FROM cv, generate_series(1, 7) g;
SELECT public.svc_wa_pricing('[{"wamid": "wamid.s2", "billable": false, "price_type": "free_entry_point", "category": "utility"},
                               {"wamid": "nope", "billable": true}]');
SELECT pg_temp.ok((SELECT billable = false AND price_type = 'free_entry_point' FROM public.wa_message WHERE wamid = 'wamid.s2'), 'F1 Meta pricing saved per message');
SET ROLE authenticated; SELECT pg_temp.as_('a'); INSERT INTO sp1 SELECT public.api_wa_spend(); RESET ROLE;
SELECT pg_temp.ok(((SELECT j ->> 'welcome_utility' FROM sp1)::int - (SELECT j ->> 'welcome_utility' FROM sp0)::int) = 1
  AND ((SELECT j ->> 'free_templates' FROM sp1)::int - (SELECT j ->> 'free_templates' FROM sp0)::int) = 1
  AND ((SELECT j ->> 'marketing' FROM sp1)::int - (SELECT j ->> 'marketing' FROM sp0)::int) = 1
  AND ((SELECT j ->> 'free_used' FROM sp1)::int - (SELECT j ->> 'free_used' FROM sp0)::int) = 3
  AND ((SELECT j ->> 'phone_app' FROM sp1)::int - (SELECT j ->> 'phone_app' FROM sp0)::int) = 1,
  'F2 spend: paid utility, free (ad) template, marketing, free replies, phone app counted apart');
SELECT pg_temp.ok(((SELECT (j ->> 'spent')::numeric FROM sp1) - (SELECT (j ->> 'spent')::numeric FROM sp0)) = round((0.115 + 0.8631) * 1.18, 2),
  'F3 rupees = paid templates + 18% GST; replies inside the quota cost nothing');

-- ---------------------------------------------------------------- free nudge
UPDATE public.wa_settings SET nudge_enabled = true, nudge_after_hours = 20;
UPDATE public.wa_conversation SET last_inbound_at = now() - interval '21 hours', last_outbound_at = now() - interval '20 hours 50 minutes'
 WHERE id = (SELECT id FROM cv);
SELECT pg_temp.ok(public.svc_wa_nudges_due() >= 1, 'F4 quiet after our answer: nudge queued');
SELECT pg_temp.ok((SELECT item ->> 'type' = 'text' AND item ->> 'body' LIKE 'Hi Spend,%' AND kind = 'reply'
                     FROM public.wa_queue WHERE conversation_id = (SELECT id FROM cv) AND idempotency_key LIKE 'nudge:%'), 'F5 free text (not a template), with the name');
SELECT public.svc_wa_nudges_due();
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_queue WHERE conversation_id = (SELECT id FROM cv) AND idempotency_key LIKE 'nudge:%') = 1, 'F6 one nudge per window');
UPDATE public.wa_conversation SET last_inbound_at = now() - interval '25 hours', nudged_for = NULL WHERE id = (SELECT id FROM cv);
SELECT public.svc_wa_nudges_due();
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_queue WHERE conversation_id = (SELECT id FROM cv) AND idempotency_key LIKE 'nudge:%') = 1, 'F7 never after the window closed');

-- ---------------------------------------------------------------- invite first
UPDATE public.wa_settings SET invite_first = true, invite_wait_hours = 4;
INSERT INTO public.lead (name, phone, email, utm_source, dedup_key) VALUES ('Kabir Invite', '9755500001', 'Kabir@Example.com', 'website', '+919755500001');
CREATE TEMP TABLE iv AS SELECT v.id FROM public.wa_conversation v JOIN public.wa_contact c ON c.id = v.contact_id WHERE c.wa_id = '919755500001';
SELECT pg_temp.ok((SELECT run_after > now() + interval '3 hours 50 minutes' AND (item ->> 'after_invite')::boolean
                     FROM public.wa_queue WHERE conversation_id = (SELECT id FROM iv) AND kind = 'welcome'), 'F8 paid welcome waits 4 hours');
SELECT pg_temp.ok((SELECT email = 'kabir@example.com' AND state = 'pending' FROM public.wa_invite WHERE conversation_id = (SELECT id FROM iv)), 'F9 email invite queued');
INSERT INTO public.lead (name, phone, utm_source, dedup_key) VALUES ('No Mail', '9755500002', 'website', '+919755500002');
SELECT pg_temp.ok((SELECT run_after < now() + interval '1 minute' FROM public.wa_queue q JOIN public.wa_conversation v ON v.id = q.conversation_id
                     JOIN public.wa_contact c ON c.id = v.contact_id WHERE c.wa_id = '919755500002' AND q.kind = 'welcome'), 'F10 no email: welcome goes now');
SELECT pg_temp.ok(jsonb_array_length(public.svc_wa_invites_due() -> 'items') >= 1, 'F11 invites due');
SELECT public.svc_wa_inbound('{"wamid": "wamid.inv1", "from": "919755500001", "kind": "text", "text": "Hi, I got your email"}');
SELECT pg_temp.ok((SELECT state = 'skipped' FROM public.wa_queue WHERE conversation_id = (SELECT id FROM iv) AND kind = 'welcome'), 'F12 they wrote first: no paid welcome');
SELECT public.svc_wa_invites_due();
SELECT pg_temp.ok((SELECT state = 'skipped' FROM public.wa_invite WHERE conversation_id = (SELECT id FROM iv)), 'F13 and no invite email either');
SELECT public.svc_wa_invite_done((SELECT id FROM public.wa_invite WHERE conversation_id = (SELECT id FROM iv)), true);
SELECT pg_temp.ok((SELECT state = 'sent' FROM public.wa_invite WHERE conversation_id = (SELECT id FROM iv)), 'F14 invite result saved');

-- ---------------------------------------------------------------- AI knowledge and keys
SET ROLE authenticated;
SELECT pg_temp.as_('a');
SELECT public.api_wa_knowledge_save('{"title": "CPL eligibility", "content": "Class 12 with Physics and Maths, age 17+, DGCA Class 2 medical."}');
SELECT public.api_wa_smart_save('{"ai_enabled": true, "ai_providers": ["groq", "gemini", "bad"], "groq_key": "gsk_testkey_1234567890", "nudge_after_hours": 19}');
SELECT pg_temp.ok((public.api_wa_smart() ->> 'groq_saved')::boolean AND NOT (public.api_wa_smart() ->> 'gemini_saved')::boolean
  AND public.api_wa_smart()::text NOT LIKE '%gsk_testkey%' AND (public.api_wa_smart() -> 'ai_providers') = '["groq", "gemini"]'
  AND (public.api_wa_smart() ->> 'nudge_after_hours')::int = 19, 'F15 keys in the Vault, never shown; unknown providers dropped');
SELECT pg_temp.fails($$SELECT public.api_wa_smart_save('{"gemini_key": "has space"}')$$, '%does not look right%', 'F16 keys are checked');
RESET ROLE;
SELECT pg_temp.ok((public.svc_wa_ai_config() ->> 'enabled')::boolean AND (public.svc_wa_ai_config() -> 'keys' ->> 'groq') = 'gsk_testkey_1234567890'
  AND jsonb_array_length(public.svc_wa_ai_config() -> 'knowledge') = 1, 'F17 the AI gets the key and your knowledge (server only)');
SET ROLE authenticated;
SELECT pg_temp.as_('e');
SELECT pg_temp.fails($$SELECT public.api_wa_knowledge_save('{"title": "x2", "content": "y2"}')$$, '%', 'F18 no WhatsApp access, no edits');
RESET ROLE;
SELECT id AS nomail FROM public.lead WHERE dedup_key = '+919755500002' \gset
SET ROLE authenticated;
SELECT pg_temp.as_('a');
SELECT pg_temp.ok((public.api_wa_phone_link(:'nomail') ->> 'wa_id') = '919755500002'
  AND (public.api_wa_phone_link(:'nomail') ->> 'text') LIKE 'Hi No,%', 'F19 one-tap phone link with the welcome typed in');
RESET ROLE;
UPDATE public.wa_settings SET invite_first = false, nudge_enabled = false, ai_enabled = false, enabled = false, test_mode = true;
SELECT 'ALL FREE-FIRST TESTS PASSED';
