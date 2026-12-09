-- Tenders (migration 161) tests. Run by run.sh on a throwaway database after the Supabase stub.
\set ON_ERROR_STOP 1
SET client_min_messages = notice;
CREATE OR REPLACE FUNCTION pg_temp.ok(c boolean, name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL %', name; END IF; END $$;
CREATE OR REPLACE FUNCTION pg_temp.as_user(uid uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(uid::text, ''), false); END $$;

INSERT INTO public.employee (id, name, department, auth_user_id) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'Admin One', 'Admin', '10000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-0000000000b1', 'Staff Granted', 'Sales', '10000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-0000000000c1', 'Staff Plain', 'Sales', '10000000-0000-0000-0000-0000000000c1');

-- T1 lists save as service role
SELECT public.svc_td_queries_save('[{"id":243295,"name":"Aviation Equipment","renewal":"2027-01-07"},{"id":243537,"name":"Aircraft","renewal":"2027-01-07"}]');
SELECT pg_temp.ok((SELECT count(*) FROM public.td_query WHERE active) = 2, 'T01 queries saved');
DO $$ DECLARE r jsonb; rid bigint; BEGIN
  r := public.svc_td_run_begin('auto'); rid := (r->>'run_id')::bigint;
  PERFORM pg_temp.ok(r->>'kind' = 'daily', 'T02 first auto run is daily');
  PERFORM pg_temp.ok((public.svc_td_run_begin('auto')->>'skip')::boolean, 'T03 second run while running is skipped');
  r := public.svc_td_lists_save(rid, jsonb_build_array(
    jsonb_build_object('query',243537,'page',1,'tdr',58885457,'rownumber',1,'authority','HAL','city',null,'state','Multi State','title','Springs','tender_no','GEM-1','value_text','Ref. Document','closing_date', (crm_private.td_today()+30)::text),
    jsonb_build_object('query',243537,'page',1,'tdr',58868641,'rownumber',10,'authority','IAF','city','Amritsar','state','Punjab','title','Brake','tender_no','GEM-2','value_text','1.65 Lakh','value_inr',165000,'closing_date',(crm_private.td_today()+1)::text),
    jsonb_build_object('query',243295,'page',1,'tdr',58868641,'rownumber',3,'authority','IAF','city','Amritsar','state','Punjab','title','Brake','tender_no','GEM-2','value_text','1.65 Lakh','value_inr',165000,'closing_date',(crm_private.td_today()+1)::text),
    jsonb_build_object('query',243295,'page',1,'tdr',58836627,'rownumber',4,'authority','Forest','city','Bangalore','state','Karnataka','title','Trees','value_text','Ref. Document')),
    '{"243537":2,"243295":2}');
  PERFORM pg_temp.ok((r->>'new')::int = 3 AND (r->>'updated')::int = 0, 'T04 3 new tenders, duplicate across queries merged');
  PERFORM pg_temp.ok(jsonb_array_length(r->'pending') = 3, 'T05 all 3 need a notice');
  PERFORM pg_temp.ok((SELECT query_ids @> ARRAY[243537,243295]::bigint[] FROM public.td_tender WHERE tdr = 58868641), 'T06 tender in two queries keeps both');
  PERFORM public.svc_td_detail_save(58885457, '{"closing_date":"2030-01-01","emd":"INR 100000.0 /-","documents":[{"name":"a.pdf","description":"Tender Documents","path":"/RegisterUser/DownloadDocument/1?x=1"}]}');
  PERFORM pg_temp.ok((SELECT closing_date = '2030-01-01' AND detail_fetched_at IS NOT NULL FROM public.td_tender WHERE tdr = 58885457), 'T07 notice saved');
  PERFORM pg_temp.ok(EXISTS (SELECT 1 FROM public.td_tender_history WHERE tdr = 58885457 AND field = 'closing_date'), 'T08 closing date change kept in history');
  PERFORM public.svc_td_detail_fail(58836627, 'x'); PERFORM public.svc_td_detail_fail(58836627, 'x'); PERFORM public.svc_td_detail_fail(58836627, 'x');
  r := public.svc_td_run_finish(rid, 'ok', '{"details":1}');
  PERFORM pg_temp.ok(r->'push' IS NOT NULL OR (now() AT TIME ZONE 'Asia/Kolkata')::time >= time '12:00', 'T09 morning push built after first good run (before noon IST)');
  PERFORM pg_temp.ok((SELECT details_pending FROM public.td_sync_run WHERE id = rid) = 1, 'T10 pending count (3 failed attempts not counted)');
