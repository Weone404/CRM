-- Undo 154: no budget screen functions, no end-date job, no budget settings.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    BEGIN PERFORM cron.unschedule('crm-ads-meta-budget-end'); EXCEPTION WHEN OTHERS THEN NULL; END;
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.api_ads_meta_budget(), public.api_ads_meta_budget_save(text, numeric, int, date),
  crm_private.ads_meta_budget_end_tick(), crm_private.ads_meta_days_for(text, int), crm_private.ads_meta_budget_holders();
DELETE FROM public.ads_config WHERE key IN ('meta_budget_period', 'meta_budget_amount', 'meta_budget_days', 'meta_budget_end', 'meta_budget_end_by');
