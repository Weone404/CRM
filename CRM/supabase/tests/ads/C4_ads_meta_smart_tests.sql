-- 164: money split, tired reels, lead pre-grade (SM01-SM14). Runs after C1_ (pg_temp.ok / fails / as_ / acct from 10_ and A2_).
RESET ROLE;
UPDATE public.ads_meta_object SET status = 'PAUSED' WHERE level = 'ad';
DELETE FROM public.ads_meta_action WHERE status IN ('pending', 'approved', 'executing');
INSERT INTO public.ads_meta_object (account_id, level, external_id, campaign_ext, adset_ext, name, status) VALUES
  (pg_temp.acct(), 'campaign', '73021', NULL, NULL, 'Smart campaign', 'ACTIVE'),
  (pg_temp.acct(), 'adset', '83021', '73021', NULL, 'Set A', 'ACTIVE'),
  (pg_temp.acct(), 'adset', '83022', '73021', NULL, 'Set B', 'ACTIVE'),
  (pg_temp.acct(), 'ad', '93021', '73021', '83021', 'Winner reel', 'ACTIVE'),
  (pg_temp.acct(), 'ad', '93022', '73021', '83021', 'Weak reel', 'ACTIVE'),
  (pg_temp.acct(), 'ad', '93023', '73021', '83022', 'Middle reel', 'ACTIVE')
ON CONFLICT (level, external_id) DO UPDATE SET status = EXCLUDED.status, campaign_ext = EXCLUDED.campaign_ext, adset_ext = EXCLUDED.adset_ext;
INSERT INTO public.ads_meta_ad_day (account_id, ad_ext, adset_ext, campaign_ext, day, spend, leads, impressions, link_clicks)
SELECT pg_temp.acct(), v.ad, v.s, '73021', (now() AT TIME ZONE 'Asia/Kolkata')::date - d, v.spend, CASE WHEN v.ad = '93021' AND d = 1 THEN v.leads + 1 ELSE v.leads END, 1000, 20
  FROM (VALUES ('93021', '83021', 100, 4, 5), ('93022', '83021', 100, 1, 5), ('93023', '83022', 120, 4, 7)) v(ad, s, spend, leads, days),
       LATERAL generate_series(1, v.days) d
ON CONFLICT (ad_ext, day) DO UPDATE SET spend = EXCLUDED.spend, leads = EXCLUDED.leads, impressions = EXCLUDED.impressions, link_clicks = EXCLUDED.link_clicks;
DO $$
DECLARE a text; i int; k int := 0; lid uuid;
BEGIN
  FOREACH a IN ARRAY ARRAY['93021', '93022', '93023'] LOOP
    FOR i IN 1..6 LOOP
      k := k + 1; lid := gen_random_uuid();
      INSERT INTO public.ads_lead (id, pipeline, name, phone_e164, stage, first_response_at, created_at)
      VALUES (lid, 'pilot_training', 'Smart ' || k, '+9197' || lpad(k::text, 8, '0'), 'contacted', now() - interval '2 days', now() - interval '3 days');
      INSERT INTO public.ads_meta_lead_archive (external_id, source, created_time, ad_id, campaign_id, ads_lead_id)
      VALUES ('78' || lpad(k::text, 8, '0'), 'crm', now() - interval '3 days', a, '73021', lid);
    END LOOP;
  END LOOP;
END $$;

SELECT pg_temp.ok((SELECT NOT (s->>'by_good')::boolean AND (SELECT (x->>'measure')::int FROM jsonb_array_elements(s->'ads') x WHERE x->>'ad_id' = '93022') = 100
                     AND (SELECT (x->>'judged')::boolean FROM jsonb_array_elements(s->'ads') x WHERE x->>'ad_id' = '93021')
                     FROM (SELECT crm_private.ads_meta_smart_facts() s) z),
  'SM01 with too few graded leads, reels are compared on cost per lead; a reel with Rs 300, 5 called leads and 3 days is judged');
SELECT pg_temp.ok(crm_private.ads_meta_allocate() = 'paused the weakest reel', 'SM02 the weakest reel (4x the best) is paused');
SELECT pg_temp.ok((SELECT a.status = 'approved' AND a.auto AND a.source = 'allocator' AND a.kind = 'pause' AND a.object_id = '93022'
                     FROM public.ads_meta_action a WHERE a.id = (SELECT max(action_id) FROM public.ads_meta_alloc_log)),
  'SM03 the change runs on its own (approved, automatic), logged with its reason');
