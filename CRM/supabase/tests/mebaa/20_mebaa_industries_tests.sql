-- MEBAA industries (migration 160 + seed 160b) SQL tests. Run by run.sh on a throwaway database.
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
CREATE OR REPLACE FUNCTION pg_temp.co(n int) RETURNS public.mebaa_companies LANGUAGE sql SECURITY DEFINER AS $$ SELECT * FROM public.mebaa_companies WHERE list_no = n $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO authenticated, anon, service_role;
SET client_min_messages = notice;

INSERT INTO public.employee (id, name, department, auth_user_id) VALUES
  ('00000000-0000-0000-0000-00000000000a', 'Admin', 'Admin', '10000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-00000000000b', 'Desk', 'Sales', '10000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-00000000000c', 'Manager', 'Sales', '10000000-0000-0000-0000-00000000000c'),
  ('00000000-0000-0000-0000-00000000000d', 'Outsider', 'IT', '10000000-0000-0000-0000-00000000000d');

-- ---------------------------------------------------------------- data
SELECT pg_temp.ok((SELECT count(*) FROM public.mebaa_industries) = 45, 'I01 45 industries, seeded once after running 160/160b twice');
SELECT pg_temp.ok((SELECT count(*) FROM public.mebaa_companies) = 262 AND (SELECT max(list_no) FROM public.mebaa_companies) = 262, 'I02 128 + 134 exhibitors = 262 companies, no duplicates');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM public.mebaa_companies WHERE industry IS NULL), 'I03 every company has an industry');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM public.mebaa_companies WHERE country ILIKE 'India' OR company ILIKE '%FlyVanta%' OR company ILIKE '%Gandhi Automations%'), 'I04 no Indian companies');
SELECT pg_temp.ok((SELECT count(*) FROM public.mebaa_companies WHERE exhibitor) = 163, 'I05 163 official exhibitors marked (29 already in the list + 134 new)');
SELECT pg_temp.ok((pg_temp.co(1)).stand = 'A22, A23' AND (pg_temp.co(1)).industry = 'oem' AND (pg_temp.co(73)).industry = 'training'
  AND (pg_temp.co(127)).industry = 'regulator' AND (pg_temp.co(84)).industry = 'leasing' AND (pg_temp.co(91)).industry = 'broker_ins',
  'I06 existing companies mapped to the right industry, stands filled from the exhibitor list');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM public.mebaa_companies WHERE list_no <= 128 AND industry = 'other'), 'I07 none of the original 128 fell back to Other');
SELECT pg_temp.ok((pg_temp.co(1)).body LIKE 'Dear Gulfstream Aerospace Team%' AND (pg_temp.co(1)).subject NOT LIKE '%{c}%', 'I08 original emails left as they were');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM public.mebaa_companies WHERE list_no > 128 AND (
      body NOT LIKE 'Dear ' || company || ' Team,%' OR body LIKE '%{c}%' OR subject LIKE '%{c}%' OR body NOT LIKE '%Warm regards,%Capt. Nitin Rana%'
      OR body NOT LIKE '%MEBAA Show 2026%' OR subject NOT LIKE '%' || company || '%')), 'I09 new emails are complete: name, offer, meeting line, signature');
SELECT pg_temp.ok((SELECT body FROM public.mebaa_companies WHERE company = 'Duncan Aviation') LIKE '%(stand 593)%CAR-145%'
  AND (SELECT body FROM public.mebaa_companies WHERE company = 'Action Aviation') NOT LIKE '%(stand%', 'I10 stand quoted only when it is a real stand number');
SELECT pg_temp.ok((SELECT count(*) FROM public.mebaa_companies WHERE NOT industry_checked AND note LIKE 'Industry guessed%') > 0
  AND NOT EXISTS (SELECT 1 FROM public.mebaa_companies WHERE list_no <= 128 AND NOT industry_checked), 'I11 guessed industries flagged for checking');
SELECT pg_temp.ok(NOT has_table_privilege('authenticated', 'public.mebaa_industries', 'SELECT'), 'I12 industries table closed to the browser');

