-- 153: the Daily Lead Analyst (AN01-AN16). Runs after the other ADS tests (pg_temp.ok / as_ / acct from 10_ and A2_).
RESET ROLE;
UPDATE public.ads_accounts SET status = 'connected' WHERE platform = 'meta';
DELETE FROM public.ads_meta_action WHERE status IN ('pending', 'approved', 'executing');
INSERT INTO public.ads_meta_object (account_id, level, external_id, campaign_ext, adset_ext, name, status) VALUES
  (pg_temp.acct(), 'campaign', '73011', NULL, NULL, 'Analyst test campaign', 'ACTIVE'),
  (pg_temp.acct(), 'adset', '83011', '73011', NULL, 'Analyst set', 'ACTIVE'),
  (pg_temp.acct(), 'ad', '93011', '73011', '83011', 'Good reel', 'ACTIVE'),
  (pg_temp.acct(), 'ad', '93012', '73011', '83011', 'Junk reel', 'ACTIVE'),
  (pg_temp.acct(), 'ad', '93013', '73011', '83011', 'Owner paused reel', 'PAUSED')
ON CONFLICT (level, external_id) DO UPDATE SET status = EXCLUDED.status, campaign_ext = EXCLUDED.campaign_ext, adset_ext = EXCLUDED.adset_ext;
INSERT INTO public.ads_meta_ad_day (account_id, ad_ext, adset_ext, campaign_ext, day, spend, leads)
SELECT pg_temp.acct(), a, '83011', '73011', (now() AT TIME ZONE 'Asia/Kolkata')::date - d, 100, 1
  FROM unnest(ARRAY['93011', '93012']) a, generate_series(1, 5) d
ON CONFLICT (ad_ext, day) DO UPDATE SET spend = 100, leads = 1;
-- leads: 9301 -> 3 qualified, 2 not interested, 1 not called yet; 9302 -> 4 invalid, 2 not interested, 1 interested (none good)
CREATE TEMP TABLE an_l (ad text, stage text, inv text, called boolean, n int);
INSERT INTO an_l VALUES ('93011', 'qualified', NULL, true, 3), ('93011', 'lost', NULL, true, 2), ('93011', 'lead_created', NULL, false, 1),
  ('93012', 'lost', 'wrong_number', true, 4), ('93012', 'lost', NULL, true, 2), ('93012', 'interested', NULL, true, 1);
DO $$
DECLARE r record; i int; k int := 0; lid uuid;
BEGIN
  FOR r IN SELECT * FROM an_l LOOP
    FOR i IN 1..r.n LOOP
      k := k + 1; lid := gen_random_uuid();
      INSERT INTO public.ads_lead (id, pipeline, name, phone_e164, stage, invalid_reason, lost_reason, first_response_at, created_at)
      VALUES (lid, 'pilot_training', 'Analyst ' || k, '+9198' || lpad(k::text, 8, '0'), r.stage, r.inv,
              CASE WHEN r.stage = 'lost' AND r.inv IS NULL THEN 'fees too high' END,
              CASE WHEN r.called THEN now() - interval '2 days' END, now() - interval '3 days');
      INSERT INTO public.ads_meta_lead_archive (external_id, source, created_time, ad_id, campaign_id, ads_lead_id)
      VALUES ('77' || lpad(k::text, 8, '0'), 'crm', now() - interval '3 days', r.ad, '73011', lid);
    END LOOP;
  END LOOP;
END $$;

SELECT pg_temp.ok((SELECT (f->>'good')::int = 3 AND (f->>'called')::int = 5 AND (f->>'uncalled')::int = 1 AND (f->>'cost_per_good_lead')::int = 167
                     AND (f->>'spend')::numeric = 500 AND f->'lost_reasons'->>'fees too high' = '2'
                     FROM jsonb_array_elements(crm_private.ads_meta_ad_facts(28)) f WHERE f->>'ad_id' = '93011'),
  'AN01 per ad: spend, good leads (Qualified+), called vs not yet called, cost per good lead, reasons for losing');
SELECT pg_temp.ok((SELECT (f->>'good')::int = 0 AND (f->>'invalid')::int = 4 AND (f->>'wasted_pct')::int = 86 AND f->>'cost_per_good_lead' IS NULL
                     FROM jsonb_array_elements(crm_private.ads_meta_ad_facts(28)) f WHERE f->>'ad_id' = '93012'),
  'AN02 an ad whose called leads are invalid or not interested shows 86% wasted and no cost per good lead');
