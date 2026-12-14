-- WhatsApp Accounts / Connect (migration 166) SQL tests. Run by run.sh right after 10_wa_tests.sql on the same database
-- (so the test number from 10 exists: phone_number_id 123456789012, brands aviation + charter, shared access token).
\set QUIET on
SET client_min_messages = warning;
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', name; END IF;
  RAISE NOTICE 'PASS %', name;
END $$;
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

-- ---------------------------------------------------------------- old callers keep working
SELECT pg_temp.ok((public.svc_wa_secrets() ->> 'phone_number_id') = '123456789012'
  AND (public.svc_wa_secrets() ->> 'token') = 'EAAG1234567890abcdTOKEN', 'C01 svc_wa_secrets() with no arguments = the default number');
SELECT pg_temp.ok((SELECT brand FROM public.wa_template WHERE name = 'bmc_welcome') = 'charter'
  AND (SELECT brand FROM public.wa_template WHERE name = 'weone_welcome') = 'aviation', 'C02 templates get their brand');
UPDATE public.wa_template SET meta_status = 'approved', meta_id = 'old', waba_id = '998877';

-- ---------------------------------------------------------------- connect a coexistence number for We One Aviation
SELECT pg_temp.fails($$SELECT public.svc_wa_connect_save('{"phone_number_id": "111", "waba_id": "222", "brand": "aviation", "token": "x"}')$$,
  '%usable token%', 'C03 a missing token is refused');
SELECT pg_temp.fails($$SELECT public.svc_wa_connect_save('{"phone_number_id": "111", "waba_id": "222", "brand": "legal", "token": "EAAGaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}')$$,
  '%Unknown brand%', 'C04 only known brands');
SELECT public.svc_wa_connect_save('{"phone_number_id": "777000111222", "waba_id": "555000", "business_id": "1722991358197835",
  "brand": "aviation", "token": "EAAGnewtokennewtokennewtoken1234", "is_coexistence": true, "display_phone": "+91 93556 11996",
  "verified_name": "We One Aviation", "label": "We One Aviation", "app_id": "1123039117374061"}');
SELECT pg_temp.ok((SELECT is_default AND active AND brands = '{aviation}' AND connect_state = 'syncing' AND token_name = 'token_777000111222'
                     FROM public.wa_number WHERE phone_number_id = '777000111222'), 'C05 new number serves aviation, syncing');
SELECT pg_temp.ok((SELECT brands = '{charter}' AND NOT is_default AND active FROM public.wa_number WHERE phone_number_id = '123456789012'),
  'C06 old number keeps only charter');
SELECT pg_temp.ok((public.svc_wa_secrets('aviation') ->> 'token') = 'EAAGnewtokennewtokennewtoken1234'
  AND (public.svc_wa_secrets('aviation') ->> 'waba_id') = '555000', 'C07 aviation uses the new number and its own token');
SELECT pg_temp.ok((public.svc_wa_secrets('charter') ->> 'token') = 'EAAG1234567890abcdTOKEN'
  AND (public.svc_wa_secrets('charter') ->> 'phone_number_id') = '123456789012', 'C08 charter still uses the old number');
SELECT pg_temp.ok((public.svc_wa_secrets(NULL, '777000111222') ->> 'token') = 'EAAGnewtokennewtokennewtoken1234', 'C09 by phone number id');
SELECT pg_temp.ok((SELECT bool_and(meta_status = 'draft' AND meta_id IS NULL) FROM public.wa_template WHERE brand = 'aviation')
  AND (SELECT bool_and(meta_status = 'approved') FROM public.wa_template WHERE brand = 'charter'), 'C10 aviation templates go to Meta again, charter kept');
SELECT pg_temp.ok((SELECT count(*) FROM vault.secrets WHERE name = 'wa_token_777000111222') = 1
  AND (SELECT count(*) FROM public.wa_event WHERE kind = 'number_connected') = 1, 'C11 token in the Vault, event logged');
SELECT public.svc_wa_connect_save('{"phone_number_id": "777000111222", "waba_id": "555000", "brand": "aviation",
  "token": "EAAGnewtokennewtokennewtoken5678", "is_coexistence": true}');
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_number WHERE phone_number_id = '777000111222') = 1
  AND (public.svc_wa_secrets('aviation') ->> 'token') = 'EAAGnewtokennewtokennewtoken5678'
  AND (SELECT count(*) FROM vault.secrets WHERE name = 'wa_token_777000111222') = 1, 'C12 reconnect updates, never duplicates');

-- ---------------------------------------------------------------- one-time contacts + history requests
SELECT pg_temp.ok(jsonb_array_length(public.svc_wa_sync_due()) = 1
  AND (public.svc_wa_sync_due() -> 0 ->> 'contacts')::boolean AND (public.svc_wa_sync_due() -> 0 ->> 'history')::boolean, 'C13 both syncs due');