-- ---------------------------------------------------------------- access
SET ROLE authenticated;
SELECT pg_temp.as_('d');
SELECT pg_temp.fails('SELECT public.api_mebaa_industries()', '%do not have access to MEBAA%', 'I20 non-granted staff cannot read templates');
SELECT pg_temp.as_('a');
SELECT public.api_mebaa_access_set('00000000-0000-0000-0000-00000000000b', true, false);
SELECT public.api_mebaa_access_set('00000000-0000-0000-0000-00000000000c', true, true);
SELECT pg_temp.as_('b');
SELECT pg_temp.ok(jsonb_array_length(public.api_mebaa_board() -> 'industries') = 45
  AND public.api_mebaa_board() -> 'companies' -> 0 ? 'industry' AND public.api_mebaa_board() -> 'companies' -> 0 ? 'exhibitor', 'I21 board carries industries and the new fields');
SELECT pg_temp.ok((SELECT (e ->> 'companies')::int FROM jsonb_array_elements(public.api_mebaa_industries()) e WHERE e ->> 'key' = 'oem') >= 10, 'I22 industry list counts companies');
SELECT pg_temp.ok(public.api_mebaa_company_save(pg_temp.cid(200), '{"industry": "mro", "country": " Spain ", "website": "https://x.example"}') ->> 'industry' = 'mro'
  AND (pg_temp.co(200)).industry_checked AND (pg_temp.co(200)).country = 'Spain', 'I23 staff can set industry, country and website; industry becomes checked');
SELECT pg_temp.fails(format('SELECT public.api_mebaa_company_save(%s, ''{"industry": "nope"}'')', pg_temp.cid(200)), '%Unknown industry%', 'I24 unknown industry refused');
SELECT pg_temp.fails(format('SELECT public.api_mebaa_draft(%s)', pg_temp.cid(1)), '%permission%', 'I25 view-only cannot draft emails');
SELECT pg_temp.fails('SELECT public.api_mebaa_industry_save(''mro'', ''{"offer": "x"}'')', '%permission%', 'I26 view-only cannot edit templates');
SELECT pg_temp.as_('c');
SELECT pg_temp.ok(public.api_mebaa_draft(pg_temp.cid(84)) ->> 'body' LIKE 'Dear Avolon Team,%Ahead of MEBAA Show 2026%GIFT City%Warm regards,%'
  AND public.api_mebaa_draft(pg_temp.cid(84)) ->> 'subject' = 'Avolon in India: technical, regulatory and setup support – MEBAA 2026', 'I27 draft for a non-exhibitor uses the right template');
SELECT pg_temp.ok(public.api_mebaa_draft(pg_temp.cid(84), 'legal') ->> 'industry' = 'legal' AND (pg_temp.co(84)).body LIKE 'Dear Avolon%'
  AND (pg_temp.co(84)).industry = 'leasing', 'I28 previewing another industry saves nothing');
SELECT public.api_mebaa_industry_save('mro', '{"offer": " New MRO offer ", "bullets": ["One {c}", " Two "]}');
SELECT pg_temp.ok(public.api_mebaa_draft(pg_temp.cid(12)) ->> 'body' LIKE E'%• One Lufthansa Technik\n• Two\n%', 'I29 edited template is used, {c} replaced, lines trimmed');
SELECT pg_temp.fails('SELECT public.api_mebaa_industry_save(''mro'', ''{"bullets": "x"}'')', '%list of lines%', 'I30 points must be a list');
SELECT pg_temp.fails('SELECT public.api_mebaa_industry_save(''mro'', ''{"subject": "  "}'')', '%cannot be empty%', 'I31 empty subject refused');
SELECT pg_temp.fails('SELECT public.api_mebaa_industry_save(''mro'', ''{"label": "x"}'')', '%Unknown field%', 'I32 label and tier are fixed');
SELECT pg_temp.fails('SELECT public.api_mebaa_industry_save(''zzz'', ''{"offer": "x"}'')', '%not found%', 'I33 unknown industry key');
SELECT pg_temp.ok(public.api_mebaa_industry_save('regulator', '{"experience": ""}') ->> 'key' = 'regulator'
  AND public.api_mebaa_draft(pg_temp.cid(127)) ->> 'body' NOT LIKE E'%\n\n\n\n%', 'I34 empty experience line leaves no gap');
RESET ROLE;
SELECT pg_temp.fails('SET ROLE anon; SELECT public.api_mebaa_industries()', '%permission denied%', 'I35 anon cannot call');
RESET ROLE;
SELECT pg_temp.fails('SET ROLE authenticated; SELECT crm_private.mebaa_compose(''a'', ''mro'', ''1'', true)', '%permission denied%', 'I36 compose is private');
RESET ROLE;
SELECT 'ALL MEBAA INDUSTRY TESTS PASSED';