-- the CRM's own checks
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('pause', '93012') IS NULL, 'AN03 pausing the junk ad passes every check');
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('pause', '93011') LIKE 'not clearly worse%' OR crm_private.ads_meta_analyst_auto_check('pause', '93011') LIKE 'the other ads have no good%',
  'AN04 the better ad cannot be paused automatically');
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('activate', '93013') LIKE 'the owner paused%', 'AN05 an ad the owner paused is never switched on automatically');
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('budget', '93012') LIKE 'only pausing%', 'AN06 budgets are never changed automatically');
UPDATE public.ads_config SET value = '600' WHERE key = 'meta_analyst_min_spend';
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('pause', '93012') LIKE 'too early%', 'AN07 an ad that spent less than the minimum is too early to judge');
UPDATE public.ads_config SET value = '300' WHERE key = 'meta_analyst_min_spend';
UPDATE public.ads_meta_object SET status = 'PAUSED' WHERE external_id = '93011';
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('pause', '93012') LIKE '%last running ad%', 'AN08 the last running ad of a campaign is never paused');
UPDATE public.ads_meta_object SET status = 'ACTIVE' WHERE external_id = '93011';
UPDATE public.ads_config SET value = 'false' WHERE key = 'meta_analyst_auto';
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('pause', '93012') LIKE '%switched off%', 'AN09 with automatic changes off, nothing is automatic');
UPDATE public.ads_config SET value = 'true' WHERE key = 'meta_analyst_auto';

-- the morning tick and the queue
DELETE FROM public.ads_meta_review;
CREATE TEMP TABLE an_t1 AS SELECT crm_private.ads_meta_analyst_tick() t;
CREATE TEMP TABLE an_t2 AS SELECT crm_private.ads_meta_analyst_tick() t;
SELECT pg_temp.ok((SELECT t FROM an_t1) IS NOT NULL AND (SELECT t FROM an_t2) IS NULL
                  AND (SELECT count(*) FROM public.ads_agent_runs WHERE role = 'meta_analyst' AND status = 'queued') = 1,
  'AN10 one review a day: the tick queues one meta_analyst step and a second tick does nothing');
CREATE TEMP TABLE an_job AS SELECT public.svc_ads_agent_next2(true) j;
SELECT pg_temp.ok((SELECT j->'run'->>'role' = 'meta_analyst' AND j->'context' ? 'ads_28_days' AND j->'context' ? 'lessons'
                     AND (j->'context'->'auto_rules'->>'on')::boolean AND j->'context' ? 'call_speed' FROM an_job)
                  AND (SELECT status FROM public.ads_meta_review ORDER BY id DESC LIMIT 1) = 'running',
  'AN11 the agent gets the per-ad facts, lessons, its rules and call speed; the review shows as running');
SELECT public.svc_ads_meta_agent_finish((SELECT (j->'run'->>'id')::bigint FROM an_job), true, '{"verdict": "short"}');
SELECT pg_temp.ok((SELECT input ? 'fix_these' AND attempt = 2 FROM public.ads_agent_runs WHERE role = 'meta_analyst' AND status = 'queued')
                  AND (SELECT status FROM public.ads_meta_review ORDER BY id DESC LIMIT 1) = 'queued',
  'AN12 an answer without verdict, pros and cons is sent back with the reasons');
DROP TABLE an_job;
CREATE TEMP TABLE an_job AS SELECT public.svc_ads_agent_next2(true) j;
INSERT INTO public.ads_meta_lesson (lesson, evidence, source) VALUES ('Owner: keep the NIOS reel running all month.', '3 Dec', 'owner') ON CONFLICT DO NOTHING;
CREATE TEMP TABLE an_fin AS SELECT public.svc_ads_meta_agent_finish((SELECT (j->'run'->>'id')::bigint FROM an_job), true, jsonb_build_object(
  'verdict', 'Junk reel brings wrong numbers; Good reel brings qualified students at Rs 167 each.',
  'pros', '[{"point": "Good reel qualifies 3 of 5 called leads", "evidence": "3 qualified, Rs 500 spent"}]'::jsonb,
  'cons', '[{"point": "Junk reel: 6 of 7 called leads wasted", "evidence": "4 wrong numbers, 2 not interested"}]'::jsonb,
  'lessons_add', '[{"lesson": "Reels that name the fee early bring fewer wrong numbers.", "evidence": "Good reel vs Junk reel, 28 days"}]'::jsonb,
  'lessons_retire', jsonb_build_array((SELECT id FROM public.ads_meta_lesson WHERE source = 'owner' ORDER BY id DESC LIMIT 1)),
  'auto_action', '{"kind": "pause", "ad_id": "93012", "reason": "0 good leads from Rs 500; 86% of called leads wasted"}'::jsonb,
  'proposals', '[{"kind": "activate", "ad_id": "93013", "why": "it brought 2 qualified leads last month"}, {"title": "Call new leads within 1 hour", "why": "median 13 h", "step": "turn on phone alerts"}]'::jsonb)) f;
