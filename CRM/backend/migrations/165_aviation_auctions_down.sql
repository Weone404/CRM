-- Removes migration 165 (Aviation auctions) only and puts the previous Vault page function back. Drops the av_* data.
DO $$
BEGIN
  IF to_regclass('cron.job') IS NOT NULL THEN
    EXECUTE 'SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = ''crm-aviation-auctions''';
  END IF;
END $$;
DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre165()') IS NOT NULL THEN
    DROP FUNCTION IF EXISTS public.api_vault_overview();
    ALTER FUNCTION public.api_vault_overview_pre165() RENAME TO api_vault_overview;
    REVOKE ALL ON FUNCTION public.api_vault_overview() FROM PUBLIC, anon;
    GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
  END IF;
END $$;
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE (n.nspname = 'public' AND (p.proname LIKE 'api\_av\_%' OR p.proname LIKE 'svc\_av\_%'))
               OR (n.nspname = 'crm_private' AND p.proname LIKE 'av\_%') LOOP
    EXECUTE format('DROP FUNCTION IF EXISTS %s', f);
  END LOOP;
END $$;
DROP TABLE IF EXISTS public.av_draft, public.av_history, public.av_contact, public.av_run, public.av_auction;
