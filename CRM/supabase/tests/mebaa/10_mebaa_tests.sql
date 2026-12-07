-- MEBAA (migration 159 + seed 159b) SQL tests. Run by run.sh on a throwaway database.
-- Each check prints "PASS <name>"; the first failure stops the run with "FAIL <name>".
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
CREATE OR REPLACE FUNCTION pg_temp.cid(n int) RETURNS bigint LANGUAGE sql SECURITY DEFINER AS $$ SELECT id FROM public.mebaa_companies WHERE list_no = n $$;
CREATE OR REPLACE FUNCTION pg_temp.email(n int) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$ SELECT contact_email FROM public.mebaa_companies WHERE list_no = n $$;
CREATE OR REPLACE FUNCTION pg_temp.stage(n int) RETURNS text LANGUAGE sql SECURITY DEFINER AS $$ SELECT stage FROM public.mebaa_companies WHERE list_no = n $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO authenticated, anon, service_role;
SET client_min_messages = notice;

INSERT INTO public.employee (id, name, department, auth_user_id) VALUES
  ('00000000-0000-0000-0000-00000000000a', 'Admin', 'Admin', '10000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-00000000000b', 'Desk', 'Sales', '10000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-00000000000c', 'Manager', 'Sales', '10000000-0000-0000-0000-00000000000c'),
  ('00000000-0000-0000-0000-00000000000d', 'Outsider', 'IT', '10000000-0000-0000-0000-00000000000d');

-- ---------------------------------------------------------------- seed + structure
SELECT pg_temp.ok((SELECT count(*) FROM public.mebaa_companies) = 128, 'M01 128 companies after running 159/159b twice');
SELECT pg_temp.ok((SELECT count(*) FROM public.mebaa_companies WHERE priority = 'A') = 36, 'M02 36 priority A companies');
SELECT pg_temp.ok((SELECT count(*) FROM public.mebaa_settings) = 9, 'M03 nine settings seeded once');
SELECT pg_temp.ok(NOT has_table_privilege('authenticated', 'public.mebaa_companies', 'SELECT')
  AND NOT has_table_privilege('anon', 'public.mebaa_email_log', 'SELECT'), 'M04 tables closed to the browser');

-- ---------------------------------------------------------------- access
SET ROLE authenticated;
SELECT pg_temp.as_('d');
SELECT pg_temp.fails('SELECT public.api_mebaa_board()', '%do not have access to MEBAA%', 'M10 non-granted staff cannot open MEBAA');
SELECT pg_temp.ok((public.api_mebaa_access() ->> 'can_view')::boolean = false, 'M11 access says no for non-granted staff');
SELECT pg_temp.fails('SELECT public.api_mebaa_access_set(''00000000-0000-0000-0000-00000000000b'', true)', '%Only Admin%', 'M12 only Admin grants access');
SELECT pg_temp.as_('a');
SELECT public.api_mebaa_access_set('00000000-0000-0000-0000-00000000000b', true, false);
SELECT public.api_mebaa_access_set('00000000-0000-0000-0000-00000000000c', true, true);
SELECT pg_temp.ok(jsonb_array_length(public.api_mebaa_access_list()) = 3, 'M13 Admin sees the people list');
SELECT pg_temp.as_('b');
SELECT pg_temp.ok(jsonb_array_length(public.api_mebaa_board() -> 'companies') = 128 AND (public.api_mebaa_access() ->> 'can_manage')::boolean = false,
  'M14 view-only staff see all 128 companies');
SELECT pg_temp.ok(public.api_mebaa_board() -> 'companies' -> 0 -> 'body' IS NULL AND public.api_mebaa_company(pg_temp.cid(1)) ->> 'body' LIKE 'Dear Gulfstream%',
  'M15 board stays light, the company sheet has the email');
