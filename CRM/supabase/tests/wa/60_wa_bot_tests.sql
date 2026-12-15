-- Bot brain (migration 171). Run by run.sh after the profile tests.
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

-- existing answers stay approved; a website draft waits
SELECT pg_temp.ok((SELECT bool_and(status = 'approved') FROM public.wa_knowledge), 'B1 answers from before are approved');
SET ROLE authenticated;
SELECT pg_temp.as_('a');
SELECT public.api_wa_knowledge_save('{"brand": "aviation", "title": "CPL who can apply", "content": "10+2 with Physics and Maths.",
  "category": "Eligibility", "status": "draft", "source": "website", "questions": ["Who can do CPL?", " ", "who can do cpl?"]}') \gset kd_
SELECT public.api_wa_knowledge_save('{"brand": "aviation", "title": "Location", "content": "Our office is in Delhi.", "category": "Location"}') \gset ka_
RESET ROLE;
SELECT pg_temp.ok((SELECT status = 'draft' AND source = 'website' AND category = 'Eligibility' AND cardinality(questions) = 2
                     FROM public.wa_knowledge WHERE title = 'CPL who can apply'), 'B2 draft saved with category and example questions');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.svc_wa_ai_config('aviation') -> 'knowledge') x WHERE x ->> 'title' = 'CPL who can apply')
  AND EXISTS (SELECT 1 FROM jsonb_array_elements(public.svc_wa_ai_config('aviation') -> 'knowledge') x WHERE x ->> 'title' = 'Location')
  AND EXISTS (SELECT 1 FROM jsonb_array_elements(public.svc_wa_ai_config('aviation', true) -> 'knowledge') x WHERE x ->> 'title' = 'CPL who can apply'),
  'B3 the AI reads approved answers only; the test chat may add drafts');
SELECT pg_temp.ok(jsonb_array_length(public.svc_wa_ai_config('charter') -> 'knowledge') = 0, 'B4 each profile has its own answers');

-- unanswered questions: grouped, counted, closed by an answer
SELECT public.svc_wa_unanswered('aviation', 'Do you give hostel?', NULL);
SELECT public.svc_wa_unanswered('aviation', 'do you give  HOSTEL', NULL);
SELECT public.svc_wa_unanswered('aviation', 'ok', NULL);
SELECT public.svc_wa_unanswered('nope', 'Is there a hostel', NULL);
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_unanswered) = 1 AND (SELECT asked FROM public.wa_unanswered) = 2,
  'B5 same question in other case or spacing counted once; "ok" and unknown profiles ignored');
SELECT public.svc_wa_unanswered('aviation', 'साइंस के बिना पायलट बन सकते हैं?', NULL);
SELECT pg_temp.ok((SELECT count(*) FROM public.wa_unanswered) = 2, 'B6 Hindi questions kept');
SELECT id AS hostel_id FROM public.wa_unanswered WHERE qkey LIKE 'do you give%' \gset
SET ROLE authenticated;
SELECT pg_temp.as_('c');
SELECT pg_temp.ok(jsonb_array_length(public.api_wa_unanswered('aviation')) = 2
  AND (public.api_wa_unanswered('aviation') -> 0 ->> 'asked')::int = 2, 'B7 viewers see the list, most asked first');
SELECT pg_temp.fails($$SELECT public.api_wa_knowledge_save('{"title": "x1", "content": "y1"}')$$, '%permission%', 'B8 only managers change answers');
SELECT pg_temp.as_('a');
SELECT public.api_wa_knowledge_save(jsonb_build_object('title', 'Hostel', 'content', 'We help you find a PG near the institute.', 'category', 'Admissions',
  'source', 'inbox', 'unanswered_id', :hostel_id));
