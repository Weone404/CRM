-- 164 down: no money split, tired-reel check or pre-grade; 089's lead card back.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    BEGIN PERFORM cron.unschedule('crm-ads-meta-smart'); EXCEPTION WHEN OTHERS THEN NULL; END;
  END IF;
END $$;
DROP TRIGGER IF EXISTS trg_ads_lead_pregrade ON public.ads_enquiry;
DROP FUNCTION IF EXISTS public.api_ads_meta_smart(), public.api_ads_meta_alloc_undo(bigint), crm_private.ads_meta_smart_tick(),
  crm_private.ads_meta_fatigue_tick(), crm_private.ads_meta_allocate(), crm_private.ads_meta_alloc_act(text, text, text, jsonb, text, text, text, jsonb),
  crm_private.ads_meta_campaign_daily(text), crm_private.ads_meta_smart_facts(), crm_private.ads_lead_pregrade_set(), crm_private.ads_lead_pregrade_calc(uuid);
DO $$ BEGIN
  IF to_regprocedure('public.api_ads_lead_v163(uuid)') IS NOT NULL THEN
    DROP FUNCTION public.api_ads_lead(uuid);
    ALTER FUNCTION public.api_ads_lead_v163(uuid) RENAME TO api_ads_lead;
    GRANT EXECUTE ON FUNCTION public.api_ads_lead(uuid) TO authenticated;
  END IF;
END $$;
UPDATE public.ads_meta_action SET status = 'cancelled' WHERE source = 'allocator' AND status IN ('pending', 'approved');
UPDATE public.ads_meta_action SET source = 'agent' WHERE source = 'allocator';
ALTER TABLE public.ads_meta_action DROP CONSTRAINT IF EXISTS ads_meta_action_source_check;
ALTER TABLE public.ads_meta_action ADD CONSTRAINT ads_meta_action_source_check CHECK (source IN ('user', 'rule', 'test', 'agent'));
DROP TABLE IF EXISTS public.ads_meta_alloc_log;
ALTER TABLE public.ads_lead DROP COLUMN IF EXISTS pregrade;
DELETE FROM public.ads_config WHERE key IN ('meta_alloc_on', 'meta_alloc_floor', 'meta_alloc_step', 'meta_alloc_good_min', 'meta_alloc_shift_x', 'meta_fatigue_on', 'meta_teach_min');