SELECT pg_temp.fails('SELECT public.api_mebaa_settings_save(''{"max_per_hour": 10}'')', '%permission%', 'M16 view-only cannot change settings');
SELECT pg_temp.fails(format('SELECT public.api_mebaa_company_save(%s, ''{"body": "x"}'')', pg_temp.cid(1)), '%permission%', 'M17 view-only cannot edit email text');
SELECT pg_temp.fails('SELECT public.api_mebaa_sender_save(''{"username": "nitin@weoneaviation.in"}'', ''pw'')', '%permission%', 'M18 view-only cannot set the mailbox');
SELECT pg_temp.ok(public.api_mebaa_company_save(pg_temp.cid(1), '{"contact_email": "  Sales@Gulfstream.COM ", "stand": "A12"}') ->> 'contact_email' = 'sales@gulfstream.com',
  'M19 view-only can add a contact; email stored lower-case and trimmed');
SELECT pg_temp.fails(format('SELECT public.api_mebaa_company_save(%s, ''{"contact_email": "not-an-email"}'')', pg_temp.cid(2)), '%does not look right%', 'M20 bad email refused');
SELECT pg_temp.fails(format('SELECT public.api_mebaa_company_save(%s, ''{"stand": "B1"}'', ''2000-01-01'')', pg_temp.cid(1)), '%changed this company%', 'M21 stale edit refused (PT409)');
RESET ROLE;
SELECT pg_temp.fails('SET ROLE authenticated; SELECT public.svc_mebaa_secrets()', '%permission denied%', 'M22 svc functions are not callable from the browser');
RESET ROLE;

-- ---------------------------------------------------------------- mailbox + settings (manager)
SET ROLE authenticated; SELECT pg_temp.as_('c');
SELECT pg_temp.fails('SELECT public.api_mebaa_sender_save(''{"username": "partnership@weoneaviation.in"}'', ''pw'')', '%FlightBridge%', 'M30 FlightBridge mailbox refused');
SELECT pg_temp.ok((public.api_mebaa_sender_save('{"username": "Nitin@WeOneAviation.in", "host": "host2.dnsinweb.com"}', 'secret-pass-1234') -> 'password' ->> 'last4') = '1234',
  'M31 manager saves the mailbox; password only shows its last 4');
SELECT pg_temp.ok(public.api_mebaa_board()::text NOT LIKE '%secret-pass%' AND public.api_mebaa_settings()::text NOT LIKE '%secret-pass%', 'M32 password never returned');
SELECT public.api_mebaa_settings_save('{"max_per_hour": 3, "throttle_seconds": 2}');
SELECT pg_temp.fails('SELECT public.api_mebaa_settings_save(''{"max_per_hour": 0}'')', '%1 to 500%', 'M33 settings are checked');
RESET ROLE;
SET ROLE service_role;
SELECT pg_temp.ok(public.svc_mebaa_secrets() ->> 'password' = 'secret-pass-1234' AND public.svc_mebaa_secrets() -> 'sender' ->> 'username' = 'nitin@weoneaviation.in',
  'M34 the Edge Function gets the mailbox and password');

-- ---------------------------------------------------------------- sending rules
SELECT pg_temp.fails(format('SELECT public.svc_mebaa_claim(%s, ''first'')', pg_temp.cid(2)), '%Add an email address%', 'M40 no email address, no send');
SELECT pg_temp.fails(format('SELECT public.svc_mebaa_claim(%s, ''followup1'')', pg_temp.cid(1)), '%Send the first email%', 'M41 no follow-up before the first email');
CREATE TEMP TABLE c1 AS SELECT public.svc_mebaa_claim(pg_temp.cid(1), 'first') AS r;
SELECT pg_temp.ok((SELECT r ->> 'to' FROM c1) = 'sales@gulfstream.com' AND (SELECT r ->> 'body' FROM c1) LIKE 'Dear Gulfstream%', 'M42 claim returns what to send');
SELECT pg_temp.fails(format('SELECT public.svc_mebaa_claim(%s, ''first'')', pg_temp.cid(1)), '%being sent right now%', 'M43 a double tap does not send twice');
SELECT public.svc_mebaa_finish((SELECT (r ->> 'log_id')::uuid FROM c1), true, '<m1@weoneaviation.in>');
SELECT pg_temp.ok(pg_temp.stage(1) = 'emailed' AND (SELECT followup1_due - (now() AT TIME ZONE 'Asia/Kolkata')::date FROM public.mebaa_companies WHERE list_no = 1) = 3
  AND (SELECT followup2_due - (now() AT TIME ZONE 'Asia/Kolkata')::date FROM public.mebaa_companies WHERE list_no = 1) = 10, 'M44 first email: emailed, follow-ups +3 and +10 days (IST)');