SELECT pg_temp.ok(jsonb_array_length(public.api_wa_unanswered('aviation')) = 1, 'B9 answering closes the question');
SELECT public.api_wa_knowledge_save('{"title": "Science", "content": "Physics and Maths in 12th are needed; NIOS works.", "questions": ["साइंस के बिना पायलट बन सकते हैं"]}');
SELECT pg_temp.ok(jsonb_array_length(public.api_wa_unanswered('aviation')) = 0, 'B10 an example question that matches closes it too');
RESET ROLE;
SELECT public.svc_wa_unanswered('aviation', 'Do you give hostel?', NULL);
SELECT pg_temp.ok((SELECT state FROM public.wa_unanswered WHERE qkey LIKE 'do you give%') = 'open', 'B11 asked again and still not answered: back on the list');
SET ROLE authenticated;
SELECT pg_temp.as_('a');
SELECT public.api_wa_unanswered_set(:hostel_id, 'ignored');
SELECT pg_temp.ok(jsonb_array_length(public.api_wa_unanswered('aviation')) = 0, 'B12 ignore hides it');
SELECT pg_temp.ok(public.api_wa_knowledge_approve(ARRAY[:'kd_api_wa_knowledge_save'::uuid]) = 1, 'B13 approve a draft');
SELECT pg_temp.ok((public.api_wa_knowledge('aviation') ->> 'unanswered')::int = 0
  AND (SELECT count(*) FROM jsonb_array_elements(public.api_wa_knowledge('aviation') -> 'items') x WHERE x ->> 'brand' = 'aviation') >= 4
  AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.api_wa_knowledge('aviation') -> 'items') x WHERE x ->> 'brand' <> 'aviation'), 'B14 knowledge screen per profile');
RESET ROLE;
SELECT public.svc_wa_knowledge_used(ARRAY[:'ka_api_wa_knowledge_save'::uuid]);
SELECT pg_temp.ok((SELECT used_count = 1 AND last_used_at IS NOT NULL FROM public.wa_knowledge WHERE id = :'ka_api_wa_knowledge_save'::uuid), 'B15 usage counted');

-- saved replies: anyone with WhatsApp access
SET ROLE authenticated;
SELECT pg_temp.as_('c');
SELECT public.api_wa_saved_reply_save('{"brand": "aviation", "title": "Address", "body": "We One Aviation, Delhi."}') \gset sr_
SELECT pg_temp.ok(public.api_wa_saved_replies('aviation') -> 0 ->> 'title' = 'Address' AND jsonb_array_length(public.api_wa_saved_replies('charter')) = 0,
  'B16 saved replies per profile');
SELECT public.api_wa_saved_reply_delete(:'sr_api_wa_saved_reply_save'::uuid);
SELECT pg_temp.ok(jsonb_array_length(public.api_wa_saved_replies('aviation')) = 0, 'B17 delete a saved reply');
SELECT pg_temp.as_('e');
SELECT pg_temp.fails($$SELECT public.api_wa_saved_replies('aviation')$$, '%access%', 'B18 no WhatsApp access, no saved replies');
SELECT pg_temp.fails($$SELECT public.svc_wa_unanswered('aviation', 'hello there', NULL)$$, '%permission denied%', 'B19 the log is server-only');
RESET ROLE;

-- removing a template: never one in use
SELECT pg_temp.fails($$SELECT public.svc_wa_template_remove((SELECT id FROM public.wa_template WHERE name = 'weone_welcome_v2'), false)$$, '%in use%',
  'B20 a template in use cannot be removed');
SELECT pg_temp.ok((public.svc_wa_template_remove((SELECT id FROM public.wa_template WHERE name = 'weone_followup_1'), true) ->> 'name') = 'weone_followup_1'
  AND EXISTS (SELECT 1 FROM public.wa_template WHERE name = 'weone_followup_1'), 'B21 check only: nothing removed');
SELECT public.svc_wa_template_remove((SELECT id FROM public.wa_template WHERE name = 'weone_followup_1'), false);
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM public.wa_template WHERE name = 'weone_followup_1'), 'B22 an unused template is removed');
SELECT 'ALL BOT TESTS PASSED';