SELECT public.svc_wa_number_update('777000111222', '{"contacts_sync_id": "req1", "sync_tried": true}');
SELECT pg_temp.ok(jsonb_array_length(public.svc_wa_sync_due()) = 0, 'C14 not asked again within 3 minutes');
UPDATE public.wa_number SET sync_tried_at = now() - interval '4 minutes' WHERE phone_number_id = '777000111222';
SELECT pg_temp.ok(NOT (public.svc_wa_sync_due() -> 0 ->> 'contacts')::boolean AND (public.svc_wa_sync_due() -> 0 ->> 'history')::boolean,
  'C15 contacts asked once, history still due');
SELECT public.svc_wa_number_update('777000111222', '{"history_sync_id": "req2"}');
SELECT pg_temp.ok(jsonb_array_length(public.svc_wa_sync_due()) = 0 AND
  (SELECT contacts_sync_id = 'req1' AND history_sync_id = 'req2' FROM public.wa_number WHERE phone_number_id = '777000111222'), 'C16 nothing more to ask');

-- ---------------------------------------------------------------- what the phone app sends
SELECT public.svc_wa_contacts_sync('{"phone_number_id": "777000111222", "items": [
  {"phone": "919700000001", "name": "Mr Sharma", "action": "add"}, {"phone": "", "name": "No number"}]}');
SELECT pg_temp.ok((SELECT phone_book AND phone_book_name = 'Mr Sharma' FROM public.wa_contact WHERE wa_id = '919700000001')
  AND (SELECT contacts_imported FROM public.wa_number WHERE phone_number_id = '777000111222') = 1, 'C17 phone contacts saved');
SELECT public.svc_wa_echo('{"items": [{"phone_number_id": "777000111222", "wamid": "wamid.echo1", "to": "919700000002",
  "ts": "1796000000", "kind": "text", "text": "Hello from the office phone"}]}');
SELECT public.svc_wa_echo('{"items": [{"phone_number_id": "777000111222", "wamid": "wamid.echo1", "to": "919700000002", "kind": "text", "text": "again"}]}');
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_message WHERE wamid = 'wamid.echo1' AND direction = 'out' AND sent_by = 'phone') = 1
  AND (SELECT v.status = 'human' AND v.brand = 'aviation' FROM public.wa_conversation v JOIN public.wa_contact c ON c.id = v.contact_id
        WHERE c.wa_id = '919700000002'), 'C18 phone message in the Inbox once; the bot leaves that chat');
SELECT public.svc_wa_history('{"phone_number_id": "777000111222", "business_phone": "+91 93556 11996", "progress": 40, "threads": [
  {"wa_id": "919700000003", "messages": [
    {"wamid": "wamid.h1", "from": "919700000003", "ts": "1790000000", "kind": "text", "text": "Is CPL available?"},
    {"wamid": "wamid.h2", "from": "919355611996", "ts": "1790000100", "kind": "text", "text": "Yes, call us", "status": "read"}]}]}');
SELECT pg_temp.ok((SELECT direction FROM public.wa_message WHERE wamid = 'wamid.h1') = 'in'
  AND (SELECT direction = 'out' AND status = 'read' FROM public.wa_message WHERE wamid = 'wamid.h2')
  AND (SELECT opted_in FROM public.wa_contact WHERE wa_id = '919700000003')
  AND (SELECT v.status FROM public.wa_conversation v JOIN public.wa_contact c ON c.id = v.contact_id WHERE c.wa_id = '919700000003') = 'human',
  'C19 history: right direction, opt-in kept, handled by a person');
SELECT pg_temp.ok((SELECT connect_state = 'syncing' AND messages_imported = 2 FROM public.wa_number WHERE phone_number_id = '777000111222'),
  'C20 still syncing at 40%');
SELECT public.svc_wa_history('{"phone_number_id": "777000111222", "business_phone": "919355611996", "progress": 100, "threads": []}');
SELECT pg_temp.ok((SELECT connect_state = 'connected' AND history_done_at IS NOT NULL FROM public.wa_number WHERE phone_number_id = '777000111222'),
  'C21 connected when history is complete');

-- ---------------------------------------------------------------- inbound on the new number
SELECT public.svc_wa_inbound('{"wamid": "wamid.in1", "from": "919700000001", "kind": "text", "text": "Hi", "phone_number_id": "777000111222"}');
SELECT pg_temp.ok((SELECT v.status = 'human' AND v.brand = 'aviation' FROM public.wa_conversation v JOIN public.wa_contact c ON c.id = v.contact_id
                    WHERE c.wa_id = '919700000001'), 'C22 a saved phone contact who writes in gets a person, not the bot');