SELECT pg_temp.fails(format('SELECT public.svc_mebaa_claim(%s, ''first'')', pg_temp.cid(1)), '%already gone%', 'M45 the first email can never go twice');
CREATE TEMP TABLE c2 AS SELECT public.svc_mebaa_claim(pg_temp.cid(1), 'followup1') AS r;
SELECT pg_temp.ok((SELECT r ->> 'subject' FROM c2) = 'Re: ' || (SELECT subject FROM public.mebaa_companies WHERE list_no = 1)
  AND (SELECT r ->> 'in_reply_to' FROM c2) = '<m1@weoneaviation.in>' AND (SELECT r ->> 'body' FROM c2) LIKE '%Warm regards,%Capt. Nitin Rana%'
  AND (SELECT r ->> 'body' FROM c2) NOT LIKE '%{company}%', 'M46 follow-up: Re: subject, threads under the first email, signature filled in');
-- interrupted send: older than 10 minutes is released
UPDATE public.mebaa_email_log SET claimed_at = now() - interval '11 minutes', sent_at = now() - interval '11 minutes'
 WHERE id = (SELECT (r ->> 'log_id')::uuid FROM c2);
CREATE TEMP TABLE c3 AS SELECT public.svc_mebaa_claim(pg_temp.cid(1), 'followup1') AS r;
SELECT pg_temp.ok((SELECT status || '/' || error FROM public.mebaa_email_log WHERE id = (SELECT (r ->> 'log_id')::uuid FROM c2)) = 'failed/interrupted'
  AND (SELECT r ->> 'log_id' FROM c3) IS NOT NULL, 'M47 an interrupted send is released after 10 minutes and can be retried');
SELECT public.svc_mebaa_finish((SELECT (r ->> 'log_id')::uuid FROM c3), false, NULL, 'SMTP 550 mailbox unavailable');
SELECT pg_temp.ok((SELECT followup1_sent_at IS NULL FROM public.mebaa_companies WHERE list_no = 1), 'M48 a failed send changes nothing on the company');
-- hourly limit (3): 1 sent + 2 failed so far counts 1 (+ the 11-minute-old fail is 'failed')
UPDATE public.mebaa_companies SET contact_email = 'x' || list_no || '@example.com' WHERE list_no BETWEEN 3 AND 6;
SELECT public.svc_mebaa_finish((public.svc_mebaa_claim(pg_temp.cid(3), 'first') ->> 'log_id')::uuid, true, '<m3@x>');
SELECT public.svc_mebaa_finish((public.svc_mebaa_claim(pg_temp.cid(4), 'first') ->> 'log_id')::uuid, true, '<m4@x>');
SELECT pg_temp.fails(format('SELECT public.svc_mebaa_claim(%s, ''first'')', pg_temp.cid(5)), '%Hourly limit reached (3 emails)%min%', 'M49 max_per_hour enforced on the server');
UPDATE public.mebaa_settings SET value = '40' WHERE key = 'max_per_hour';
UPDATE public.mebaa_companies SET do_not_contact = true WHERE list_no = 5;
SELECT pg_temp.fails(format('SELECT public.svc_mebaa_claim(%s, ''first'')', pg_temp.cid(5)), '%do not contact%', 'M50 do-not-contact blocks sending');
RESET ROLE;

-- ---------------------------------------------------------------- replies
SET ROLE service_role;
SELECT pg_temp.ok((public.svc_mebaa_reply_targets(0, 20) ->> 'total')::int = 3, 'M60 reply check looks only at companies already emailed');
SELECT public.svc_mebaa_reply_found(jsonb_build_array(jsonb_build_object('id', pg_temp.cid(3), 'at', now(), 'no', true),
                                                      jsonb_build_object('id', pg_temp.cid(4), 'at', now(), 'no', false)));
SELECT pg_temp.ok(pg_temp.stage(3) = 'replied' AND (SELECT dnc_suggested AND NOT do_not_contact FROM public.mebaa_companies WHERE list_no = 3)
  AND pg_temp.stage(4) = 'replied' AND NOT (SELECT dnc_suggested FROM public.mebaa_companies WHERE list_no = 4),
  'M61 reply: stage replied; a "no" is only suggested, never applied');
