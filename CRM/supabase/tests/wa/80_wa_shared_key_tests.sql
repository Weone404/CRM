-- Main key for own numbers, and the key alert (migration 173). Run by run.sh after the Database tests.
\set QUIET on
SET client_min_messages = warning;
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', name; END IF; RAISE NOTICE 'PASS %', name; END $$;
SET client_min_messages = notice;
SELECT phone_number_id AS pid, token_name AS before FROM public.wa_number WHERE token_name IS NOT NULL LIMIT 1 \gset
SELECT public.svc_wa_number_use_shared(:'pid');
SELECT pg_temp.ok((SELECT token_name IS NULL FROM public.wa_number WHERE phone_number_id = :'pid'), 'K1 an own number uses the main key');
SELECT pg_temp.ok((public.svc_wa_secrets(NULL, :'pid') ->> 'token') = crm_private.wa_secret('access_token'), 'K2 sending picks up the main key');
SELECT pg_temp.ok(public.svc_wa_key_problem(:'pid', 10, 'Application does not have permission for this action')
  AND NOT public.svc_wa_key_problem(:'pid', 190, 'expired') AND NOT public.svc_wa_key_problem(:'pid', 131047, 'window'),
  'K3 one alert per 6 hours, only for key errors');
SELECT pg_temp.ok((SELECT notify AND detail ->> 'code' = '10' FROM public.wa_event WHERE kind = 'meta_key_problem'), 'K4 the alert notifies the team');
SET ROLE authenticated;
DO $$ BEGIN PERFORM public.svc_wa_key_problem('1', 10, 'x'); RAISE EXCEPTION 'FAIL K5'; EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS K5 server-only'; END $$;
RESET ROLE;
SELECT 'ALL KEY TESTS PASSED';