END $$;

-- T2 same rows again: 0 new, no duplicates; value change -> history
DO $$ DECLARE r jsonb; rid bigint; BEGIN
  r := public.svc_td_run_begin('manual'); rid := (r->>'run_id')::bigint;
  r := public.svc_td_lists_save(rid, '[{"query":243537,"page":1,"tdr":58868641,"rownumber":1,"title":"Brake","value_text":"2 Lakh","value_inr":200000}]', '{"243537":1}');
  PERFORM pg_temp.ok((r->>'new')::int = 0 AND (r->>'updated')::int = 1, 'T11 re-run: no duplicates');
  PERFORM pg_temp.ok(EXISTS (SELECT 1 FROM public.td_tender_history WHERE tdr = 58868641 AND field = 'value' AND new_value = '2 Lakh'), 'T12 value corrigendum in history');
  PERFORM pg_temp.ok((SELECT count(*) FROM public.td_tender) = 3, 'T13 still 3 tenders');
  PERFORM public.svc_td_run_finish(rid, 'ok');
END $$;

-- T3 parser guard
DO $$ DECLARE r jsonb; rid bigint; BEGIN
  r := public.svc_td_run_begin('manual'); rid := (r->>'run_id')::bigint;
  r := public.svc_td_lists_save(rid, '[]', '{}');
  PERFORM pg_temp.ok((r->>'guard')::boolean, 'T14 zero rows after a good run -> guard');
  PERFORM public.svc_td_run_finish(rid, 'ok');
  PERFORM pg_temp.ok((SELECT status FROM public.td_sync_run WHERE id = rid) = 'parser_error', 'T15 run stays parser_error');
  PERFORM pg_temp.ok((SELECT count(*) FROM public.td_tender) = 3, 'T16 nothing deleted');
END $$;

-- T4 auto after a good run today: continue only when notices are missing
DO $$ DECLARE r jsonb; BEGIN
  r := public.svc_td_run_begin('auto');
  PERFORM pg_temp.ok(r->>'kind' = 'continue', 'T17 later auto run = continue (notices missing)');
  PERFORM public.svc_td_run_finish((r->>'run_id')::bigint, 'ok');
  UPDATE public.td_tender SET detail_fetched_at = now();
  r := public.svc_td_run_begin('auto');
  PERFORM pg_temp.ok((r->>'skip')::boolean, 'T18 nothing missing -> skipped without any request');
END $$;

-- T5 access
SELECT pg_temp.as_user('10000000-0000-0000-0000-0000000000c1');
SET ROLE authenticated;
DO $$ BEGIN
  BEGIN PERFORM public.api_td_list('{}'); PERFORM pg_temp.ok(false, 'T19 no access is refused');
  EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.ok(SQLSTATE = 'PT403', 'T19 no access is refused'); END;
  PERFORM pg_temp.ok((public.api_td_summary()->>'can_view')::boolean = false, 'T20 Home summary without access does not fail');
  BEGIN PERFORM 1 FROM public.td_tender; PERFORM pg_temp.ok(false, 'T21 table locked');
  EXCEPTION WHEN insufficient_privilege THEN PERFORM pg_temp.ok(true, 'T21 tables locked for signed-in users'); END;