SELECT public.svc_wa_inbound('{"wamid": "wamid.in2", "from": "919711100009", "kind": "text", "text": "Hi", "phone_number_id": "123456789012"}');
SELECT pg_temp.ok((SELECT v.status = 'bot' AND m.direction = 'in' FROM public.wa_message m JOIN public.wa_conversation v ON v.id = m.conversation_id
                    WHERE m.wamid = 'wamid.in2' AND v.brand = 'charter'), 'C23 a new person on the charter number gets the charter bot');

-- ---------------------------------------------------------------- templates per brand
SELECT public.svc_wa_templates_meta('[{"name": "bmc_welcome", "language": "en", "status": "REJECTED", "waba_id": "555000"}]', 'aviation');
SELECT pg_temp.ok((SELECT meta_status FROM public.wa_template WHERE name = 'bmc_welcome') = 'approved', 'C24 another brand''s status is ignored');
SELECT public.svc_wa_templates_meta('[{"name": "weone_welcome", "language": "en", "status": "PENDING", "id": "t9", "waba_id": "555000"}]', 'aviation');
SELECT pg_temp.ok((SELECT meta_status = 'pending' AND waba_id = '555000' FROM public.wa_template WHERE name = 'weone_welcome'), 'C25 brand template updated with its account');
SELECT pg_temp.ok(public.svc_wa_templates_meta('[{"name": "weone_welcome", "language": "en", "status": "APPROVED"}]') = 1, 'C26 old one-argument call still works');

-- ---------------------------------------------------------------- Accounts page
INSERT INTO public.employee (id, name, department, auth_user_id) VALUES
  ('00000000-0000-0000-0000-00000000000e', 'No access', 'IT', '10000000-0000-0000-0000-00000000000e') ON CONFLICT DO NOTHING;
SELECT id AS old_id FROM public.wa_number WHERE phone_number_id = '123456789012' \gset
SET ROLE authenticated;
SELECT pg_temp.as_('e');
SELECT pg_temp.fails($$SELECT public.api_wa_accounts()$$, '%%', 'C27 no WhatsApp access, no accounts');
SELECT pg_temp.as_('a');
SELECT pg_temp.ok(jsonb_array_length(public.api_wa_accounts() -> 'accounts') = 2
  AND public.api_wa_accounts()::text NOT LIKE '%token_7770%' AND public.api_wa_accounts()::text NOT LIKE '%EAAG%'
  AND (public.api_wa_accounts() ->> 'config_id') = '1675359144132756'
  AND (public.api_wa_accounts() ->> 'app_id') = '1123039117374061', 'C28 accounts listed, no secrets');
SELECT pg_temp.fails($$SELECT public.api_wa_accounts_config_save('12')$$, '%long number%', 'C29 config id checked');
SELECT public.api_wa_accounts_config_save('1675 3591 4413 2756');
SELECT pg_temp.ok((public.api_wa_accounts() ->> 'config_id') = '1675359144132756', 'C30 config id saved as digits');
SELECT public.api_wa_account_remove(:'old_id');
RESET ROLE;
SELECT pg_temp.ok((SELECT NOT active AND brands = '{}' FROM public.wa_number WHERE phone_number_id = '123456789012')
  AND (public.svc_wa_secrets('charter') ->> 'phone_number_id') = '777000111222', 'C31 removed number stops; charter falls back to the active number');

-- ---------------------------------------------------------------- Meta events
SELECT public.svc_wa_account_event('{"event": "PARTNER_REMOVED", "waba_id": "555000", "reason": "ACCOUNT_DISCONNECTED", "initiated_by": "USER"}');
SELECT pg_temp.ok((SELECT connect_state = 'disconnected' AND NOT active FROM public.wa_number WHERE phone_number_id = '777000111222')
  AND (SELECT count(*) FROM public.wa_event WHERE kind = 'number_disconnected') = 1, 'C32 disconnected in the app = disconnected here, with an alert');
SELECT public.svc_wa_connect_save('{"phone_number_id": "777000111222", "waba_id": "555000", "brand": "aviation",
  "token": "EAAGnewtokennewtokennewtoken9999", "is_coexistence": true}');
SELECT pg_temp.ok((SELECT active AND connect_state = 'syncing' AND contacts_sync_at IS NULL AND history_sync_at IS NULL
                     FROM public.wa_number WHERE phone_number_id = '777000111222'), 'C33 reconnect allows a fresh sync');
UPDATE public.wa_number SET connected_at = now() - interval '24 hours' WHERE phone_number_id = '777000111222';
SELECT pg_temp.ok(jsonb_array_length(public.svc_wa_sync_due()) = 0, 'C34a past 24 hours: never asked late');
SELECT pg_temp.ok((SELECT connect_state = 'attention' AND sync_error LIKE '%24 hours%' FROM public.wa_number WHERE phone_number_id = '777000111222'),
  'C34 past 24 hours: needs attention, never asked late');
SELECT 'ALL CONNECT TESTS PASSED';
