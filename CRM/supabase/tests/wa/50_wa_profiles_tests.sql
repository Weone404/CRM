-- Profiles (migration 169). Run by run.sh after the free-first tests.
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
CREATE TEMP TABLE pr (j jsonb); GRANT ALL ON pr TO authenticated;
SET client_min_messages = notice;

SET ROLE authenticated;
SELECT pg_temp.as_('a');
INSERT INTO pr SELECT public.api_wa_profiles();
SELECT pg_temp.ok((SELECT jsonb_array_length(j -> 'profiles') FROM pr) = 2
  AND (SELECT j -> 'profiles' -> 0 ->> 'name' FROM pr) = 'We One Aviation', 'P1 the two existing brands are profiles');
SELECT public.api_wa_profile_add('Flying Star Aviation');
SELECT pg_temp.fails($$SELECT public.api_wa_profile_add('flying star aviation')$$, '%already exists%', 'P2 no duplicate names');
SELECT pg_temp.fails($$SELECT public.api_wa_profile_add('x')$$, '%2 to 60%', 'P3 name checked');
SELECT public.api_wa_profile_add('Legal Group');
SELECT public.api_wa_profile_save('legal_group', '{"contact_phone": "98 1111 2222", "color": "#123456"}');
DELETE FROM pr; INSERT INTO pr SELECT public.api_wa_profiles();
RESET ROLE;
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_profile) = 4 AND EXISTS (SELECT 1 FROM public.wa_profile WHERE key = 'flying_star_aviation'),
  'P4 new profiles get a key from the name');
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_flow_step WHERE brand = 'flying_star_aviation') = 2
  AND (SELECT count(*) FROM public.wa_template WHERE brand = 'flying_star_aviation' AND category = 'UTILITY' AND meta_status = 'draft') = 4
  AND (SELECT templates ->> 'flying_star_aviation_followup_3' FROM public.wa_settings WHERE id) = 'flying_star_aviation_followup_c',
  'P5 starter flow, 4 utility templates and the template map');
SELECT pg_temp.ok((SELECT body FROM public.wa_template WHERE name = 'legal_group_welcome') LIKE '%contacting Legal Group.%', 'P6 templates carry the business name');

-- a chat on a new profile: its own name and phone in replies, its own follow-up templates
INSERT INTO public.wa_contact (wa_id, name) VALUES ('919766600001', 'Meera Law');
INSERT INTO public.wa_conversation (contact_id, brand, status, welcomed_at, next_followup_at)
SELECT id, 'legal_group', 'bot', now() - interval '2 days', now() - interval '1 minute' FROM public.wa_contact WHERE wa_id = '919766600001';
SELECT pg_temp.ok((SELECT crm_private.wa_ctx(v.id) -> 'vars' ->> 'brand' = 'Legal Group' AND crm_private.wa_ctx(v.id) -> 'vars' ->> 'counsellor_phone' = '98 1111 2222'
                     FROM public.wa_conversation v WHERE v.brand = 'legal_group'), 'P7 replies use the profile name and phone');
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_flow_step WHERE brand = 'legal_group' AND is_start) = 1
  AND (SELECT jsonb_array_length(crm_private.wa_ctx(v.id) -> 'steps') FROM public.wa_conversation v WHERE v.brand = 'legal_group') = 2, 'P8 its own flow');
UPDATE public.wa_settings SET enabled = true, test_mode = false;
SELECT public.svc_wa_followups_due();
SELECT pg_temp.ok((SELECT item ->> 'purpose' FROM public.wa_queue q JOIN public.wa_conversation v ON v.id = q.conversation_id
                    WHERE v.brand = 'legal_group' AND q.kind = 'followup') = 'legal_group_followup_1', 'P9 follow-ups use the profile templates');
UPDATE public.wa_settings SET enabled = false, test_mode = true;
SELECT pg_temp.fails($$INSERT INTO public.wa_conversation (contact_id, brand) SELECT id, 'nope' FROM public.wa_contact LIMIT 1$$, '%foreign key%', 'P10 unknown profiles refused');

-- templates follow their purpose to the right profile
INSERT INTO public.wa_template (name, language, category, purpose, body) VALUES ('fs_extra', 'en', 'UTILITY', 'flying_star_aviation_followup_2', 'Hi {{1}}');
SELECT pg_temp.ok((SELECT brand FROM public.wa_template WHERE name = 'fs_extra') = 'flying_star_aviation'
  AND (SELECT brand FROM public.wa_template WHERE name = 'weone_justdial_ack_v2') = 'aviation', 'P11 template profile from its use');

-- connect any profile
SELECT public.svc_wa_connect_save('{"phone_number_id": "888000111222", "waba_id": "666000", "brand": "legal_group",
  "token": "EAAGlegaltokenlegaltoken12345", "is_coexistence": true, "display_phone": "+91 98111 22222"}');
SELECT pg_temp.ok((public.svc_wa_secrets('legal_group') ->> 'phone_number_id') = '888000111222', 'P12 a new profile connects its own number');
SELECT pg_temp.fails($$SELECT public.svc_wa_connect_save('{"phone_number_id": "1", "waba_id": "2", "brand": "nope", "token": "EAAGxxxxxxxxxxxxxxxxxxxxxxx"}')$$,
  '%Unknown profile%', 'P13 only existing profiles');

-- payment state, spend per profile, contacts per profile
SET ROLE authenticated;
SELECT pg_temp.as_('a');
DELETE FROM pr; INSERT INTO pr SELECT public.api_wa_profiles();
SELECT pg_temp.ok((SELECT x -> 'payment' ->> 'state' FROM pr, jsonb_array_elements(j -> 'profiles') x WHERE x ->> 'key' = 'legal_group') = 'unknown'
  AND (SELECT x -> 'payment' ->> 'link' FROM pr, jsonb_array_elements(j -> 'profiles') x WHERE x ->> 'key' = 'legal_group') LIKE '%waba_id=666000%'
  AND (SELECT x -> 'number' ->> 'display_phone' FROM pr, jsonb_array_elements(j -> 'profiles') x WHERE x ->> 'key' = 'legal_group') = '+91 98111 22222',
  'P14 profile card: number, payment link to its own account');
SELECT public.api_wa_payment_confirm('legal_group');
DELETE FROM pr; INSERT INTO pr SELECT public.api_wa_profiles();
SELECT pg_temp.ok((SELECT x -> 'payment' ->> 'state' FROM pr, jsonb_array_elements(j -> 'profiles') x WHERE x ->> 'key' = 'legal_group') = 'added', 'P15 you can mark the card added');
SELECT pg_temp.ok(jsonb_array_length(public.api_wa_contacts(NULL, 'all', 100, 'legal_group')) = 1
  AND (public.api_wa_spend('legal_group') ->> 'free_used')::int = 0, 'P16 contacts and spend per profile');
SELECT pg_temp.as_('e');
SELECT pg_temp.fails($$SELECT public.api_wa_profile_add('Hacker Co')$$, '%', 'P17 no WhatsApp access, no new profiles');
RESET ROLE;
SELECT 'ALL PROFILE TESTS PASSED';
