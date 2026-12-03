-- 155 Meta Ads > Today: each reel shows spent today, spent this week and its share of the week's money (next to 154's 28-day
-- spend, leads, views, cost per lead and Qualified). Replaces api_ads_meta_budget() only. Undo: 155_ads_meta_reel_stats_down.sql.
CREATE OR REPLACE FUNCTION public.api_ads_meta_budget() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE hs jsonb := crm_private.ads_meta_budget_holders(); sp numeric; ld numeric; facts jsonb := crm_private.ads_meta_ad_facts(28);
        today date := (now() AT TIME ZONE 'Asia/Kolkata')::date; wk numeric;
BEGIN
  PERFORM crm_private.ads_require_view();
  SELECT sum(spend), sum(leads) INTO sp, ld FROM public.ads_meta_ad_day WHERE day > today - 14;
  SELECT sum(spend) INTO wk FROM public.ads_meta_ad_day WHERE day > today - 7;
  RETURN jsonb_build_object(
    'holders', hs, 'daily', (SELECT sum((x->>'daily')::numeric) FROM jsonb_array_elements(hs) x),
    'set', jsonb_build_object('period', nullif(crm_private.ads_cfg('meta_budget_period'), ''), 'amount', nullif(crm_private.ads_cfg('meta_budget_amount'), '')::numeric,
                              'days', nullif(crm_private.ads_cfg('meta_budget_days'), '')::int, 'end', nullif(crm_private.ads_cfg('meta_budget_end'), '')::date),
    'min_daily', coalesce(nullif(crm_private.ads_cfg('meta_action_min_daily'), '')::numeric, 100),
    'max_daily', coalesce(nullif(crm_private.ads_cfg('meta_action_max_daily'), '')::numeric, 50000),
    'spend_14d', coalesce(sp, 0), 'spend_7d', coalesce(wk, 0), 'leads_14d', coalesce(ld, 0), 'cpl_14d', CASE WHEN ld > 0 THEN round(sp / ld) END,
    'can_approve', crm_private.ads_can_approve(),
    'waiting', EXISTS (SELECT 1 FROM public.ads_meta_action WHERE kind = 'budget' AND status IN ('pending', 'approved', 'executing')),
    'reels', (SELECT coalesce(jsonb_agg(f || jsonb_build_object(
                 'post', (SELECT s.build->'posts'->split_part(e.key, ':', 3)->>'permalink' FROM public.ads_meta_strategy s, jsonb_each(coalesce(s.build->'steps', '{}')) e
                           WHERE e.key LIKE 'ad:%' AND e.value->>'id' = f->>'ad_id' LIMIT 1),
                 'waiting', EXISTS (SELECT 1 FROM public.ads_meta_action w WHERE w.object_id = f->>'ad_id' AND w.status IN ('pending', 'approved', 'executing')),
                 'spend_today', (SELECT coalesce(sum(d.spend), 0) FROM public.ads_meta_ad_day d WHERE d.ad_ext = f->>'ad_id' AND d.day = today),
                 'spend_7d', (SELECT coalesce(sum(d.spend), 0) FROM public.ads_meta_ad_day d WHERE d.ad_ext = f->>'ad_id' AND d.day > today - 7),
                 'share_7d', CASE WHEN wk > 0 THEN round(100 * (SELECT coalesce(sum(d.spend), 0) FROM public.ads_meta_ad_day d WHERE d.ad_ext = f->>'ad_id' AND d.day > today - 7) / wk) END,
                 'paused_by', CASE WHEN f->>'status' <> 'ACTIVE' THEN (SELECT CASE WHEN a.source = 'agent' THEN 'agent' ELSE 'you' END FROM public.ads_meta_action a
                                    WHERE a.object_id = f->>'ad_id' AND a.kind = 'pause' AND a.status = 'done' ORDER BY a.id DESC LIMIT 1) END)
               ORDER BY (f->>'status' = 'ACTIVE') DESC, (f->>'spend')::numeric DESC), '[]')
                FROM jsonb_array_elements(facts) f
               WHERE f->>'status' = 'ACTIVE' OR (f->>'spend')::numeric > 0 OR (f->>'crm_leads')::int > 0));
END $$;

REVOKE ALL ON FUNCTION public.api_ads_meta_budget() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_ads_meta_budget() TO authenticated;