SELECT pg_temp.ok((SELECT a.status = 'approved' AND a.auto AND a.source = 'agent' AND a.kind = 'pause' AND a.object_id = '93012'
                     FROM public.ads_meta_action a WHERE a.id = (SELECT (f->'auto'->>'action_id')::bigint FROM an_fin)),
  'AN13 the automatic pause passes the CRM''s checks and goes to Meta at once (approved, marked automatic)');
SELECT pg_temp.ok((SELECT r.status = 'ready' AND r.lessons_added = 1 AND r.lessons_retired = 0 AND jsonb_array_length(r.proposals) = 2
                     AND (r.proposals->0->>'request_id') IS NOT NULL FROM public.ads_meta_review r ORDER BY id DESC LIMIT 1)
                  AND EXISTS (SELECT 1 FROM public.ads_meta_lesson WHERE source = 'owner' AND active)
                  AND (SELECT status FROM public.ads_meta_action WHERE object_id = '93013' AND kind = 'activate' ORDER BY id DESC LIMIT 1) = 'pending',
  'AN14 the review is ready, its lesson kept, the owner''s lesson never retired, and switching on the owner-paused ad waits for approval');
SELECT pg_temp.ok(crm_private.ads_meta_analyst_auto_check('pause', '93011') LIKE 'one automatic change a day%', 'AN15 at most one automatic change a day');
-- undo, screen, settings
UPDATE public.ads_meta_action SET status = 'done' WHERE id = (SELECT (f->'auto'->>'action_id')::bigint FROM an_fin);
SELECT set_config('an.auto', (SELECT f->'auto'->>'action_id' FROM an_fin), false);
SELECT pg_temp.as_('d'); SET ROLE authenticated;
CREATE TEMP TABLE an_undo AS SELECT public.api_ads_meta_review_undo(current_setting('an.auto')::bigint) u;
SELECT pg_temp.fails(format('SELECT public.api_ads_meta_review_undo(%s)', current_setting('an.auto')), '%already%', 'AN16 an undo cannot be done twice');
SELECT pg_temp.fails('SELECT public.api_ads_meta_analyst_settings(''{"auto": false}'')', '%Only Admin%', 'AN17 only Admin changes the agent''s settings');
CREATE TEMP TABLE an_scr AS SELECT public.api_ads_meta_reviews(7) s, public.api_ads_meta_review_today() t;
RESET ROLE;
SELECT pg_temp.ok((SELECT a.kind = 'activate' AND a.status = 'approved' AND a.params->>'undo_of' IS NOT NULL FROM public.ads_meta_action a
                     WHERE a.id = (SELECT (u->>'undo')::bigint FROM an_undo)), 'AN18 undo switches the ad back on, approved by the person who clicked');
SELECT pg_temp.ok((SELECT (s->'reviews'->0->>'undone')::boolean AND s->'reviews'->0->>'verdict' LIKE 'Junk reel%' AND s->'reviews'->0 ? 'facts'
                     AND t->'review'->>'verdict' LIKE 'Junk reel%' AND (t->>'waiting')::int >= 1 FROM an_scr),
  'AN19 Meta Ads > Daily review and the Home card show the verdict, the undo and what waits for approval');
SELECT pg_temp.as_('a'); SET ROLE authenticated;
SELECT pg_temp.ok((public.api_ads_meta_analyst_settings('{"auto": false, "min_spend": 500}')->>'auto')::boolean = false, 'AN20 Admin can switch automatic changes off');
RESET ROLE;
UPDATE public.ads_config SET value = 'true' WHERE key = 'meta_analyst_auto';
SELECT pg_temp.ok((SELECT public.svc_ads_meta_agent_finish(999999999, true, '{}'::jsonb) IS NOT NULL) IS NOT FALSE, 'AN21 other agents'' answers still go to the earlier handler');
\echo ALL ADS META 153 TESTS PASSED
