-- 158: Meta Ads: switch a campaign to one campaign budget (Advantage campaign budget) with ad-set spend limits.
-- Owner's split of a fixed daily total across ad sets that Meta will not take as separate ad-set budgets (each ad set
-- needs about ₹95 a day). New action kind 'campaign_budget' on a campaign: params {daily, limits:[{adset_id, max?, min?}]}.
-- Like every Meta change it is a request that an approver approves; ads-sync meta_actions then sends it.
BEGIN;

ALTER TABLE public.ads_meta_action DROP CONSTRAINT IF EXISTS ads_meta_action_kind_check;
ALTER TABLE public.ads_meta_action ADD CONSTRAINT ads_meta_action_kind_check
  CHECK (kind = ANY (ARRAY['pause', 'activate', 'budget', 'duplicate', 'campaign_budget']));

CREATE OR REPLACE FUNCTION crm_private.ads_meta_action_add(p_level text, p_object_id text, p_kind text, p_params jsonb, p_reason text,
  p_source text, p_rule bigint, p_test bigint, p_by uuid) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE o public.ads_meta_object; nid bigint;
BEGIN
  IF p_level NOT IN ('campaign', 'adset', 'ad') OR p_object_id !~ '^[0-9]{3,25}$' THEN RAISE EXCEPTION 'Unknown object' USING ERRCODE = 'PT422'; END IF;
  IF p_kind NOT IN ('pause', 'activate', 'budget', 'duplicate', 'campaign_budget') THEN RAISE EXCEPTION 'Unknown action' USING ERRCODE = 'PT422'; END IF;
  SELECT * INTO o FROM public.ads_meta_object WHERE level = p_level AND external_id = p_object_id;
  IF EXISTS (SELECT 1 FROM public.ads_meta_action WHERE object_id = p_object_id AND kind = p_kind AND status IN ('pending', 'approved', 'executing')) THEN
    RETURN NULL;
  END IF;
  INSERT INTO public.ads_meta_action (level, object_id, object_name, kind, params, reason, source, rule_id, test_id, guard, requested_by)
  VALUES (p_level, p_object_id, o.name, p_kind, coalesce(p_params, '{}'), left(p_reason, 500), p_source, p_rule, p_test,
          crm_private.ads_meta_action_guard(p_level, p_kind, coalesce(p_params, '{}'), NULL), p_by)
  RETURNING id INTO nid;
  PERFORM crm_private.ads_log('meta_action_requested', 'meta_action', nid::text, jsonb_build_object('kind', p_kind, 'object', p_object_id, 'source', p_source),
    CASE WHEN p_source = 'user' THEN 'user' ELSE 'system' END);
  RETURN nid;
END $$;

-- the guard checks a campaign budget's total and limits and says what the switch does
CREATE OR REPLACE FUNCTION crm_private.ads_meta_action_guard(p_level text, p_kind text, p_params jsonb, p_current numeric) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE nd numeric; hi numeric := coalesce(nullif(crm_private.ads_cfg('meta_action_max_daily'), '')::numeric, 50000);
        lo numeric := coalesce(nullif(crm_private.ads_cfg('meta_action_min_daily'), '')::numeric, 100); l jsonb; mx numeric; mn numeric; g jsonb := '[]';
BEGIN
  IF p_kind = 'campaign_budget' THEN
    IF p_level <> 'campaign' THEN RAISE EXCEPTION 'Only a campaign can hold a campaign budget' USING ERRCODE = 'PT422'; END IF;
    nd := nullif(p_params->>'daily', '')::numeric;
    IF nd IS NULL OR nd < lo OR nd > hi THEN RAISE EXCEPTION 'Campaign budget must be between ₹% and ₹%', lo, hi USING ERRCODE = 'PT422'; END IF;
    FOR l IN SELECT * FROM jsonb_array_elements(coalesce(p_params->'limits', '[]')) LOOP
      IF coalesce(l->>'adset_id', '') !~ '^[0-9]{3,25}$' THEN RAISE EXCEPTION 'Unknown ad set in the spend limits' USING ERRCODE = 'PT422'; END IF;
      mx := nullif(l->>'max', '')::numeric; mn := nullif(l->>'min', '')::numeric;
      IF mx IS NULL AND mn IS NULL THEN RAISE EXCEPTION 'Give a minimum or a maximum for each ad set' USING ERRCODE = 'PT422'; END IF;
      IF mx < 0 OR mx > nd OR mn < 0 OR mn > nd THEN RAISE EXCEPTION 'Spend limits must be between ₹0 and the campaign budget ₹%', nd USING ERRCODE = 'PT422'; END IF;
      IF mx > 0 AND mn > mx THEN RAISE EXCEPTION 'An ad set''s minimum is above its maximum' USING ERRCODE = 'PT422'; END IF;
    END LOOP;
    g := g || to_jsonb(format('Switches the campaign to one campaign budget of ₹%s a day (Advantage campaign budget): the ad sets stop having budgets of their own and Meta may restart learning.', nd));
    IF jsonb_array_length(coalesce(p_params->'limits', '[]')) > 0 THEN
      g := g || to_jsonb('Ad-set spend limits are set right after the budget; a maximum applies at once, even before the other ad sets are on.'::text);
    END IF;
    IF crm_private.ads_platform_paused('meta') THEN g := g || to_jsonb('Meta emergency stop is on: it will run only after the stop is lifted.'::text); END IF;
    RETURN g;
  END IF;
  IF p_kind = 'budget' AND p_params->>'split' = 'true' THEN
    nd := nullif(p_params->>'daily', '')::numeric;
    IF nd IS NULL OR nd < crm_private.ads_meta_split_min() OR nd > hi THEN
      RAISE EXCEPTION 'Each side needs ₹% to ₹% a day', crm_private.ads_meta_split_min(), hi USING ERRCODE = 'PT422';
    END IF;
    RETURN crm_private.ads_meta_action_guard_v128(p_level, p_kind, p_params - 'daily', p_current);
  END IF;
  RETURN crm_private.ads_meta_action_guard_v128(p_level, p_kind, p_params, p_current);
END $$;

COMMIT;
