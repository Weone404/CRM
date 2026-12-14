-- Templates v2 (migration 167). Run by run.sh after the connect tests.
\set QUIET on
SET client_min_messages = warning;
CREATE OR REPLACE FUNCTION pg_temp.ok(cond boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', name; END IF; RAISE NOTICE 'PASS %', name; END $$;
SET client_min_messages = notice;
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_template WHERE name IN ('weone_welcome_v2','weone_justdial_ack_v2','weone_followup_a','weone_followup_b','weone_followup_c')
                     AND category = 'UTILITY' AND brand = 'aviation' AND meta_status = 'draft') = 5, 'T1 five utility drafts for aviation');
SELECT pg_temp.ok((SELECT templates ->> 'aviation' = 'weone_welcome_v2' AND templates ->> 'followup_3' = 'weone_followup_c'
                     AND templates ->> 'charter' = 'bmc_welcome' AND followup_hours = '{24,72,168}' AND max_followups = 3
                     FROM public.wa_settings WHERE id), 'T2 settings point at v2, charter untouched, 1/3/7 days');
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_template WHERE name LIKE 'weone_followup_%' AND body LIKE '%{{2}}%') = 3, 'T3 follow-ups carry the Ref');
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_reply_rule WHERE seed_key IN ('v2_continue','v2_question')) = 2, 'T4 button routes added');
SELECT 'ALL V2 TESTS PASSED';
