-- 154: one budget for all ads (BG01-BG10). Runs after C1_ (campaign 73011 with ad set 83011 and reels 93011-93013).
RESET ROLE;
DELETE FROM public.ads_meta_action WHERE status IN ('pending', 'approved', 'executing');
UPDATE public.ads_meta_object SET status = 'PAUSED' WHERE level = 'campaign' AND external_id <> '73011';
UPDATE public.ads_meta_object SET info = info || '{"daily_budget": 100}' WHERE level = 'adset' AND external_id = '83011';
UPDATE public.ads_meta_object SET info = info - 'daily_budget' WHERE level = 'campaign' AND external_id = '73011';
SELECT pg_temp.ok((SELECT h->0->>'level' = 'adset' AND h->0->>'id' = '83011' AND (h->0->>'daily')::numeric = 100 AND jsonb_array_length(h) = 1
                     FROM (SELECT crm_private.ads_meta_budget_holders() h) z), 'BG01 the running ad set holds the budget when the campaign has none');
UPDATE public.ads_meta_object SET info = info || '{"daily_budget": 150}' WHERE level = 'campaign' AND external_id = '73011';
SELECT pg_temp.ok((SELECT h->0->>'level' = 'campaign' AND jsonb_array_length(h) = 1 FROM (SELECT crm_private.ads_meta_budget_holders() h) z),
  'BG02 a campaign budget wins over its ad sets'' budgets');
UPDATE public.ads_meta_object SET info = info - 'daily_budget' WHERE level = 'campaign' AND external_id = '73011';
SELECT pg_temp.as_('c'); SET ROLE authenticated;
CREATE TEMP TABLE bg_v AS SELECT public.api_ads_meta_budget() b;
SELECT pg_temp.fails('SELECT public.api_ads_meta_budget_save(''month'', 3000)', '%Only approvers%', 'BG03 a viewer cannot change the budget');
RESET ROLE;
SELECT pg_temp.ok((SELECT (b->>'daily')::numeric = 100 AND jsonb_array_length(b->'reels') >= 2 AND b->'reels'->0 ? 'good' AND NOT (b->>'can_approve')::boolean FROM bg_v),
  'BG04 the screen shows the daily total and every reel with its Qualified count');
SELECT pg_temp.as_('d'); SET ROLE authenticated;
SELECT pg_temp.fails('SELECT public.api_ads_meta_budget_save(''week'', 300)', '%at least ₹100 a day%', 'BG05 ₹300 a week is ₹43 a day: refused under the ₹100 minimum');
SELECT pg_temp.fails('SELECT public.api_ads_meta_budget_save(''custom'', 3000)', '%1 to 365 days%', 'BG06 a custom budget needs its number of days');
CREATE TEMP TABLE bg_s AS SELECT public.api_ads_meta_budget_save('month', 6080) s;
SELECT pg_temp.fails('SELECT public.api_ads_meta_budget_save(''day'', 150)', '%already waiting%', 'BG07 one budget change at a time');
RESET ROLE;
SELECT pg_temp.ok((SELECT (s->>'daily')::int = 200 AND jsonb_array_length(s->'ids') = 1 FROM bg_s)
                  AND (SELECT kind = 'budget' AND (params->>'daily')::int = 200 AND object_id = '83011' AND status = 'pending' AND reason LIKE '%a month%'
                         FROM public.ads_meta_action WHERE id = (SELECT (s->'ids'->>0)::bigint FROM bg_s))
                  AND crm_private.ads_cfg('meta_budget_period') = 'month' AND crm_private.ads_cfg('meta_budget_amount') = '6080',
  'BG08 ₹6,080 a month becomes ₹200 a day on the ad set, waiting for approval, and the choice is remembered');
DELETE FROM public.ads_meta_action WHERE status IN ('pending', 'approved', 'executing');
-- the end date
UPDATE public.ads_config SET value = ((now() AT TIME ZONE 'Asia/Kolkata')::date - 1)::text WHERE key = 'meta_budget_end';
UPDATE public.ads_config SET value = '10000000-0000-0000-0000-00000000000d' WHERE key = 'meta_budget_end_by';
CREATE TEMP TABLE bg_e AS SELECT crm_private.ads_meta_budget_end_tick() n;
SELECT pg_temp.ok((SELECT n FROM bg_e) >= 1 AND (SELECT status = 'approved' FROM public.ads_meta_action WHERE object_id = '73011' AND kind = 'pause' ORDER BY id DESC LIMIT 1)
                  AND crm_private.ads_cfg('meta_budget_end') = '', 'BG09 after the end date the running campaigns are paused once, and the date is cleared');
SELECT pg_temp.ok(crm_private.ads_meta_budget_end_tick() = 0, 'BG10 nothing more happens the next hour');
\echo ALL ADS META 154 TESTS PASSED
