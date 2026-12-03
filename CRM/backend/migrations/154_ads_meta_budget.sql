-- 154 Meta Ads > Today: one budget for all ads, set as daily, weekly, monthly or for a custom number of days.
--  * Meta keeps budgets only per campaign (campaign budget) or per ad set, as a daily amount, so the CRM turns what the owner
--    enters into a daily budget (week / 7, month / 30 so ₹3,000 a month is ₹100 a day, custom / days) and asks for that change on every running object
--    that holds a budget, keeping their current shares. Changes go through 110's approval flow and its limits.
--  * An optional end date: the CRM pauses the running campaigns that day (cron crm-ads-meta-budget-end, hourly).
--  * api_ads_meta_budget(): the screen: the holders and their daily budgets, what the owner set, cost per lead over 14 days,
--    and every reel with its 28-day spend, leads, called, Qualified and who paused it (153's per-ad facts).
-- Needs 153. Undo: 154_ads_meta_budget_down.sql.
INSERT INTO public.ads_config (key, value) VALUES ('meta_budget_period', ''), ('meta_budget_amount', ''), ('meta_budget_days', ''),
  ('meta_budget_end', ''), ('meta_budget_end_by', '') ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION crm_private.ads_meta_budget_holders() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH c AS (SELECT o.* FROM public.ads_meta_object o WHERE o.level = 'campaign' AND upper(coalesce(o.status, '')) = 'ACTIVE'),
  h AS (SELECT 'campaign' AS level, c.external_id AS id, c.name, (c.info->>'daily_budget')::numeric AS daily FROM c
         WHERE (c.info->>'daily_budget') ~ '^[0-9.]+$' AND (c.info->>'daily_budget')::numeric > 0
        UNION ALL
        SELECT 'adset', a.external_id, a.name, (a.info->>'daily_budget')::numeric FROM public.ads_meta_object a JOIN c ON c.external_id = a.campaign_ext
         WHERE a.level = 'adset' AND upper(coalesce(a.status, '')) = 'ACTIVE' AND (a.info->>'daily_budget') ~ '^[0-9.]+$' AND (a.info->>'daily_budget')::numeric > 0
           AND NOT coalesce((c.info->>'daily_budget') ~ '^[0-9.]+$' AND (c.info->>'daily_budget')::numeric > 0, false))
  SELECT coalesce(jsonb_agg(jsonb_build_object('level', level, 'id', id, 'name', name, 'daily', daily) ORDER BY level, name), '[]') FROM h
$$;

CREATE OR REPLACE FUNCTION crm_private.ads_meta_days_for(p_period text, p_days int) RETURNS numeric
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE p_period WHEN 'day' THEN 1 WHEN 'week' THEN 7 WHEN 'month' THEN 30 WHEN 'custom' THEN greatest(coalesce(p_days, 0), 1) END::numeric $$;

CREATE OR REPLACE FUNCTION public.api_ads_meta_budget() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE hs jsonb := crm_private.ads_meta_budget_holders(); sp numeric; ld numeric; facts jsonb := crm_private.ads_meta_ad_facts(28);
BEGIN
  PERFORM crm_private.ads_require_view();
  SELECT sum(spend), sum(leads) INTO sp, ld FROM public.ads_meta_ad_day WHERE day > (now() AT TIME ZONE 'Asia/Kolkata')::date - 14;
  RETURN jsonb_build_object(
    'holders', hs, 'daily', (SELECT sum((x->>'daily')::numeric) FROM jsonb_array_elements(hs) x),
    'set', jsonb_build_object('period', nullif(crm_private.ads_cfg('meta_budget_period'), ''), 'amount', nullif(crm_private.ads_cfg('meta_budget_amount'), '')::numeric,
                              'days', nullif(crm_private.ads_cfg('meta_budget_days'), '')::int, 'end', nullif(crm_private.ads_cfg('meta_budget_end'), '')::date),
    'min_daily', coalesce(nullif(crm_private.ads_cfg('meta_action_min_daily'), '')::numeric, 100),
    'max_daily', coalesce(nullif(crm_private.ads_cfg('meta_action_max_daily'), '')::numeric, 50000),
    'spend_14d', coalesce(sp, 0), 'leads_14d', coalesce(ld, 0), 'cpl_14d', CASE WHEN ld > 0 THEN round(sp / ld) END,
    'can_approve', crm_private.ads_can_approve(),
    'waiting', EXISTS (SELECT 1 FROM public.ads_meta_action WHERE kind = 'budget' AND status IN ('pending', 'approved', 'executing')),
    'reels', (SELECT coalesce(jsonb_agg(f || jsonb_build_object(
                 'post', (SELECT s.build->'posts'->split_part(e.key, ':', 3)->>'permalink' FROM public.ads_meta_strategy s, jsonb_each(coalesce(s.build->'steps', '{}')) e
                           WHERE e.key LIKE 'ad:%' AND e.value->>'id' = f->>'ad_id' LIMIT 1),
                 'waiting', EXISTS (SELECT 1 FROM public.ads_meta_action w WHERE w.object_id = f->>'ad_id' AND w.status IN ('pending', 'approved', 'executing')),
                 'paused_by', CASE WHEN f->>'status' <> 'ACTIVE' THEN (SELECT CASE WHEN a.source = 'agent' THEN 'agent' ELSE 'you' END FROM public.ads_meta_action a
                                    WHERE a.object_id = f->>'ad_id' AND a.kind = 'pause' AND a.status = 'done' ORDER BY a.id DESC LIMIT 1) END)
               ORDER BY (f->>'status' = 'ACTIVE') DESC, (f->>'spend')::numeric DESC), '[]')
                FROM jsonb_array_elements(facts) f
               WHERE f->>'status' = 'ACTIVE' OR (f->>'spend')::numeric > 0 OR (f->>'crm_leads')::int > 0));
END $$;

CREATE OR REPLACE FUNCTION public.api_ads_meta_budget_save(p_period text, p_amount numeric, p_days int DEFAULT NULL, p_end date DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE hs jsonb := crm_private.ads_meta_budget_holders(); n int; cur numeric; per numeric; daily numeric; hx jsonb; nd numeric; left_ numeric; i int := 0;
        ids bigint[] := '{}'; aid bigint; g jsonb := '[]'; lo numeric := coalesce(nullif(crm_private.ads_cfg('meta_action_min_daily'), '')::numeric, 100);
BEGIN
  PERFORM crm_private.ads_require_view();
  IF NOT crm_private.ads_can_approve() THEN RAISE EXCEPTION 'Only approvers can change the budget' USING ERRCODE = 'PT403'; END IF;
  per := crm_private.ads_meta_days_for(p_period, p_days);
  IF per IS NULL THEN RAISE EXCEPTION 'Choose daily, weekly, monthly or custom' USING ERRCODE = 'PT422'; END IF;
  IF p_period = 'custom' AND (p_days IS NULL OR p_days NOT BETWEEN 1 AND 365) THEN RAISE EXCEPTION 'A custom budget needs 1 to 365 days' USING ERRCODE = 'PT422'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Enter an amount' USING ERRCODE = 'PT422'; END IF;
  IF p_end IS NOT NULL AND p_end < (now() AT TIME ZONE 'Asia/Kolkata')::date THEN RAISE EXCEPTION 'The end date is in the past' USING ERRCODE = 'PT422'; END IF;
  n := jsonb_array_length(hs);
  IF n = 0 THEN RAISE EXCEPTION 'No running campaign or ad set has a daily budget to change' USING ERRCODE = 'PT409'; END IF;
  IF EXISTS (SELECT 1 FROM public.ads_meta_action WHERE kind = 'budget' AND status IN ('pending', 'approved', 'executing')) THEN
    RAISE EXCEPTION 'A budget change is already waiting' USING ERRCODE = 'PT409';
  END IF;
  daily := round(p_amount / per);
  IF daily < lo * n THEN
    RAISE EXCEPTION 'That is ₹% a day; % running budget% need at least ₹% a day each', daily, n, CASE WHEN n = 1 THEN '' ELSE 's' END, lo USING ERRCODE = 'PT422';
  END IF;
  SELECT sum((x->>'daily')::numeric) INTO cur FROM jsonb_array_elements(hs) x;
  left_ := daily;
  FOR hx IN SELECT value FROM jsonb_array_elements(hs) ORDER BY (value->>'daily')::numeric LOOP
    i := i + 1;
    nd := CASE WHEN i = n THEN left_ ELSE greatest(lo, round(daily * (hx->>'daily')::numeric / cur)) END;   -- keep their shares; the last takes the rest
    left_ := left_ - nd;
    IF nd <> (hx->>'daily')::numeric THEN
      aid := crm_private.ads_meta_action_add(hx->>'level', hx->>'id', 'budget', jsonb_build_object('daily', nd),
               format('Budget set on Meta Ads > Today: ₹%s %s', round(p_amount), CASE p_period WHEN 'day' THEN 'a day' WHEN 'week' THEN 'a week' WHEN 'month' THEN 'a month' ELSE format('for %s days', p_days) END),
               'user', NULL, NULL, auth.uid());
      IF aid IS NOT NULL THEN
        ids := ids || aid;
        UPDATE public.ads_meta_action SET guard = crm_private.ads_meta_action_guard(hx->>'level', 'budget', jsonb_build_object('daily', nd), (hx->>'daily')::numeric) WHERE id = aid;
        g := g || (SELECT guard FROM public.ads_meta_action WHERE id = aid);
      END IF;
    END IF;
  END LOOP;
  UPDATE public.ads_config SET value = CASE key WHEN 'meta_budget_period' THEN p_period WHEN 'meta_budget_amount' THEN round(p_amount)::text
           WHEN 'meta_budget_days' THEN coalesce(p_days::text, '') WHEN 'meta_budget_end' THEN coalesce(p_end::text, '')
           WHEN 'meta_budget_end_by' THEN CASE WHEN p_end IS NULL THEN '' ELSE coalesce(auth.uid()::text, '') END END, updated_at = now()
   WHERE key IN ('meta_budget_period', 'meta_budget_amount', 'meta_budget_days', 'meta_budget_end', 'meta_budget_end_by');
  PERFORM crm_private.ads_log('meta_budget_set', 'ads_config', 'meta_budget',
    jsonb_build_object('period', p_period, 'amount', p_amount, 'days', p_days, 'end', p_end, 'daily', daily, 'requests', to_jsonb(ids)));
  RETURN jsonb_build_object('ok', true, 'daily', daily, 'ids', to_jsonb(ids), 'guard', g,
    'self_approve', coalesce(crm_private.ads_cfg('meta_actions_two_person'), 'false') <> 'true');
END $$;

-- the end date: pause every running campaign once the day is over (approved by whoever set the date)
CREATE OR REPLACE FUNCTION crm_private.ads_meta_budget_end_tick() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE e date := nullif(crm_private.ads_cfg('meta_budget_end'), '')::date; by_ uuid := nullif(crm_private.ads_cfg('meta_budget_end_by'), '')::uuid;
        c record; aid bigint; n int := 0;
BEGIN
  IF e IS NULL OR (now() AT TIME ZONE 'Asia/Kolkata')::date <= e THEN RETURN 0; END IF;
  FOR c IN SELECT external_id FROM public.ads_meta_object WHERE level = 'campaign' AND upper(coalesce(status, '')) = 'ACTIVE' LOOP
    aid := crm_private.ads_meta_action_add('campaign', c.external_id, 'pause', '{}', format('The budget''s end date (%s) has passed', e), 'user', NULL, NULL, by_);
    IF aid IS NOT NULL THEN
      UPDATE public.ads_meta_action SET status = 'approved', approved_by = by_, decided_at = now(), note = 'End date set on Meta Ads > Today' WHERE id = aid;
      n := n + 1;
    END IF;
  END LOOP;
  UPDATE public.ads_config SET value = '', updated_at = now() WHERE key IN ('meta_budget_end', 'meta_budget_end_by');
  RETURN n;
END $$;

REVOKE ALL ON FUNCTION crm_private.ads_meta_budget_holders(), crm_private.ads_meta_days_for(text, int), crm_private.ads_meta_budget_end_tick() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.api_ads_meta_budget(), public.api_ads_meta_budget_save(text, numeric, int, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_ads_meta_budget(), public.api_ads_meta_budget_save(text, numeric, int, date) TO authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.schedule('crm-ads-meta-budget-end', '12 * * * *', 'SELECT crm_private.ads_meta_budget_end_tick()');
  END IF;
END $$;