SELECT pg_temp.ok(crm_private.ads_meta_allocate() LIKE 'waiting%', 'SM04 nothing else happens during the cool-down');
-- the pause went through; 4 days later the two ad sets are compared
UPDATE public.ads_meta_action SET status = 'done' WHERE source = 'allocator';
UPDATE public.ads_meta_object SET status = 'PAUSED' WHERE external_id = '93022';
UPDATE public.ads_meta_alloc_log SET created_at = now() - interval '4 days';
SELECT pg_temp.ok(crm_private.ads_meta_allocate() LIKE 'no change%', 'SM05 without a known campaign budget no money is moved');
INSERT INTO public.ads_meta_action (level, object_id, object_name, kind, params, reason, source, status, after)
VALUES ('campaign', '73021', 'Smart campaign', 'campaign_budget', '{"daily": 150}', 'test', 'user', 'done', '{"daily_budget": 150}');
SELECT pg_temp.ok(crm_private.ads_meta_allocate() = 'capped the weaker ad set', 'SM06 the weaker ad set (1.26x) is capped, not paused');
SELECT pg_temp.ok((SELECT a.kind = 'campaign_budget' AND (a.params->>'daily')::int = 150 AND a.params->'limits'->0->>'adset_id' = '83022'
                     AND (a.params->'limits'->0->>'max')::int = 96 FROM public.ads_meta_action a WHERE a.id = (SELECT max(action_id) FROM public.ads_meta_alloc_log)),
  'SM07 the cap is 20% under its Rs 120 a day, the total stays Rs 150');
SELECT set_config('sm.cap', (SELECT max(id)::text FROM public.ads_meta_alloc_log WHERE kind = 'cap'), false);
SELECT pg_temp.as_('d'); SET ROLE authenticated;
SELECT pg_temp.ok(public.api_ads_meta_alloc_undo(current_setting('sm.cap')::bigint)->>'ok' = 'true', 'SM08 the owner can undo a change before it runs');
SELECT pg_temp.fails(format('SELECT public.api_ads_meta_alloc_undo(%s)', current_setting('sm.cap')), '%already%', 'SM09 an undo cannot be done twice');
SELECT pg_temp.ok((SELECT s ? 'log' AND s ? 'teach' AND s ? 'pregrade' AND (s->'reels'->'93021'->>'judged')::boolean FROM (SELECT public.api_ads_meta_smart() s) z),
  'SM10 the screen gets the log, the reels'' measures, the grading and the Meta learning count');
RESET ROLE;
SELECT pg_temp.ok((SELECT status = 'cancelled' FROM public.ads_meta_action WHERE id = (SELECT action_id FROM public.ads_meta_alloc_log WHERE kind = 'cap' ORDER BY id DESC LIMIT 1)),
  'SM11 the undone cap is cancelled and never sent');
-- a tired reel: cost per lead doubled and fewer clicks in the last 7 days
INSERT INTO public.ads_meta_object (account_id, level, external_id, campaign_ext, adset_ext, name, status)
VALUES (pg_temp.acct(), 'ad', '93031', '73021', '83021', 'Tired reel', 'ACTIVE') ON CONFLICT (level, external_id) DO UPDATE SET status = 'ACTIVE';
INSERT INTO public.ads_meta_ad_day (account_id, ad_ext, adset_ext, campaign_ext, day, spend, leads, impressions, link_clicks)
SELECT pg_temp.acct(), '93031', '83021', '73021', (now() AT TIME ZONE 'Asia/Kolkata')::date - d, 50, CASE WHEN d > 7 THEN 1 ELSE 0 END + CASE WHEN d IN (2, 5, 9, 12) THEN 1 ELSE 0 END, 1000,
       CASE WHEN d > 7 THEN 30 ELSE 10 END
  FROM generate_series(1, 14) d ON CONFLICT (ad_ext, day) DO UPDATE SET spend = EXCLUDED.spend, leads = EXCLUDED.leads, impressions = EXCLUDED.impressions, link_clicks = EXCLUDED.link_clicks;
