-- Bot Database and AI key chain (migration 172). Run by run.sh after the bot tests.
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

-- answers kept as items become the Database text (once), then the items go
INSERT INTO public.wa_knowledge (brand, title, content, category, status) VALUES
  ('charter', 'Which jets?', 'Light, midsize and heavy jets.', 'Fleet', 'draft'), ('charter', 'Booking time', 'Most trips can be arranged within a day.', 'General', 'approved');
UPDATE public.wa_profile SET bot_database = '' WHERE key = 'charter';
\i ../../../backend/migrations/172_wa_bot_database.sql
SELECT pg_temp.ok((SELECT bot_database FROM public.wa_profile WHERE key = 'charter') = E'Which jets?\nLight, midsize and heavy jets.\n\nBooking time\nMost trips can be arranged within a day.'
  AND NOT EXISTS (SELECT 1 FROM public.wa_knowledge WHERE brand = 'charter'), 'D1 answers folded into the Database, in category order');
\i ../../../backend/migrations/172_wa_bot_database.sql
SELECT pg_temp.ok((SELECT length(bot_database) FROM public.wa_profile WHERE key = 'charter') = 97, 'D2 running again changes nothing');

-- the screen
SET ROLE authenticated;
SELECT pg_temp.as_('a');
SELECT public.api_wa_bot_save('aviation', E'  We One Aviation is in Dwarka, Delhi.\nGround classes: online and in the classroom.  ');
SELECT pg_temp.ok(public.api_wa_bot('aviation') ->> 'database' = E'We One Aviation is in Dwarka, Delhi.\nGround classes: online and in the classroom.'
  AND public.api_wa_bot('aviation') ->> 'saved_at' IS NOT NULL AND public.api_wa_bot('aviation') ->> 'saved_by' = 'Admin', 'D3 save the Database (trimmed, who and when)');
SELECT pg_temp.fails($$SELECT public.api_wa_bot_save('aviation', repeat('x', 20001))$$, '%20,000%', 'D4 size limit');
SELECT pg_temp.fails($$SELECT public.api_wa_bot_save('nope', 'x')$$, '%Unknown profile%', 'D5 unknown profile');
RESET ROLE;
SELECT public.svc_wa_unanswered('aviation', 'Do you have a hostel?', NULL) AS uq \gset
SET ROLE authenticated;
SELECT pg_temp.as_('a');
SELECT public.api_wa_bot_add('aviation', 'Do you have a hostel?', 'We help you find a PG near the institute.', :uq);
SELECT pg_temp.ok(public.api_wa_bot('aviation') ->> 'database' LIKE E'%classroom.\n\nDo you have a hostel?\nWe help you find a PG near the institute.'
  AND (public.api_wa_bot('aviation') ->> 'unanswered')::int = 0, 'D6 add an answer to the end; the question is closed');
SELECT pg_temp.fails($$SELECT public.api_wa_bot_add('aviation', 'q', ' ')$$, '%answer first%', 'D7 empty answer refused');
SELECT pg_temp.as_('c');
SELECT pg_temp.ok(public.api_wa_bot('aviation') ->> 'database' LIKE 'We One%', 'D8 viewers can read it');
SELECT pg_temp.fails($$SELECT public.api_wa_bot_save('aviation', 'hacked')$$, '%permission%', 'D9 only managers change it');
SELECT pg_temp.fails($$SELECT public.api_wa_ai_key_save('groq_key_2', 'gsk_abcdefgh123')$$, '%permission%', 'D10 only managers add keys');

-- keys: slots, labels, order of use
SELECT pg_temp.as_('a');
SELECT public.api_wa_ai_key_save('groq_key_2', 'gsk_second_key_123', 'Office account');
SELECT public.api_wa_ai_key_save('gemini_key_2', 'AIzaSecondGemini99', NULL);
SELECT pg_temp.fails($$SELECT public.api_wa_ai_key_save('groq_key_3', 'AIza_not_groq_1')$$, '%gsk_%', 'D11 a Groq key must look like one');
SELECT pg_temp.fails($$SELECT public.api_wa_ai_key_save('openai_key', 'sk-12345678')$$, '%Unknown key slot%', 'D12 unknown slots refused');
SELECT pg_temp.ok((SELECT count(*) FROM jsonb_array_elements(public.api_wa_bot('aviation') -> 'keys') x WHERE (x ->> 'saved')::boolean) >= 2
  AND (SELECT x ->> 'label' FROM jsonb_array_elements(public.api_wa_bot('aviation') -> 'keys') x WHERE x ->> 'slot' = 'groq_key_2') = 'Office account'
  AND public.api_wa_bot('aviation')::text NOT LIKE '%gsk_second%', 'D13 the screen shows saved and the label, never the key');
RESET ROLE;
SELECT pg_temp.ok((SELECT string_agg(x ->> 'slot' || ':' || (x ->> 'model'), ',') FROM jsonb_array_elements(public.svc_wa_ai_config('aviation') -> 'chain') x)
  = 'groq_key:openai/gpt-oss-120b,groq_key_2:openai/gpt-oss-120b,groq_key:llama-3.1-8b-instant,groq_key_2:llama-3.1-8b-instant,gemini_key_2:gemini-flash-latest',
  'D14 order: every Groq key on the main model, then the lighter model, then Gemini');
SELECT pg_temp.ok((public.svc_wa_ai_config('aviation') ->> 'database') LIKE 'We One%'
  AND (public.svc_wa_ai_config('aviation') ->> 'brand_name') = 'We One Aviation', 'D15 the AI gets the Database and the profile name');
SET ROLE authenticated;
SELECT pg_temp.as_('a');
SELECT public.api_wa_ai_key_remove('groq_key_2');
RESET ROLE;
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'wa_groq_key_2')
  AND (SELECT count(*) FROM jsonb_array_elements(public.svc_wa_ai_config('aviation') -> 'chain') x WHERE x ->> 'slot' = 'groq_key_2') = 0
  AND NOT (SELECT ai_key_labels ? 'groq_key_2' FROM public.wa_settings WHERE id), 'D16 remove a key: gone from the Vault and the chain');
SET ROLE authenticated;
SELECT pg_temp.fails($$SELECT public.svc_wa_ai_config('aviation')$$, '%permission denied%', 'D17 the keys never reach the browser');
RESET ROLE;
SELECT 'ALL DATABASE TESTS PASSED';