SELECT pg_temp.fails(format('SELECT public.svc_mebaa_claim(%s, ''followup1'')', pg_temp.cid(3)), '%moved on%', 'M62 replied companies leave follow-ups');
RESET ROLE;

-- ---------------------------------------------------------------- meetings + stages
SET ROLE authenticated; SELECT pg_temp.as_('b');
SELECT public.api_mebaa_meeting_save(NULL, pg_temp.cid(4), '2026-12-08', '10:00', 20, 'Hall 1', NULL);
SELECT pg_temp.ok(pg_temp.stage(4) = 'meeting', 'M70 a meeting moves the stage forward to meeting');
SELECT pg_temp.fails(format('SELECT public.api_mebaa_meeting_save(NULL, %s, ''2026-12-08'', ''10:10'', 20)', pg_temp.cid(3)), '%overlaps%', 'M71 overlapping meeting refused');
SELECT pg_temp.ok(public.api_mebaa_meeting_save(NULL, pg_temp.cid(3), '2026-12-08', '10:10', 20, NULL, NULL, 'planned', true) ->> 'id' IS NOT NULL,
  'M72 "Book anyway" books it');
SELECT pg_temp.ok(public.api_mebaa_meeting_save(NULL, pg_temp.cid(6), '2026-12-15', '15:00', 30) ->> 'meet_date' = '2026-12-15', 'M73 calls after the show can be booked');
SELECT public.api_mebaa_company_save(pg_temp.cid(4), '{"stage": "signed"}');
SELECT public.api_mebaa_meeting_save(NULL, pg_temp.cid(4), '2026-12-09', '11:00', 20);
SELECT pg_temp.ok(pg_temp.stage(4) = 'signed', 'M74 stage never moves backwards automatically');
SELECT public.api_mebaa_company_save(pg_temp.cid(6), '{"stage": "not_interested"}');
SELECT public.api_mebaa_meeting_save(NULL, pg_temp.cid(6), '2026-12-10', '09:00', 20);
SELECT pg_temp.ok(pg_temp.stage(6) = 'not_interested', 'M75 not interested is never changed automatically');
SELECT public.api_mebaa_note_add(pg_temp.cid(4), 'Met at stand, wants proposal');
SELECT pg_temp.ok(public.api_mebaa_company(pg_temp.cid(4)) -> 'notes' -> 0 ->> 'body' = 'Met at stand, wants proposal'
  AND public.api_mebaa_company(pg_temp.cid(4)) -> 'notes' -> 0 ->> 'by' = 'Desk', 'M76 notes are saved with the company and who wrote them');
SELECT pg_temp.ok(public.api_mebaa_company_save(pg_temp.cid(3), '{"do_not_contact": true}') ->> 'dnc_suggested' = 'false', 'M77 confirming "no" clears the suggestion');
RESET ROLE;

-- ---------------------------------------------------------------- contacts import
SET ROLE authenticated; SELECT pg_temp.as_('c');
SELECT pg_temp.ok((SELECT jsonb_array_length(r -> 'good') = 1 AND jsonb_array_length(r -> 'bad') = 2 FROM (SELECT public.api_mebaa_import_contacts(
  '[{"list_no": "7", "contact_name": "J Doe", "contact_email": "j@pilatus-aircraft.com"}, {"list_no": "999", "contact_email": "a@b.com"}, {"list_no": "8", "contact_email": "bad"}]', false) r) z)
  AND pg_temp.email(7) IS NULL, 'M80 import preview: good and bad rows, nothing saved');
SELECT public.api_mebaa_import_contacts('[{"list_no": "7", "contact_name": "J Doe", "contact_email": "J@Pilatus-Aircraft.com"}]', true);
SELECT pg_temp.ok(pg_temp.email(7) = 'j@pilatus-aircraft.com', 'M81 import applies');
SELECT pg_temp.as_('b');
SELECT pg_temp.fails('SELECT public.api_mebaa_import_contacts(''[]'', true)', '%permission%', 'M82 view-only cannot import');
RESET ROLE;

-- The Vault page entry is checked by supabase/tests/vault (V-MB checks).
\echo ALL MEBAA CHECKS DONE