SELECT set_config('sm.fat', crm_private.ads_meta_fatigue_tick()::text, false);
SELECT pg_temp.ok(current_setting('sm.fat') = '1' AND EXISTS (SELECT 1 FROM public.content_item WHERE brief->>'refresh_of' = '93031' AND status = 'planned' AND kind = 'ad_video'),
  'SM12 a tired reel gets a fresh reel queued for Reel Studio');
SELECT pg_temp.ok(crm_private.ads_meta_fatigue_tick() = 0, 'SM13 only one fresh reel per tired reel in 14 days');
-- lead pre-grade from the form answers (a form the CRM does not know: the answers carry their own text)
INSERT INTO public.ads_lead (id, pipeline, name, phone_e164, stage, created_at) VALUES
  ('5b000000-0000-0000-0000-000000000164', 'pilot_training', 'Grade A', '+919811400164', 'lead_created', now()),
  ('5b000000-0000-0000-0000-000000000165', 'pilot_training', 'Grade B', '+919811400165', 'lead_created', now()),
  ('5b000000-0000-0000-0000-000000000166', 'pilot_training', 'Grade C', '+919811400166', 'lead_created', now()),
  ('5b000000-0000-0000-0000-000000000167', 'pilot_training', 'Grade D', '+919811400167', 'lead_created', now()) ON CONFLICT (id) DO NOTHING;
INSERT INTO public.ads_enquiry (received_at, idempotency_key, pipeline, channel, name, phone_raw, phone_e164, reported_first_touch, quality, quality_reasons, dedup_result, ads_lead_id, result, payload_extra) VALUES
  (now(), 'c4-1', 'pilot_training', 'ads', 'Grade A', '+919811400164', '+919811400164', '{"form_id": "999"}', 'ok', '{}', 'new_contact', '5b000000-0000-0000-0000-000000000164', '{"status": "created"}',
   '{"meta_answers": {"who_is_filling_this_form?": "student_(18+)", "class_12_status?": "passed_with_physics_&_maths", "when_do_you_want_to_start?": "within_1_month", "how_do_you_plan_to_fund_the_training?": "family_funded"}}'),
  (now(), 'c4-2', 'pilot_training', 'ads', 'Grade B', '+919811400165', '+919811400165', '{"form_id": "999"}', 'ok', '{}', 'new_contact', '5b000000-0000-0000-0000-000000000165', '{"status": "created"}',
   '{"meta_answers": {"class_12_status?": "passed_with_other_subjects", "when_do_you_want_to_start?": "within_1_month"}}'),
  (now(), 'c4-3', 'pilot_training', 'ads', 'Grade C', '+919811400166', '+919811400166', '{"form_id": "999"}', 'ok', '{}', 'new_contact', '5b000000-0000-0000-0000-000000000166', '{"status": "created"}',
   '{"meta_answers": {"class_12_status?": "graduate", "when_do_you_want_to_start?": "just_exploring"}}'),
  (now(), 'c4-4', 'pilot_training', 'ads', 'Grade D', '+919811400167', '+919811400167', '{"form_id": "999"}', 'ok', '{}', 'new_contact', '5b000000-0000-0000-0000-000000000167', '{"status": "created"}',
   '{"meta_answers": {"class_12_status?": "passed_with_physics_&_maths", "when_do_you_want_to_start?": "in_1-3_months", "how_do_you_plan_to_fund_the_training?": "still_working_it_out"}}')
ON CONFLICT (idempotency_key) DO NOTHING;
SELECT pg_temp.ok((SELECT string_agg(pregrade->>'grade', ',' ORDER BY phone_e164) FROM public.ads_lead WHERE phone_e164 IN ('+919811400164', '+919811400165', '+919811400166', '+919811400167'))
  = 'likely_qualified,nios_route,exploring,needs_check', 'SM14 pre-grades: likely qualified, NIOS route, just exploring, needs a check (funding)');
SELECT pg_temp.ok((SELECT pregrade->'prefill'->>'pcm' = 'Yes' AND pregrade->'prefill'->>'age' = 'Yes' AND pregrade->'prefill'->>'course' = 'CPL'
                     FROM public.ads_lead WHERE phone_e164 = '+919811400164'), 'SM15 the Qualified form comes pre-filled from the answers');
\echo ALL ADS META 164 TESTS PASSED
