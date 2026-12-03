-- 155: each reel's today / week spend and share of the week (RS01-RS02). Runs after C2_.
RESET ROLE;
UPDATE public.ads_meta_ad_day SET spend = 40 WHERE ad_ext = '93011' AND day = (now() AT TIME ZONE 'Asia/Kolkata')::date - 1;
INSERT INTO public.ads_meta_ad_day (account_id, ad_ext, adset_ext, campaign_ext, day, spend, leads)
VALUES (pg_temp.acct(), '93011', '83011', '73011', (now() AT TIME ZONE 'Asia/Kolkata')::date, 25, 0) ON CONFLICT (ad_ext, day) DO UPDATE SET spend = 25;
SELECT pg_temp.as_('c'); SET ROLE authenticated;
CREATE TEMP TABLE rs_b AS SELECT public.api_ads_meta_budget() b;
RESET ROLE;
SELECT pg_temp.ok((SELECT (r->>'spend_today')::numeric = 25 AND (r->>'spend_7d')::numeric > 25 FROM rs_b, jsonb_array_elements(b->'reels') r WHERE r->>'ad_id' = '93011'),
  'RS01 a reel shows what it spent today and this week');
SELECT pg_temp.ok((SELECT sum((r->>'share_7d')::numeric) BETWEEN 98 AND 102 FROM rs_b, jsonb_array_elements(b->'reels') r WHERE r ? 'share_7d' AND r->>'share_7d' IS NOT NULL)
  OR (SELECT (b->>'spend_7d')::numeric > 0 FROM rs_b) IS NOT TRUE, 'RS02 the reels'' shares of the week add up to 100%');
\echo ALL ADS META 155 TESTS PASSED