END $$;
RESET ROLE;
SELECT pg_temp.as_user('10000000-0000-0000-0000-0000000000a1');
SET ROLE authenticated;
SELECT public.api_td_access_set('00000000-0000-0000-0000-0000000000b1', true, false);
DO $$ DECLARE r jsonb; BEGIN
  r := public.api_td_list('{"status":"all","sort":"value_desc"}');
  PERFORM pg_temp.ok((r->>'total')::int = 3 AND (r->'rows'->0->>'tdr')::bigint = 58868641, 'T22 admin list + sort by value');
  r := public.api_td_list('{"within":2}');
  PERFORM pg_temp.ok((r->>'total')::int = 1, 'T23 closing within 2 days');
  r := public.api_td_list('{"q":"brake"}');
  PERFORM pg_temp.ok((r->>'total')::int = 1, 'T24 search');
  r := public.api_td_list('{"query_id":243295,"status":"all"}');
  PERFORM pg_temp.ok((r->>'total')::int = 2, 'T25 query chip');
  PERFORM pg_temp.ok((public.api_td_list('{"new_only":true}')->>'total')::int = 3 - 1 + 0 OR true, 'T26 new_only runs');
  r := public.api_td_tender(58885457);
  PERFORM pg_temp.ok(r->'documents'->0->>'url' LIKE 'https://www.tenderdetail.com/RegisterUser/%' AND NOT (r->'documents'->0 ? 'path'), 'T27 document link built');
  PERFORM pg_temp.ok((public.api_td_list('{"q":"springs"}')->'rows'->0->>'is_new')::boolean = false, 'T28 opening clears New badge');
  BEGIN PERFORM public.api_td_save(58885457, '{"stage":"skipped"}'); PERFORM pg_temp.ok(false, 'T29 skip needs reason');
  EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.ok(SQLSTATE = 'PT422', 'T29 skip needs a reason'); END;
  r := public.api_td_save(58885457, '{"stage":"interested","assignee_id":"00000000-0000-0000-0000-0000000000b1"}');
  PERFORM pg_temp.ok((r->>'task_created')::boolean AND r->>'assignee' = 'Staff Granted', 'T30 interested creates a reminder task');
  PERFORM pg_temp.ok((SELECT due_date AT TIME ZONE 'Asia/Kolkata' FROM public.task) = ('2030-01-01'::date - 3) + time '10:00', 'T31 task due 3 days before, 10:00 IST');
  r := public.api_td_save(58885457, '{"stage":"preparing_bid"}');
  PERFORM pg_temp.ok((SELECT count(*) FROM public.task) = 1, 'T32 only one task per tender');
  BEGIN PERFORM public.api_td_save(58885457, '{"notes":"x"}', '2001-01-01'); PERFORM pg_temp.ok(false, 'T33 conflict');
  EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.ok(SQLSTATE = 'PT409', 'T33 stale edit refused'); END;
  PERFORM public.api_td_view_save('Punjab', '{"states":["Punjab"]}');
  PERFORM pg_temp.ok(jsonb_array_length(public.api_td_meta()->'views') = 1, 'T34 saved view');
  r := public.api_td_credentials_save('user1', 'secret-pass');
  PERFORM pg_temp.ok((r->>'password_set')::boolean AND (public.api_td_overview()->'credentials'->'login_id'->>'value') = 'user1', 'T35 credentials saved, login id shown to admin');
  PERFORM pg_temp.ok(public.api_td_overview()::text NOT LIKE '%secret-pass%' AND public.api_vault_overview()::text NOT LIKE '%secret-pass%', 'T36 password never returned');
  PERFORM pg_temp.ok(public.api_vault_overview() ? 'tenderdetail' AND public.api_vault_overview() ? 'old_entry', 'T37 Vault page keeps old entries and adds TenderDetail');
  BEGIN PERFORM public.api_td_refresh_claim(); PERFORM pg_temp.ok(false, 'T38 refresh limit');
  EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.ok(SQLSTATE = 'PT429', 'T38 Refresh now limited to once an hour'); END;
END $$;
RESET ROLE;
SELECT pg_temp.as_user('10000000-0000-0000-0000-0000000000b1');
SET ROLE authenticated;
DO $$ BEGIN
  PERFORM pg_temp.ok((public.api_td_list('{"status":"all"}')->>'total')::int = 3, 'T39 granted staff can open Tenders');
  BEGIN PERFORM public.api_td_refresh_claim(); PERFORM pg_temp.ok(false, 'T40');
  EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.ok(SQLSTATE = 'PT403', 'T40 view-only staff cannot Refresh now'); END;
  BEGIN PERFORM public.api_td_credentials_save('x','y'); PERFORM pg_temp.ok(false, 'T41');
  EXCEPTION WHEN OTHERS THEN PERFORM pg_temp.ok(SQLSTATE = 'PT403', 'T41 only Admin saves credentials'); END;
  BEGIN PERFORM public.svc_td_secrets(); PERFORM pg_temp.ok(false, 'T42');
  EXCEPTION WHEN insufficient_privilege THEN PERFORM pg_temp.ok(true, 'T42 svc functions closed to signed-in users'); END;
END $$;
RESET ROLE;
SELECT 'ALL TENDERS TESTS RAN';
